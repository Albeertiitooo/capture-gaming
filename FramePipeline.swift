@preconcurrency import AVFoundation
import Metal

// One producer per pool. Fast-path NV12 WebRTC frames never enter the pool.
final class VideoBufferPool {
  private lazy var useMetal = MTLCreateSystemDefaultDevice() != nil
  private var pool: CVPixelBufferPool?
  private var size = CGSize.zero

  func take(_ width: Int, _ height: Int) -> CVPixelBuffer? {
    guard width > 0, height > 0, width.isMultiple(of: 2), height.isMultiple(of: 2) else {
      return nil
    }
    let requested = CGSize(width: width, height: height)
    if requested != size {
      var attributes: [CFString: Any] = [
        kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
        kCVPixelBufferPixelFormatTypeKey: nv12,
      ]
      if useMetal {
        attributes[kCVPixelBufferIOSurfacePropertiesKey] = [:] as CFDictionary
        attributes[kCVPixelBufferMetalCompatibilityKey] = true
      }
      var next: CVPixelBufferPool?
      guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &next) == kCVReturnSuccess
      else { return nil }
      pool = next
      size = requested
    }
    var pixel: CVPixelBuffer?
    guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess else {
      return nil
    }
    return pixel
  }
}

// One pending delivery per receiver. New frames replace stale frames instead of queuing.
final class Receiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  private var received = 0, skipped = 0
  var deliver: ((CVPixelBuffer) -> Void)?

  func snapshot() -> (received: Int, skipped: Int, width: Int?) {
    lock.withLock { (received, skipped, latest.map { CVPixelBufferGetWidth($0) }) }
  }

  func push(_ pixel: CVPixelBuffer) {
    let waiting = lock.withLock {
      let pending = latest != nil
      received += 1
      if pending { skipped += 1 }
      latest = pixel
      return pending
    }
    guard !waiting else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let frame = self.lock.withLock {
        defer { self.latest = nil }
        return self.latest
      }
      if let frame { self.deliver?(frame) }
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    if let pixel = CMSampleBufferGetImageBuffer(sample) { push(pixel) }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didDrop sample: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    lock.withLock { skipped += 1 }
  }
}

// Each playback owns its counters. Late Metal callbacks retain only their old session.
final class PresentationMetrics: @unchecked Sendable {
  private let lock = NSLock()
  private var frames = 0
  private var gpuMS = 0.0

  func presented() { lock.withLock { frames += 1 } }
  func completed(milliseconds: Double) {
    guard milliseconds.isFinite, milliseconds >= 0 else { return }
    lock.withLock { gpuMS = gpuMS == 0 ? milliseconds : gpuMS * 0.9 + milliseconds * 0.1 }
  }
  func sample() -> (frames: Int, gpuMS: Double) {
    lock.withLock {
      defer { frames = 0 }
      return (frames, gpuMS)
    }
  }
}

func checkFramePipeline() {
  let metrics = PresentationMetrics()
  DispatchQueue.concurrentPerform(iterations: 1000) { _ in metrics.presented() }
  metrics.completed(milliseconds: 2)
  metrics.completed(milliseconds: .nan)
  let sample = metrics.sample()
  precondition(sample.frames == 1000 && sample.gpuMS == 2)
  precondition(metrics.sample().frames == 0)
  let pool = VideoBufferPool()
  precondition(pool.take(0, 0) == nil && pool.take(7, 8) == nil)
  let first = pool.take(1280, 720)!
  let second = pool.take(1280, 720)!
  let resized = pool.take(1920, 1080)!
  precondition(
    first !== second && CVPixelBufferGetWidth(first) == 1280
      && CVPixelBufferGetWidth(resized) == 1920)
  print("OK · concurrent presentation counters and NV12 pool resize")
}
