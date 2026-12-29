import Foundation
import MetalFX

// One queue, ordered work. Reuse private textures until the input or target changes.
final class Spatial {
    let source, target: CGSize
    let scaler: MTLFXSpatialScaler
    let input, output: MTLTexture

    static func target(_ src: CGSize, _ view: CGSize) -> CGSize? {
        guard src.width > 0, src.height > 0 else { return nil }
        let factor = min(2, view.width/src.width, view.height/src.height)
        guard factor >= 1.05 else { return nil }
        return CGSize(width: floor(src.width*factor), height: floor(src.height*factor))
    }

    init?(_ gpu: MTLDevice, _ src: CGSize, _ dst: CGSize) {
        guard MTLFXSpatialScalerDescriptor.supportsDevice(gpu) else { return nil }
        let d = MTLFXSpatialScalerDescriptor()
        d.inputWidth = Int(src.width)
        d.inputHeight = Int(src.height)
        d.outputWidth = Int(dst.width)
        d.outputHeight = Int(dst.height)
        d.colorTextureFormat = .bgra8Unorm
        d.outputTextureFormat = .bgra8Unorm
        d.colorProcessingMode = .perceptual
        func texture(_ size: CGSize, _ usage: MTLTextureUsage) -> MTLTexture? {
            let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                width: Int(size.width), height: Int(size.height), mipmapped: false)
            t.storageMode = .private
            t.usage = usage
            return gpu.makeTexture(descriptor: t)
        }
        guard let fx = d.makeSpatialScaler(device: gpu),
              let srcTexture = texture(src, fx.colorTextureUsage.union([.shaderRead,.shaderWrite,.renderTarget])),
              let dstTexture = texture(dst, fx.outputTextureUsage) else { return nil }
        source = src
        target = dst
        scaler = fx
        input = srcTexture
        output = dstTexture
        fx.colorTexture = input
        fx.outputTexture = output
    }

    func encode(_ cmd: MTLCommandBuffer, to dst: MTLTexture) -> Bool {
        guard dst.width == output.width, dst.height == output.height else { return false }
        scaler.encode(commandBuffer: cmd)
        guard let blit = cmd.makeBlitCommandEncoder() else { return false }
        blit.copy(from: output, to: dst)
        blit.endEncoding()
        return true
    }
}
