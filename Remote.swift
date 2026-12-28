import AppKit
@preconcurrency import ScreenCaptureKit
import CoreMedia

// Only the window explicitly shared through macOS is used. Audio stays with the client.
final class Remote:NSObject,SCStreamOutput,SCStreamDelegate,SCContentSharingPickerObserver {
    private let picker=SCContentSharingPicker.shared
    private var stream:SCStream?
    private var open=false
    let receiver:Receiver
    let end:(String)->Void
    let queue=DispatchQueue(label:"gaming.remote.frames",qos:.userInteractive)
    init(_ receiver:Receiver,_ end:@escaping(String)->Void){
        self.receiver=receiver; self.end=end
    }
    func select(){
        open=true
        var policy=SCContentSharingPickerConfiguration()
        policy.allowedPickerModes=[.singleWindow]
        policy.excludedBundleIDs=[Bundle.main.bundleIdentifier ?? "com.lomoalb.capturegaming"]
        policy.allowsChangingSelectedContent=false
        picker.defaultConfiguration=policy
        picker.add(self)
        picker.isActive=true
        picker.present()
    }
    func stop(){
        guard open else{return}
        open=false
        picker.remove(self)
        picker.isActive=false
        let previous=stream
        stream=nil
        previous?.stopCapture { _ in }
    }
    func failed(_ message:String){
        DispatchQueue.main.async { [weak self] in
            guard let self,self.open else{return}
            self.end(message)
        }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?){
        failed("Selección cancelada")
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error){
        failed("Selector · "+error.localizedDescription)
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?){
        DispatchQueue.main.async { [weak self] in
            guard let self,self.open,self.stream==nil else{return}
            guard filter.style == .window else{self.failed("Selecciona solo la ventana del juego");return}
            let c=SCStreamConfiguration()
            c.width=1920;c.height=1080;c.preservesAspectRatio=true;c.scalesToFit=true
            c.pixelFormat=nv12;c.minimumFrameInterval=CMTime(value:1,timescale:60)
            c.queueDepth=3;c.showsCursor=false;c.ignoreShadowsSingleWindow=true
            c.capturesAudio=false;c.captureMicrophone=false;c.includeChildWindows=false
            let capture=SCStream(filter:filter,configuration:c,delegate:self)
            self.stream=capture
            do{
                try capture.addStreamOutput(self,type:.screen,sampleHandlerQueue:self.queue)
                capture.startCapture{ [weak self] error in
                    if let error {self?.failed("Remote · "+error.localizedDescription)}
                }
            }catch{self.failed(error.localizedDescription)}
        }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error){failed("Remote · "+error.localizedDescription)}
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .screen, sample.isValid,
              let data=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let code=data.first?[.status] as? Int,code==SCFrameStatus.complete.rawValue,
              let image=sample.imageBuffer else{return}
        forward(image,time:sample.presentationTimeStamp.seconds)
    }
    func forward(_ image:CVPixelBuffer,time:Double){
        receiver.push(image,time:time.isFinite ? time:CACurrentMediaTime())
    }
}

extension Player {
    func launchClient(){
        guard let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.jarvansun.sunbox") else {
            state="No se encontró Starfold. Abre Remote Play en el navegador.";return
        }
        NSWorkspace.shared.openApplication(at:url,configuration:.init()){ _,error in
            if let error {DispatchQueue.main.async {self.state=error.localizedDescription}}
        }
    }
    func connectRemote(){
        stop()
        guard screen.queue != nil else{state="Remote requiere Metal";return}
        let id=token
        state="Elige la ventana del juego en el selector de macOS"
        let sink=Receiver()
        receiver=sink
        resetMotion()
        sink.deliver={ [weak self] pixel,time in
            guard let self,self.token==id else{return}
            if !self.live {
                self.live=true;self.clock();self.count()
                self.sound="Audio en el cliente"
            }
            if self.state != "REMOTE PLAY" {self.state="REMOTE PLAY"}
            self.resolution="\(CVPixelBufferGetWidth(pixel)) × \(CVPixelBufferGetHeight(pixel))"
            self.ingest(pixel,time)
        }
        let source=Remote(sink){ [weak self] message in
            guard let self,self.token==id else{return}
            self.stop();self.state=message
        }
        remote=source
        source.select()
    }
}
