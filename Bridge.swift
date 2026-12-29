import AppKit
import CoreVideo
import Foundation
import QuartzCore
import VideoToolbox
import WebRTC

func log(_ label: String, _ message: @autoclosure () -> String) {}

final class MetalVideoRenderer: NSObject, RTCVideoRenderer {
  var onFrameSize: ((Int, Int) -> Void)?
  var first: (() -> Void)?
  var sink: Receiver?
  private var lastSize = CGSize.zero
  private var last: Double?
  let lock = NSLock()
  var secondsSinceLastFrame: Double? {
    lock.lock()
    defer { lock.unlock() }
    return last.map { CACurrentMediaTime() - $0 }
  }
  func whenFirstFrameReady(_ f: @escaping () -> Void) { first = f }
  func setSize(_ size: CGSize) {}
  private let buffers = VideoBufferPool()
  private var transfer: VTPixelTransferSession?
  private func image(_ frame: RTCVideoFrame) -> CVPixelBuffer? {
    let w = Int(frame.width)
    let h = Int(frame.height)
    if let source = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer {
      if [nv12, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange].contains(
        CVPixelBufferGetPixelFormatType(source))
      {
        return source
      }
      if transfer == nil {
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
      }
      if let transfer, let dest = buffers.take(w, h),
        VTPixelTransferSessionTransferImage(transfer, from: source, to: dest) == 0
      {
        return dest
      }
      return source
    }
    let planar = frame.buffer.toI420()
    let yStride = Int(planar.strideY)
    let uStride = Int(planar.strideU)
    let vStride = Int(planar.strideV)
    guard w > 0, h > 0, w % 2 == 0, h % 2 == 0, let dest = buffers.take(w, h),
      CVPixelBufferLockBaseAddress(dest, []) == 0
    else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(dest, []) }
    guard let y = CVPixelBufferGetBaseAddressOfPlane(dest, 0),
      let uv = CVPixelBufferGetBaseAddressOfPlane(dest, 1)
    else { return nil }
    let dstY = CVPixelBufferGetBytesPerRowOfPlane(dest, 0)
    let dstUV = CVPixelBufferGetBytesPerRowOfPlane(dest, 1)
    for row in 0..<h {
      memcpy(y.advanced(by: row * dstY), planar.dataY.advanced(by: row * yStride), w)
    }
    for row in 0..<(h / 2) {
      let ptr = uv.advanced(by: row * dstUV).assumingMemoryBound(to: UInt8.self)
      let u = planar.dataU.advanced(by: row * uStride)
      let v = planar.dataV.advanced(by: row * vStride)
      for col in 0..<(w / 2) {
        ptr[2 * col] = u[col]
        ptr[2 * col + 1] = v[col]
      }
    }
    return dest
  }
  func renderFrame(_ frame: RTCVideoFrame?) {
    guard let frame, let p = image(frame) else { return }
    let now = CACurrentMediaTime()
    let size = CGSize(width: CVPixelBufferGetWidth(p), height: CVPixelBufferGetHeight(p))
    let (initial, changed) = lock.withLock {
      let result = (last == nil, lastSize != size)
      last = now
      lastSize = size
      return result
    }
    if changed {
      DispatchQueue.main.async { [weak self] in
        self?.onFrameSize?(Int(size.width), Int(size.height))
        if initial { self?.first?() }
      }
    }
    sink?.push(p)
  }
}
struct IntervalStats: Equatable {
  var count = 0
  var mean = 0.0, sd = 0.0, p95 = 0.0, max = 0.0

  init() {}
  init(_ values: [Double]) {
    guard !values.isEmpty else { return }
    count = values.count
    mean = values.reduce(0, +) / Double(count)
    sd = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(count)).squareRoot()
    let sorted = values.sorted()
    // Nearest rank: the smallest value with at least 95 % of the samples at or below it.
    p95 = sorted[Swift.max(0, Int((Double(count) * 0.95).rounded(.up)) - 1)]
    max = sorted[count - 1]
  }

  /// Several windows as one: mean, sd and max are exact; p95 is the worst window's, which is the most that
  /// can be said without the samples.
  static func pooled(_ parts: [IntervalStats]) -> IntervalStats {
    var r = IntervalStats()
    r.count = parts.reduce(0) { $0 + $1.count }
    guard r.count > 0 else { return r }
    let n = Double(r.count)
    r.mean = parts.reduce(0) { $0 + $1.mean * Double($1.count) } / n
    let squares =
      parts.reduce(0) { $0 + ($1.sd * $1.sd + $1.mean * $1.mean) * Double($1.count) } / n
    r.sd = Swift.max(0, squares - r.mean * r.mean).squareRoot()
    r.p95 = parts.map(\.p95).max() ?? 0
    r.max = parts.map(\.max).max() ?? 0
    return r
  }

  var json: [String: Any] {
    func r(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    return ["count": count, "meanMs": r(mean), "sdMs": r(sd), "p95Ms": r(p95), "maxMs": r(max)]
  }
}

