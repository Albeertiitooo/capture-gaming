import AVFoundation

// One producer and one consumer. The audio callback never waits for a lock.
final class StereoFIFO {
  private let lock = NSLock()
  private let ring = UnsafeMutablePointer<Float>.allocate(capacity: 32768)
  private var head = 0, tail = 0, ready = false
  let target: Int
  private var underruns = 0, trims = 0
  init(_ ms: Int) { target = ms * 48 }
  deinit { ring.deallocate() }
  func write(_ source: UnsafePointer<Float>, _ frames: Int) {
    lock.lock()
    defer { lock.unlock() }
    for i in 0..<frames {
      let at = (head & 16383) * 2
      ring[at] = source[i * 2]
      ring[at + 1] = source[i * 2 + 1]
      head += 1
    }
    if head - tail > min(16384, target + max(2048, frames)) {
      tail = head - target
      trims += 1
    }
  }
  func read(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
    memset(left, 0, n * 4)
    memset(right, 0, n * 4)
    guard lock.try() else { return }
    defer { lock.unlock() }
    if !ready && head - tail < max(target, n) { return }
    ready = true
    let amount = min(head - tail, n)
    for i in 0..<amount {
      let at = (tail & 16383) * 2
      left[i] = ring[at]
      right[i] = ring[at + 1]
      tail += 1
    }
    if amount < n {
      ready = false
      underruns += 1
    }
  }
  func summary() -> String {
    lock.lock()
    defer { lock.unlock() }
    return "Queue \((head-tail)/48) ms · underruns \(underruns) · trims \(trims)"
  }
}

final class Monitor: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  let output = AVCaptureAudioDataOutput()
  let engine = AVAudioEngine()
  let fifo: StereoFIFO
  let inputQueue = DispatchQueue(label: "capture.audio", qos: .userInteractive)
  var volume: Float {
    get { engine.mainMixerNode.outputVolume }
    set { engine.mainMixerNode.outputVolume = newValue }
  }
  init(ms: Int) {
    fifo = StereoFIFO(ms)
    super.init()
    output.audioSettings = [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    output.setSampleBufferDelegate(self, queue: inputQueue)
  }
  func run() throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    let node = AVAudioSourceNode(format: format) { [fifo] _, _, frames, list in
      let channels = UnsafeMutableAudioBufferListPointer(list)
      guard channels.count == 2, let l = channels[0].mData, let r = channels[1].mData else {
        return kAudio_ParamError
      }
      fifo.read(
        l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), Int(frames))
      return noErr
    }
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    volume = 0
    try engine.start()
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let block = CMSampleBufferGetDataBuffer(sample), let desc = sample.formatDescription,
      let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
      asbd.mBytesPerFrame == 8, asbd.mChannelsPerFrame == 2,
      asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
    else { return }
    var bytes: UnsafeMutablePointer<Int8>?
    var len = 0
    guard
      CMBlockBufferGetDataPointer(
        block, atOffset: 0, lengthAtOffsetOut: &len, totalLengthOut: nil, dataPointerOut: &bytes)
        == 0, let bytes
    else { return }
    fifo.write(UnsafeRawPointer(bytes).assumingMemoryBound(to: Float.self), len / 8)
  }
}
