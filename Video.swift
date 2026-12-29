import AppKit
import CoreVideo
import Metal
import QuartzCore

let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

// Reference black and white are 16 and 235 for limited-range 8-bit video.
private let source = """
  #include <metal_stdlib>
  using namespace metal;
  kernel void decode(texture2d<float, access::read> luma [[texture(0)]],
                     texture2d<float, access::sample> uv [[texture(1)]],
                     texture2d<float, access::write> dst [[texture(2)]],
                     constant float4 &params [[buffer(0)]], constant float4 &look [[buffer(1)]], uint2 p [[thread_position_in_grid]]) {
      uint2 end = uint2(luma.get_width(), luma.get_height());
      if(any(p >= end)) return;
      float y = luma.read(p).r;
      bool apply = look.x > 0.0f && (look.w == 0.0f || p.x >= end.x/2u);
      if(apply && all(p>uint2(0)) && all(p+1u<end)) {
          float n=luma.read(p-uint2(0,1)).r, s0=luma.read(p+uint2(0,1)).r;
          float w=luma.read(p-uint2(1,0)).r, e=luma.read(p+uint2(1,0)).r;
          float lo=min(y,min(min(n,s0),min(w,e)));
          float hi=max(y,max(max(n,s0),max(w,e)));
          float sum=n+s0+w+e;
          // Smooth small luma steps, leaving text and strong edges alone.
          float flat=1.0f-smoothstep(0.012f,0.065f,hi-lo);
          float base=mix(y,0.25f*sum,look.x*flat);
          if(look.y>0.0f) {
              // Luma adaptation of AMD FidelityFX CAS, sharpen-only cross kernel.
              // See Licenses/FidelityFX-CAS.txt. Limit overshoot on compressed video.
              float amp=saturate(min(lo,1.0f-hi)/max(hi,0.0001f));
              float weight=-sqrt(amp)/(8.0f-3.0f*look.y);
              float detail=(sum-4.0f*y)*weight/(1.0f+4.0f*weight);
              base+=clamp(detail,-0.045f,0.045f)*look.y*(1.0f-flat);
          }
          y=base;
      }
      constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
      float2 c = uv.sample(s,(float2(p)+0.5)/float2(end)).rg - 128.0/255.0;
      if(params.y == 0.0){y = (255*y-16)/219; c *= 255.0/224.0;}
      if(apply && look.z>0.0f) {
          y+=0.18f*y*(1.0f-y)*(y-0.5f);
          c*=1.055f;
      }
      float3 rgb = params.z > 0.0 ?
          float3(y+1.402*c.y, y-0.344136*c.x-0.714136*c.y, y+1.772*c.x) :
          float3(y+1.5748*c.y, y-0.187324*c.x-0.468124*c.y, y+1.8556*c.x);
      if(look.w>0.0f && p.x==end.x/2u) rgb=float3(0.28f,0.94f,0.76f);
      dst.write(float4(saturate(rgb),1.0),p);
  }
  """

final class Decoder {
  let pipeline: MTLComputePipelineState
  let cache: CVMetalTextureCache
  init?(_ gpu: MTLDevice?) {
    var c: CVMetalTextureCache?
    guard let gpu, CVMetalTextureCacheCreate(nil, nil, gpu, nil, &c) == 0, let c,
      let lib = try? gpu.makeLibrary(source: source, options: nil),
      let f = lib.makeFunction(name: "decode"),
      let p = try? gpu.makeComputePipelineState(function: f)
    else { return nil }
    pipeline = p
    cache = c
  }
  func encode(
    _ input: CVPixelBuffer, _ dst: MTLTexture, _ cmd: MTLCommandBuffer, _ picture: Picture
  )
    -> Bool
  {
    let type = CVPixelBufferGetPixelFormatType(input)
    let full = type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    guard full || type == nv12 else { return false }
    let matrix = CVBufferCopyAttachment(input, kCVImageBufferYCbCrMatrixKey, nil) as? String
    guard
      matrix == nil || matrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String
        || matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String
    else { return false }
    func plane(_ n: Int, _ fmt: MTLPixelFormat) -> CVMetalTexture? {
      var t: CVMetalTexture?
      CVMetalTextureCacheCreateTextureFromImage(
        nil, cache, input, nil, fmt, CVPixelBufferGetWidthOfPlane(input, n),
        CVPixelBufferGetHeightOfPlane(input, n), n, &t)
      return t
    }
    guard let a = plane(0, .r8Unorm), let b = plane(1, .rg8Unorm),
      let y = CVMetalTextureGetTexture(a), let uv = CVMetalTextureGetTexture(b),
      let enc = cmd.makeComputeCommandEncoder()
    else { return false }
    var params = SIMD4<Float>(
      0, full ? 1 : 0, matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String ? 1 : 0, 0)
    enc.setComputePipelineState(pipeline)
    enc.setTextures([y, uv, dst], range: 0..<3)
    enc.setBytes(&params, length: 16, index: 0)
    var look = picture.parameters(height: y.height)
    enc.setBytes(&look, length: 16, index: 1)
    enc.dispatchThreads(
      MTLSize(width: y.width, height: y.height, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    enc.endEncoding()
    cmd.addCompletedHandler { _ in withExtendedLifetime((a, b, input)) {} }
    return true
  }
}

// Synthetic limited-range NV12, with moving stripes to check cadence and scaling.
final class TestSignal {
  let w = 1920, h = 1080
  private let buffers = VideoBufferPool()
  func frame(_ t: Double) -> CVPixelBuffer? {
    guard let p = buffers.take(w, h), CVPixelBufferLockBaseAddress(p, []) == 0 else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(p, []) }
    let x = Int(900 + 760 * sin(1.7 * t))
    let colors: [[Int32]] = [
      [180, 111, 55], [170, 158, 50], [100, 196, 93], [62, 203, 148], [92, 183, 193],
      [105, 101, 205], [186, 47, 151], [224, 128, 128],
    ]
    for k in 0...1 {
      guard let base = CVPixelBufferGetBaseAddressOfPlane(p, k) else { return nil }
      let stride = CVPixelBufferGetBytesPerRowOfPlane(p, k)
      let divisor = 1 + k
      let row = base.advanced(by: 320 / divisor * stride)
      memset(base, k == 0 ? 27 : 128, h / divisor * stride)
      for i in 0..<8 {
        let ptr = row.advanced(by: 144 + 204 * i)
        if k == 0 {
          memset(ptr, colors[i][0], 188)
        } else {
          for j in 0..<94 {
            ptr.storeBytes(of: UInt8(colors[i][1]), toByteOffset: j * 2, as: UInt8.self)
            ptr.storeBytes(of: UInt8(colors[i][2]), toByteOffset: j * 2 + 1, as: UInt8.self)
          }
        }
      }
      for i in 1..<(440 / divisor) { memcpy(row.advanced(by: i * stride), row, 1632 + 144) }
      for i in (232 / divisor)..<(848 / divisor) {
        memset(base.advanced(by: i * stride + (x & ~1)), k == 0 ? 235 : 128, 32)
      }
    }
    CVBufferSetAttachment(
      p, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    return p
  }
}
