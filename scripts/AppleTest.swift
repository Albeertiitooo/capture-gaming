import Foundation
import VideoToolbox
import Metal
let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

func errorDetail(_ error:Error)->String {
    let n=error as NSError
    return "\(n.domain) \(n.code) · \(n.localizedDescription)"
}

// Allocate the exact buffer layout requested by the current VT model.
func appleBuffer(_ attributes:[String:any Sendable],_ width:Int,_ height:Int)->CVPixelBuffer? {
    var p:CVPixelBuffer?
    let status=CVPixelBufferCreate(nil,width,height,nv12,attributes as CFDictionary,&p)
    guard status==kCVReturnSuccess,let p else{return nil}
    CVBufferSetAttachment(p,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,.shouldPropagate)
    CVBufferSetAttachment(p,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,.shouldPropagate)
    CVBufferSetAttachment(p,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_ITU_R_709_2,.shouldPropagate)
    return p
}

enum AppleTest {
    static func run()->String {
        let header="Metal · "+(MTLCreateSystemDefaultDevice()?.name ?? "unavailable")
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else{return header+" · Interpolation unsupported"}
        return ([header]+[1920,1280,960].map(trial)).joined(separator:"\n")
    }
    static func trial(_ w:Int)->String{
        let h=w*9/16, tag="\(w) × \(w*9/16) · "
        guard let c=VTLowLatencyFrameInterpolationConfiguration(frameWidth:w,frameHeight:h,numberOfInterpolatedFrames:1) else{return tag+"Configuration rejected"}
        let vt=VTFrameProcessor()
        do{try vt.startSession(configuration:c)}catch{return tag+"Startup · "+errorDetail(error)}
        defer {vt.endSession()}
        var frames=[VTFrameProcessorFrame]()
        for i in 0...2 {
            guard let p=appleBuffer(i==1 ? c.destinationPixelBufferAttributes:c.sourcePixelBufferAttributes,w,h),
                  CVPixelBufferLockBaseAddress(p,[])==kCVReturnSuccess else{return tag+"Allocation failed"}
            for k in 0...1 {
                let stride=CVPixelBufferGetBytesPerRowOfPlane(p,k)
                if let ptr=CVPixelBufferGetBaseAddressOfPlane(p,k) {
                    memset(ptr,k==0 ? (i==1 ? 0:64):128,stride*CVPixelBufferGetHeightOfPlane(p,k))
                    if k==0 && i != 1 {
                        for y in (h/4)..<(3*h/4){memset(ptr.advanced(by:y*stride+w/4+i*8),210,w/4)}
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(p,[])
            guard let f=VTFrameProcessorFrame(buffer:p,presentationTimeStamp:CMTime(value:Int64(i),timescale:60)) else{return tag+"Invalid frame"}
            frames.append(f)
        }
        guard let req=VTLowLatencyFrameInterpolationParameters(sourceFrame:frames[2],previousFrame:frames[0],interpolationPhase:[0.5],destinationFrames:[frames[1]]) else{return tag+"Parameters rejected"}
        final class Result {var failure:String?}
        let result=Result(), sem=DispatchSemaphore(value:0)
        vt.process(parameters:req){ _,err in
            result.failure=err.map(errorDetail)
            sem.signal()
        }
        guard sem.wait(timeout:.now()+8) == .success else{return tag+"Timed out"}
        if let message=result.failure{return tag+"Processing · "+message}
        let out=frames[1].buffer
        guard CVPixelBufferLockBaseAddress(out,.readOnly)==0 else{return tag+"Unreadable output"}
        defer{CVPixelBufferUnlockBaseAddress(out,.readOnly)}
        guard let luma=CVPixelBufferGetBaseAddressOfPlane(out,0) else{return tag+"Missing luma plane"}
        let row=luma.advanced(by:(h/2)*CVPixelBufferGetBytesPerRowOfPlane(out,0)).assumingMemoryBound(to:UInt8.self)
        return tag+(Int(row[3*w/8])-Int(row[w/8])>50 ? "Frame generated and verified":"Unexpected output")
    }
}

print(AppleTest.run())