/// What happened to the frames of one reporting window, between the decoder and the screen.
struct PacingWindow {
  var seconds = 0.0
  /// Frames from the decoder, and those replaced before a display tick took them (or dropped by the pacer).
  var received = 0, dropped = 0
  /// Display ticks, and those with no new frame to show.
  var ticks = 0, repeats = 0
  /// Intervals between decoded frames arriving, between their RTP timestamps (the server's cadence) and
  /// between new frames reaching the screen.
  var arrival = IntervalStats(), stream = IntervalStats(), shown = IntervalStats()
  /// How many of `shown` come from draw times because the drawable reported no presentation time.
  var shownFromDrawTime = 0
  var paced = false

  var summary: String {
    guard received > 0 || ticks > 0 else { return "-" }
    return String(
      format:
        "%.1f fps in (arrival ±%.1f ms), on screen every %.1f ±%.1f ms (p95 %.1f, max %.1f), %d dropped, %d of %d ticks repeat",
      seconds > 0 ? Double(received) / seconds : 0, arrival.sd, shown.mean, shown.sd, shown.p95,
      shown.max, dropped, repeats, ticks)
      + (paced ? ", paced" : "")
  }

  var json: [String: Any] {
    [
      "seconds": (seconds * 100).rounded() / 100, "received": received, "dropped": dropped,
      "ticks": ticks, "repeats": repeats,
      "arrival": arrival.json, "stream": stream.json, "shown": shown.json,
      "shownFromDrawTime": shownFromDrawTime, "paced": paced,
    ]
  }
}
enum StreamWindow { static weak var current: NSWindow? }

func checkRTC() {
  let sink = Receiver()
  let renderer = MetalVideoRenderer()
  renderer.sink = sink
  for i in 0..<4 {
    var pixel: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, 1280, 720, nv12, nil, &pixel) == 0)
    let frame = RTCVideoFrame(
      buffer: RTCCVPixelBuffer(pixelBuffer: pixel!), rotation: ._0,
      timeStampNs: Int64(i) * 16_666_667)
    renderer.renderFrame(frame)
  }
  let snapshot = sink.snapshot()
  precondition(snapshot.received == 4 && snapshot.skipped == 3 && snapshot.width == 1280)
  precondition(
    AppVideoDecoderFactory().supportedCodecs().contains { $0.name.uppercased() == "H264" })
  print("OK · WebRTC M157 · H264 · 4 NV12 frames delivered at 720p")
}

func checkNegotiation(hevc: Bool = false) {
  do {
    let client = try WebRTCClient(options: .init(codec: hevc ? .hevcMain : .h264Main))
    let pump = InputPump(
      rtc: client, keyboard: KeyboardInput(), mouse: MouseInput(), padZeroRegistered: false)
    pump.passive = true
    precondition(!pump.canPark)
    pump.tick(now: 100_000_000)
    pump.tick(now: 1_099_999_999)
    precondition(!pump.canPark)
    pump.tick(now: 1_100_000_000)
    precondition(pump.canPark)
    pump.passive = false
    precondition(!pump.canPark)
    print("OK · console handshake, polling pause and Mac input reactivation")
    let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    client.pc.offer(for: constraints) { desc, error in
      let text = desc?.sdp.lowercased() ?? ""
      let ok = ["m=video", "h264/90000", "m=audio", "opus/48000", "m=application"].allSatisfy {
        text.contains($0)
      }
      let hevcOffered = text.contains("h265/90000")
      DispatchQueue.main.async {
        client.close()
        if hevc {
          print(
            hevcOffered
              ? "H.265 present in local offer" : "No H.265 in local offer, testing fallback")
        }
        print(
          ok ? "OK · Local WebRTC offer with H.264, Opus and data channels" : "Local offer failed")
        exit(ok ? 0 : 1)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(2) }
    dispatchMain()
  } catch {
    print(error.localizedDescription)
    exit(1)
  }
}
