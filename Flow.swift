import Foundation
import CoreVideo
import Metal
import QuartzCore

// Block matching on luma, then a midpoint warp. Both passes run on the GPU.
// The low-confidence path limits double images around occlusions.
private let flowSource = """
#include <metal_stdlib>
using namespace metal;
constexpr sampler sm(coord::pixel,address::clamp_to_edge,filter::linear);
float cost(texture2d<float> a,texture2d<float> b,float2 center,float2 delta){
    float err=0;
    for(int j=-9;j<=9;j+=6)
      for(int i=-9;i<=9;i+=6) {
        float2 p=center+float2(i,j);
        err+=abs(a.sample(sm,p-delta*0.5).r-b.sample(sm,p+delta*0.5).r);
      }
    return err;
}
kernel void estimate(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]],
                     texture2d<float, access::write> field [[texture(2)]],uint2 gid [[thread_position_in_grid]]){
    float2 c=float2(gid)*16.0+8;
    float2 v=0;
    float best=cost(a,b,c,v);
    if(best>0.045){
        for(int step=32;step>=2;step/=2){
            float2 orig=v;
            for(int j=-1;j<=1;j++) for(int i=-1;i<=1;i++) {
                if(i==0 && j==0) continue;
                float2 d=orig+float2(i,j)*float(step);
                float e=cost(a,b,c,d)+0.001*length(d);
                if(e<best){best=e;v=d;}
            }
        }
    }
    field.write(float4(v,best,0),gid);
}
kernel void warp(texture2d<float> a [[texture(0)]],texture2d<float> b [[texture(1)]],
                 texture2d<float> field [[texture(2)]],texture2d<float,access::write> out [[texture(3)]],
                 constant float &scale [[buffer(0)]],uint2 gid [[thread_position_in_grid]]){
    float2 p=float2(gid)+0.5;
    float3 flow=field.sample(sm,p*scale/16.0).xyz;
    float2 delta=flow.xy*(0.5/scale);
    float4 left=a.sample(sm,p-delta),right=b.sample(sm,p+delta);
    float4 est=mix(left,right,0.5);
    float confidence=1.0-smoothstep(0.35,1.8,flow.z);
    out.write(mix(b.sample(sm,p),est,confidence),gid);
}
"""

final class Flow {
    let queue:MTLCommandQueue
    let estimate,warp:MTLComputePipelineState
    let cache:CVMetalTextureCache
    var field:MTLTexture?
    init?(){
        var c:CVMetalTextureCache?
        guard let gpu=MTLCreateSystemDefaultDevice(),let q=gpu.makeCommandQueue(),
              CVMetalTextureCacheCreate(nil,nil,gpu,nil,&c)==0,let c,
              let lib=try? gpu.makeLibrary(source:flowSource,options:nil),
              let f=lib.makeFunction(name:"estimate"),let g=lib.makeFunction(name:"warp"),
              let e=try? gpu.makeComputePipelineState(function:f),
              let w=try? gpu.makeComputePipelineState(function:g) else{return nil}
        cache=c;queue=q;estimate=e;warp=w
    }
    func interpolate(_ a:CVPixelBuffer,_ b:CVPixelBuffer,_ dst:CVPixelBuffer,done:@escaping(Bool)->Void){
        let w=CVPixelBufferGetWidth(b),h=CVPixelBufferGetHeight(b)
        if field==nil || field?.width != (w+15)/16 || field?.height != (h+15)/16 {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:(w+15)/16,height:(h+15)/16,mipmapped:false)
            d.usage=[.shaderRead,.shaderWrite];d.storageMode = .private
            field=queue.device.makeTexture(descriptor:d)
        }
        var keep=[CVMetalTexture]()
        func plane(_ p:CVPixelBuffer,_ k:Int)->MTLTexture?{
            var ref:CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil,cache,p,nil,k==0 ? .r8Unorm:.rg8Unorm,w/(k+1),h/(k+1),k,&ref)
            guard let ref else{return nil}
            keep.append(ref)
            return CVMetalTextureGetTexture(ref)
        }
        guard let y1=plane(a,0),let y2=plane(b,0),let y=plane(dst,0),let uv1=plane(a,1),let uv2=plane(b,1),let uv=plane(dst,1),
              let field,let cmd=queue.makeCommandBuffer(),let enc=cmd.makeComputeCommandEncoder() else{done(false);return}
        let group=MTLSize(width:8,height:8,depth:1)
        enc.setComputePipelineState(estimate)
        enc.setTextures([y1,y2,field],range:0..<3)
        enc.dispatchThreads(MTLSize(width:field.width,height:field.height,depth:1),threadsPerThreadgroup:group)
        enc.memoryBarrier(scope:.textures)
        enc.setComputePipelineState(warp)
        for (i,planes) in [[y1,y2,field,y],[uv1,uv2,field,uv]].enumerated(){
            var scale=Float(i+1)
            enc.setTextures(planes,range:0..<4)
            enc.setBytes(&scale,length:4,index:0)
            enc.dispatchThreads(MTLSize(width:planes[3].width,height:planes[3].height,depth:1),threadsPerThreadgroup:group)
        }
        enc.endEncoding()
        cmd.addCompletedHandler { [keep] result in
            withExtendedLifetime((a,b,dst,keep)){}
            DispatchQueue.main.async{done(result.status == .completed)}
        }
        cmd.commit()
    }
}
