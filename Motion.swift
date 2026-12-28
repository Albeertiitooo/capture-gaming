import Foundation
import VideoToolbox
import QuartzCore

let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

func makeBuffer(_ w:Int,_ h:Int)->CVPixelBuffer? {
    var p:CVPixelBuffer?
    let opts = [kCVPixelBufferIOSurfacePropertiesKey:[:] as CFDictionary,kCVPixelBufferMetalCompatibilityKey:true] as CFDictionary
    CVPixelBufferCreate(nil,w,h,nv12,opts,&p)
    return p
}

// Two originals produce one midpoint. Keep only the most recent pair.
final class Motion {
    let engine:String
    var config:VTLowLatencyFrameInterpolationConfiguration?
    init(_ engine:String="Auto"){self.engine=engine}
    let processor = VTFrameProcessor()
    var active = false
    var flow:Flow?
    var preparing=false
    var fallback=false
    var reason=""
    func switchEngine(_ stage:String){
        preparing=false
        reason=stage
        if engine=="Apple" {failure=stage;pending=[];return}
        fallback=true
        detail="Loading Metal"
        preparing=true
        DispatchQueue.global(qos:.userInitiated).async { [self] in
            let engine=Flow()
            DispatchQueue.main.async {
                self.flow=engine;self.preparing=false
                if engine==nil {self.failure="Metal unavailable"}
            }
        }
    }
    func complete(_ dst:CVPixelBuffer,_ pixel:CVPixelBuffer,_ start:Double){
        interval=(CACurrentMediaTime()-start)*1000
        created+=1
        missed+=pending.count
        pending=[dst,pixel]
        detail=String(format:"%@ %.1f ms",fallback ? "Metal Flow":"Apple AI",interval)
    }
    var busy = false
    var previous:VTFrameProcessorFrame?
    var pending:[CVPixelBuffer] = []
    var detail = "Starting"
    var failure = ""
    var created = 0, missed = 0
    var interval = 0.0
    var last = -1.0
    var size = 0, height = 0
    var serial:Int64 = 0
    deinit {if active {processor.endSession()}}
    func accept(_ pixel:CVPixelBuffer,time:Double) {
        guard failure.isEmpty else{return}
        // Select every other sample at 60 Hz. Do not discard native 30 Hz frames.
        if last>=0 && time>=last && time-last < 0.024 {return}
        if busy {missed += 1;return}
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
        guard CVPixelBufferGetPixelFormatType(pixel)==nv12 else{failure="NV12 required";return}
        if preparing {pending=[pixel];return}
        if !active && !fallback {
            size=w;height=h
            if engine=="Metal" {switchEngine("Manual");return}
            guard VTLowLatencyFrameInterpolationConfiguration.isSupported,
                  let config=VTLowLatencyFrameInterpolationConfiguration(frameWidth:w,frameHeight:h,numberOfInterpolatedFrames:1)
            else{switchEngine("Format");return}
            self.config=config
            preparing=true
            pending=[pixel]
            DispatchQueue.global(qos:.userInitiated).async { [self] in
                do {
                    try processor.startSession(configuration:config)
                    DispatchQueue.main.async {self.active=true;self.preparing=false}
                } catch {
                    DispatchQueue.main.async {self.switchEngine("Startup \(errorDetail(error))")}
                }
            }
            return
        }
        guard size==w,height==h else{failure="Reconnect the video source";return}
        serial += 2
        guard let current = VTFrameProcessorFrame(buffer:pixel,presentationTimeStamp:CMTime(value:serial,timescale:60)) else{failure="Unsupported input";return}
        defer {previous = current; last = time}
        guard let old = previous,time>last,time-last<0.09 else{pending=[pixel];return}
        guard let dst=(fallback ? makeBuffer(w,h):appleBuffer(config?.destinationPixelBufferAttributes ?? [:],w,h)) else{failure="Out of memory";return}
        CVBufferPropagateAttachments(pixel,dst)
        busy=true
        let start=CACurrentMediaTime()
        if let flow {
            flow.interpolate(old.buffer,pixel,dst){[self] ok in
                busy=false
                if ok {complete(dst,pixel,start)} else {failure="Motion estimation unavailable"}
            }
            return
        }
        guard let mid=VTFrameProcessorFrame(buffer:dst,presentationTimeStamp:CMTime(value:serial-1,timescale:60)),
              let request=VTLowLatencyFrameInterpolationParameters(sourceFrame:current,previousFrame:old,interpolationPhase:[0.5],destinationFrames:[mid])
        else{busy=false;switchEngine("Parameters");return}
        processor.process(parameters:request){ [self] _,error in
            DispatchQueue.main.async {
                self.busy=false
                if let error {self.switchEngine("Processing \(errorDetail(error))");return}
                self.complete(dst,pixel,start)
            }
        }
    }
}
