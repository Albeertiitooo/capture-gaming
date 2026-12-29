import CoreImage
import Metal
import QuartzCore
import SwiftUI

final class Screen: NSView {
  let gpu = MTLCreateSystemDefaultDevice()
  lazy var queue = gpu?.makeCommandQueue()
  lazy var ci =
    gpu.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
    ?? CIContext(options: [.useSoftwareRenderer: true])
  let panel = CAMetalLayer()
  let space = CGColorSpaceCreateDeviceRGB()
  lazy var decoder = Decoder(gpu)
  var picture = Picture()
  var fx: Spatial?
  var scaleError: String?
  var scaleStatus = "Direct"
  func resetScale() {
    fx = nil
    scaleError = nil
    scaleStatus = "Direct"
  }
  func configureScale(_ size: CGSize) -> Spatial? {
    guard picture.mode != .direct, !picture.compare, size.height <= 1080,
      let gpu, scaleError == nil, !inLiveResize,
      let target = Spatial.target(size, convertToBacking(bounds).size)
    else {
      fx = nil
      scaleStatus =
        scaleError
        ?? (picture.compare ? "Original | " + picture.mode.rawValue : picture.mode.rawValue)
      return nil
    }
    if let fx, fx.source == size, fx.target == target { return fx }
    fx = Spatial(gpu, size, target)
    if fx == nil { scaleError = "Scaling off · MetalFX unavailable" }
    scaleStatus =
      scaleError ?? picture.mode.rawValue
      + " · MetalFX → \(Int(target.width)) × \(Int(target.height))"
    return fx
  }
  var path = "Metal"
  var shown = 0
  var metrics = PresentationMetrics()
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    layer?.contentsGravity = .resizeAspect
    if let gpu, queue != nil {
      panel.device = gpu
      panel.framebufferOnly = false
      panel.maximumDrawableCount = 2
      panel.pixelFormat = .bgra8Unorm
      layer?.addSublayer(panel)
    }
  }
  required init?(coder: NSCoder) { fatalError() }
  var ratio = 16.0 / 9
  override func layout() {
    super.layout()
    let w = min(bounds.width, bounds.height * ratio)
    let h = w / ratio
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    panel.frame = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    CATransaction.commit()
  }
  func demoFrame(_ image: CGImage) {
    if ratio != 16.0 / 9 {
      ratio = 16.0 / 9
      needsLayout = true
    }
    if queue == nil {
      layer?.contents = image
      shown += 1
    } else {
      displayFrame(CIImage(cgImage: image))
    }
  }
  func displayPixel(_ pixel: CVPixelBuffer) {
    if queue != nil {
      displayFrame(nil, pixel)
      return
    }
    guard CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return }
    defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
    guard let data = CVPixelBufferGetBaseAddress(pixel),
      let ctx = CGContext(
        data: data, width: CVPixelBufferGetWidth(pixel), height: CVPixelBufferGetHeight(pixel),
        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: space,
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
          | CGImageAlphaInfo.noneSkipFirst.rawValue),
      let img = ctx.makeImage()
    else { return }
    layer?.contents = img
    shown += 1
  }
  func displayFrame(_ image: CIImage?, _ pixel: CVPixelBuffer? = nil) {
    let size: CGSize
    if let pixel {
      size = CGSize(width: CVPixelBufferGetWidth(pixel), height: CVPixelBufferGetHeight(pixel))
    } else if let image {
      size = image.extent.size
    } else {
      return
    }
    if ratio != size.width / size.height {
      ratio = size.width / size.height
      needsLayout = true
    }
    if let queue {
      let scale = configureScale(size)
      let output = scale?.target ?? size
      if panel.drawableSize != output { panel.drawableSize = output }
      guard let cmd = queue.makeCommandBuffer(), let surface = panel.nextDrawable() else { return }
      let dst = scale?.input ?? surface.texture
      if let pixel, decoder?.encode(pixel, dst, cmd, picture) == true {
        path = "Metal NV12"
      } else {
        guard let frame = image ?? pixel.map({ CIImage(cvPixelBuffer: $0) }) else { return }
        path = picture.mode == .direct ? "Core Image" : "Core Image · picture filters unavailable"
        let input = frame
        ci.render(input, to: dst, commandBuffer: cmd, bounds: frame.extent, colorSpace: space)
      }
      if let scale, !scale.encode(cmd, to: surface.texture) {
        scaleError = "Scaling off · MetalFX output failed"
        fx = nil
        return
      }
      let metrics = self.metrics
      surface.addPresentedHandler { drawable in
        if drawable.presentedTime > 0 { metrics.presented() }
      }
      cmd.addCompletedHandler { [weak self] buffer in
        if buffer.status == .error {
          let reason = buffer.error?.localizedDescription ?? "GPU error"
          DispatchQueue.main.async {
            guard let self, self.metrics === metrics else { return }
            if let scale, self.fx === scale {
              self.scaleError = "Scaling off · MetalFX failed · " + reason
              self.fx = nil
            } else if scale == nil {
              self.scaleError = "GPU error · " + reason
            }
          }
          return
        }
        metrics.completed(milliseconds: (buffer.gpuEndTime - buffer.gpuStartTime) * 1000)
      }
      cmd.present(surface)
      cmd.commit()
    } else {
      guard let frame = image, let image = ci.createCGImage(frame, from: frame.extent) else {
        return
      }
      layer?.contents = image
    }
    shown += 1
  }
}
struct Display: NSViewRepresentable {
  let screen: Screen
  func makeNSView(context: Context) -> Screen { screen }
  func updateNSView(_ view: Screen, context: Context) {}
}
