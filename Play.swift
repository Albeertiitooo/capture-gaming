import SwiftUI
@preconcurrency import AVFoundation
import CoreImage
import Metal
import QuartzCore

let boundsHD = CGRect(x:0,y:0,width:1920,height:1080)
func pattern(_ t: Double) -> CGImage {
    let c = CGContext(data:nil,width:1920,height:1080,bitsPerComponent:8,bytesPerRow:7680,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(red:0.026,green:0.055,blue:0.102,alpha:1)
    c.fill(boundsHD)
    let colors:[[CGFloat]] = [[0.28,1,0.8],[0,0.8,1],[0.2,0.3,1],[0.8,0.1,1],[1,0.2,0.2],[1,0.8,0.2],[1,1,1],[0.5,0.5,0.5]]
    for (i,v) in colors.enumerated(){
        c.setFillColor(red:v[0],green:v[1],blue:v[2],alpha:1)
        c.fill(CGRect(x:164+200*i,y:370,width:192,height:340))
    }
    let x = 164 + 1576 * (t/3).truncatingRemainder(dividingBy:1)
    c.setFillColor(gray:1,alpha:1)
    c.fill(CGRect(x:x,y:284,width:16,height:512))
    return c.makeImage()!
}

final class Screen:NSView {
    let gpu = MTLCreateSystemDefaultDevice()
    lazy var queue = gpu?.makeCommandQueue()
    lazy var ci = gpu.map { CIContext(mtlDevice:$0,options:[.cacheIntermediates:false]) } ?? CIContext(options:[.useSoftwareRenderer:true])
    let panel = CAMetalLayer()
    let space = CGColorSpaceCreateDeviceRGB()
    lazy var decoder = Decoder(gpu)
    var sharp:Float=0
    var path="Metal"
    var shown = 0
    var gpuMS=0.0
    var displayed=0
    var generation=UUID()
    override init(frame:NSRect) {
        super.init(frame:frame)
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
    required init?(coder:NSCoder){fatalError()}
    var ratio = 16.0/9
    override func layout(){
        super.layout()
        let w = min(bounds.width,bounds.height*ratio), h = w/ratio
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.frame = CGRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h)
        CATransaction.commit()
    }
    func demoFrame(_ image:CGImage){
        if ratio != 16.0/9 {ratio = 16.0/9; needsLayout = true}
        if queue == nil {layer?.contents = image; shown += 1}
        else {displayFrame(CIImage(cgImage:image))}
    }
    func displayPixel(_ pixel:CVPixelBuffer){
        if queue != nil {displayFrame(CIImage(cvPixelBuffer:pixel),pixel);return}
        guard CVPixelBufferLockBaseAddress(pixel,.readOnly)==kCVReturnSuccess else{return}
        defer {CVPixelBufferUnlockBaseAddress(pixel,.readOnly)}
        guard let data = CVPixelBufferGetBaseAddress(pixel),
              let ctx = CGContext(data:data,width:CVPixelBufferGetWidth(pixel),height:CVPixelBufferGetHeight(pixel),bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),space:space,bitmapInfo:CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
              let img = ctx.makeImage() else{return}
        layer?.contents = img; shown += 1
    }
    func displayFrame(_ frame:CIImage,_ pixel:CVPixelBuffer?=nil){
        let size = frame.extent.size
        if ratio != size.width/size.height { ratio = size.width/size.height; needsLayout = true }
        if let queue {
            if panel.drawableSize != size { panel.drawableSize = size }
            guard let cmd = queue.makeCommandBuffer(),let surface = panel.nextDrawable() else{return}
            if let pixel,decoder?.encode(pixel,surface.texture,cmd,sharp)==true {
                path="Metal NV12"
            } else {
                path="Core Image"
                let input=sharp>0 ? frame.clampedToExtent().applyingFilter("CISharpenLuminance",parameters:["inputSharpness":sharp]).cropped(to:frame.extent):frame
                ci.render(input,to:surface.texture,commandBuffer:cmd,bounds:frame.extent,colorSpace:space)
            }
            let id=generation
            surface.addPresentedHandler { [weak self] d in
                if d.presentedTime>0 {DispatchQueue.main.async {if self?.generation==id {self?.displayed+=1}}}
            }
            cmd.addCompletedHandler { [weak self] buffer in
                let ms=(buffer.gpuEndTime-buffer.gpuStartTime)*1000
                DispatchQueue.main.async {if let self,self.generation==id {self.gpuMS=self.gpuMS*0.9+ms*0.1}}
            }
            cmd.present(surface)
            cmd.commit()
        } else {
            guard let image = ci.createCGImage(frame,from:frame.extent) else{return}
            layer?.contents = image
        }
        shown += 1
    }
}
struct Display:NSViewRepresentable {
    let screen:Screen
    func makeNSView(context:Context)->Screen { screen }
    func updateNSView(_ view:Screen,context:Context){}
}

// Allow at most one waiting frame between the capture queue and the UI.
final class Receiver:NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let lock = NSLock()
    var latest:CVPixelBuffer?
    var latestTime=0.0
    var received = 0, skipped = 0
    var deliver:((CVPixelBuffer,Double)->Void)?
    func push(_ pixel:CVPixelBuffer,time:Double=CACurrentMediaTime()){
        lock.lock()
        received += 1
        let waiting = latest != nil
        if waiting { skipped += 1 }
        latest = pixel;latestTime=time
        lock.unlock()
        if waiting {return}
        DispatchQueue.main.async { [weak self] in
            guard let self else{return}
            self.lock.lock()
            let frame = self.latest, time=self.latestTime
            self.latest = nil
            self.lock.unlock()
            if let frame { self.deliver?(frame,time) }
        }
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection){
        if let pixel = CMSampleBufferGetImageBuffer(sample){push(pixel,time:sample.presentationTimeStamp.seconds.isFinite ? sample.presentationTimeStamp.seconds:CACurrentMediaTime())}
    }
    func captureOutput(_ output:AVCaptureOutput,didDrop sample:CMSampleBuffer,from connection:AVCaptureConnection){
        lock.lock(); skipped += 1; lock.unlock()
    }
}

func score(_ w:Int,_ h:Int,_ hz:Double,_ raw:Bool)->Int {
    guard w<=1920,h<=1080,hz>=23 else{return -1}
    return (hz>=59 ? 4000000:0)+w*h+(raw ? 10000:0)+Int(min(60,hz))
}
func configure(_ device:AVCaptureDevice)throws {
    var best = -1
    var chosen:(AVCaptureDevice.Format,CMTime)?
    for format in device.formats {
        let desc = format.formatDescription
        let d = CMVideoFormatDescriptionGetDimensions(desc)
        let raw = [kCVPixelFormatType_422YpCbCr8,kCVPixelFormatType_422YpCbCr8_yuvs,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange].contains(CMFormatDescriptionGetMediaSubType(desc))
        for range in format.videoSupportedFrameRateRanges where range.minFrameRate<=60.01 {
            let rank = score(Int(d.width),Int(d.height),range.maxFrameRate,raw)
            if rank>best {
                best = rank
                chosen = (format,range.maxFrameRate>60.01 ? CMTime(value:1,timescale:60):range.minFrameDuration)
            }
        }
    }
    guard let (format,duration) = chosen else{return}
    try device.lockForConfiguration()
    defer {device.unlockForConfiguration()}
    device.activeFormat = format
    device.activeVideoMinFrameDuration = duration
    device.activeVideoMaxFrameDuration = duration
}
final class Player:NSObject,ObservableObject {
    @Published var route=0
    var remoteMode:Bool {route != 0}
    var endXbox:(()->Void)?
    var remote:Remote?
    @Published var engine="Auto"
    @Published var appleStatus=""
    @Published var testing=false
    func testApple(){
        stop()
        testing=true
        appleStatus="Probando VideoToolbox…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result=AppleTest.run()
            DispatchQueue.main.async {self.appleStatus=result;self.testing=false}
        }
    }
    @Published var extra=false
    @Published var smooth=false
    @Published var buffer=0
    @Published var details=""
    @Published var sharp=0.0 {didSet{screen.sharp=Float(sharp)}}
    @Published var muted=false {didSet{setGain()}}
    func setGain(){let gain:Float=muted ? 0:Float(volume);monitor?.volume=gain;custom?.volume=gain}
    @Published var copied=false
    var history=[String]()
    func report(){
        let heading=["Capture Gaming 0.4",appleStatus,engine,ProcessInfo.processInfo.operatingSystemVersionString,screen.gpu?.name ?? "CPU",demo ? "Señal sintética":(route==1 ? "WebRTC":remoteMode ? "Ventana":"USB"),smooth ? "30 → 60":"Directo","Nitidez \(Int(sharp*100)) %",buffer==0 ? "Audio del sistema":"Búfer de audio \(buffer) ms",motion?.reason ?? "",sound,"Últimas muestras, a intervalos de un segundo"]
        let clipboard=NSPasteboard.general
        clipboard.clearContents()
        clipboard.setString((heading+history).joined(separator:"\n"),forType:.string)
        copied=true
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5){self.copied=false}
    }
    var custom:Monitor?
    var motion:Motion?
    var link:CADisplayLink?
    var signal:TestSignal?
    var startTime=0.0
    var sampleIndex = -1
    var countIn=0
    func resetMotion(){
        motion = smooth && screen.queue != nil ? Motion(engine):nil

    }
    func ingest(_ pixel:CVPixelBuffer,_ time:Double){
        countIn+=1
        if let m=motion,m.failure.isEmpty {m.accept(pixel,time:time)}
        if motion == nil || motion?.failure.isEmpty==false {screen.displayPixel(pixel)}
    }
    @objc func tick(_ sender:CADisplayLink) {
        if demo {
            let time=sender.targetTimestamp-startTime
            if screen.queue == nil {screen.demoFrame(pattern(time));return}
            let i=Int((time*30).rounded(.down))
            if motion==nil || motion?.failure.isEmpty==false || sampleIndex != i {
                sampleIndex=i
                if let p=signal?.frame(time){ingest(p,Double(i)/30)}
            }
        }
        if let m=motion,m.failure.isEmpty,!m.pending.isEmpty {screen.displayPixel(m.pending.removeFirst())}
    }
    func clock(){
        startTime=CACurrentMediaTime();sampleIndex = -1
        let l=screen.displayLink(target:self,selector:#selector(tick(_:)))
        l.preferredFrameRateRange=CAFrameRateRange(minimum:30,maximum:60,preferred:60)
        l.add(to:.main,forMode:.common)
        link=l
    }
    @Published var cameras:[AVCaptureDevice] = []
    @Published var inputs:[AVCaptureDevice] = []
    @Published var video = ""
    @Published var audio = ""
    @Published var state = "Elige la capturadora o prueba la pantalla"
    @Published var sound = ""
    @Published var stats = ""
    @Published var live = false
    @Published var clean = false
    @Published var demo = false
    @Published var volume = 0.45 {didSet{setGain()}}
    let screen = Screen(frame:NSRect(x:0,y:0,width:960,height:540))
    let worker = DispatchQueue(label:"play.session",qos:.userInitiated)
    let frames = DispatchQueue(label:"play.frames",qos:.userInteractive)
    var receiver:Receiver?
    var monitor:AVCaptureAudioPreviewOutput?
    var sessions:[AVCaptureSession] = [] // worker only
    var token = UUID()

    var meters:Timer?
    var resolution = ""
    func refresh(){
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes:[.external],mediaType:.video,position:.unspecified).devices
        inputs = AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone,.external],mediaType:.audio,position:.unspecified).devices.filter{
            $0.transportType == 0x75736220 || $0.localizedName.lowercased().contains("usb") || $0.modelID.lowercased().contains("macrosilicon")
        }
        if !cameras.contains(where:{$0.uniqueID==video}) {video = ""}
        if !inputs.contains(where:{$0.uniqueID==audio}) {audio = ""}
    }
    func stop(){
        let finish=endXbox;endXbox=nil;finish?()
        remote?.stop();remote=nil
        token = UUID()
        link?.invalidate();link=nil;signal=nil;motion=nil;meters?.invalidate()
        screen.generation=UUID();screen.displayed=0;screen.gpuMS=0;countIn=0;details="";clean=false;history=[]
        custom?.volume=0;custom?.engine.stop();custom=nil
        monitor?.volume = 0
        monitor = nil; receiver = nil
        live = false; demo = false; sound = ""; stats = ""; resolution = ""
        state = "Elige la capturadora o prueba la pantalla"
        worker.async { [self] in sessions.forEach{$0.stopRunning()}; sessions.removeAll() }
    }
    func count(){
        var last = CACurrentMediaTime()
        screen.shown = 0
        meters = Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in
            guard let self else{return}
            let now = CACurrentMediaTime()
            let elapsed=now-last
            let rate=Int((Double(self.screen.shown)/elapsed).rounded())
            let visible=Int((Double(self.screen.displayed)/elapsed).rounded())
            let presentation=visible==0 && rate>0 ? "presentación sin datos":"\(visible) fps visibles"
            let incoming=Int((Double(self.countIn)/elapsed).rounded())
            self.screen.shown=0;self.screen.displayed=0;self.countIn=0;last=now
            var lost=0
            if let r=self.receiver {r.lock.lock();lost=r.skipped;r.lock.unlock()}
            let mode=self.motion.map{$0.failure.isEmpty ? "\($0.detail) · \($0.created) generados · \($0.missed) omitidos":"Directo · "+$0.failure} ?? "Directo"
            let path=self.screen.queue==nil ? "CPU":self.screen.path
            self.stats="\(self.resolution)   ·   \(presentation)   ·   \(path)"
            self.details="\(incoming) fps de entrada · \(rate) enviados · \(lost) descartes · GPU "+String(format:"%.2f",self.screen.gpuMS)+" ms · "+mode
            if let custom=self.custom {self.sound=custom.fifo.summary()}
            self.history.append(self.stats+" · "+self.details)
            if self.history.count>30 {self.history.removeFirst()}
            if !self.demo && incoming==0 {self.state=self.route==1 ? "Esperando vídeo de la Xbox":self.remoteMode ? "Ventana sin cambios o en pausa":"Sin fotogramas · Comprueba HDMI y USB"}
        }
        if let meters {RunLoop.main.add(meters,forMode:.common)}
    }
    func test(){
        stop();demo=true;live=true
        state="Prueba de movimiento";resolution="1920 × 1080"
        signal=TestSignal();resetMotion();clock();count()
    }
    func start(){

        guard let camera = cameras.first(where:{$0.uniqueID==video}) else{return}
        let mic = inputs.first(where:{$0.uniqueID==audio})
        stop()
        let id = token
        let latency=buffer
        resetMotion()
        state = "Conectando…"
        Task { @MainActor [self] in
            let granted = await AVCaptureDevice.requestAccess(for:.video)
            guard id == token else{return}
            guard granted else{state = "Activa Cámara en Ajustes del Sistema → Privacidad y seguridad";return}
            var allowed = false
            if mic != nil {allowed = await AVCaptureDevice.requestAccess(for:.audio)}
            guard id == token else{return}
            if mic != nil && !allowed {sound = "Sin permiso de micrófono"}
            let r = Receiver()
            receiver = r
            r.deliver = { [weak self] pixel,time in
                guard let self,self.token==id else{return}
                if !self.live || self.state != camera.localizedName {
                    self.state = camera.localizedName
                    self.live = true
                }
                self.resolution = "\(CVPixelBufferGetWidth(pixel)) × \(CVPixelBufferGetHeight(pixel))"
                self.ingest(pixel,time)
            }
            let source = allowed ? mic:nil
            let software = screen.queue == nil
            worker.async { [self] in
                do {
                    let session = AVCaptureSession()
                    let input = try AVCaptureDeviceInput(device:camera)
                    let out = AVCaptureVideoDataOutput()
                    if software {out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]}
                    out.alwaysDiscardsLateVideoFrames = true
                    out.setSampleBufferDelegate(r,queue:frames)
                    guard session.canAddInput(input) else{throw CocoaError(.featureUnsupported)}
                    session.addInput(input)
                    guard session.canAddOutput(out) else{throw CocoaError(.featureUnsupported)}
                    session.addOutput(out)
                    try configure(camera)
                    if !software && out.availableVideoPixelFormatTypes.contains(nv12){
                        out.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:nv12]
                    }
                    session.startRunning()
                    guard session.isRunning else{throw CocoaError(.featureUnsupported)}
                    sessions.append(session)
                    DispatchQueue.main.async {if self.token==id {self.clock();self.count()}}
                } catch {
                    DispatchQueue.main.async {if self.token==id {self.state = "Vídeo · "+error.localizedDescription}}
                    return
                }
                guard let source else{return}
                do {
                    let s = AVCaptureSession()
                    let input = try AVCaptureDeviceInput(device:source)
                    let manual = latency>0 ? Monitor(ms:latency):nil
                    let standard = latency==0 ? AVCaptureAudioPreviewOutput():nil
                    standard?.volume=0
                    let preview:AVCaptureOutput = manual?.output ?? (standard! as AVCaptureOutput)
                    guard s.canAddInput(input) else{throw CocoaError(.featureUnsupported)}
                    s.addInput(input)
                    guard s.canAddOutput(preview) else{throw CocoaError(.featureUnsupported)}
                    s.addOutput(preview)
                    try manual?.run()
                    s.startRunning()
                    guard s.isRunning else{throw CocoaError(.featureUnsupported)}
                    sessions.append(s)
                    DispatchQueue.main.async {
                        guard self.token==id else{return}
                        self.monitor=standard;self.custom=manual;self.setGain()
                        self.sound = "Audio · "+source.localizedName
                    }
                } catch {
                    DispatchQueue.main.async {if self.token==id {self.sound = "Audio · "+error.localizedDescription}}
                }
            }
        }
    }
}

struct Home:View {
    @StateObject var p = Player()
    @StateObject var xbox = XboxClient()
    var clean:Bool { get {p.clean} nonmutating set {p.clean = newValue} }
    let accent = Color(red:0.36,green:0.94,blue:0.78)
    var toolbar:some View {
        VStack(spacing:14){
            HStack(spacing:14){
                Image(systemName:"play.rectangle.fill").foregroundStyle(accent).font(.title2)
                Text("CAPTURE GAMING").font(.headline).tracking(2)
                Spacer()
                Button {p.extra.toggle()} label:{Label("Ajustes",systemImage:"slider.horizontal.3")}
                Button("Prueba de imagen"){p.test()}.disabled(p.testing)
                Button("Probar sonido"){NSSound(named:"Pop")?.play()}.disabled(p.live && !p.demo)
                Button {NSApp.keyWindow?.toggleFullScreen(nil)} label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}
                if p.live {Button("Ocultar ⌘K"){clean=true}}
            }
            HStack {
                Picker("",selection:$p.route){
                    Text("USB").tag(0)
                    Text("Xbox nativa").tag(1)
                    Text("Ventana").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(width:266)
                if p.route==1 { Spacer();Text("Xbox Remote Play · Beta").foregroundStyle(.secondary) } else if p.remoteMode {
                    Button("Abrir Starfold"){p.launchClient()}
                    Spacer()
                    Button("Elegir ventana"){p.connectRemote()}.buttonStyle(.borderedProminent).disabled(p.testing)
                } else {
                Picker("Vídeo",selection:$p.video){
                    Text("Sin entrada").tag("")
                    ForEach(p.cameras,id:\.uniqueID){Text($0.localizedName).tag($0.uniqueID)}
                }
                Picker("Audio",selection:$p.audio){
                    Text("Sin sonido").tag("")
                    ForEach(p.inputs,id:\.uniqueID){Text($0.localizedName).tag($0.uniqueID)}
                }
                Button {p.refresh()} label:{Image(systemName:"arrow.clockwise")}.help("Actualizar dispositivos")
                Button("Conectar"){p.start()}.buttonStyle(.borderedProminent).disabled(p.video.isEmpty || p.testing)
                }
                Button("Parar"){p.stop()}
            }
            if p.route==1 { NativePanel(client:xbox,auth:xbox.auth,p:p) }
            if p.extra {
                HStack {
                    Picker("Interpolación",selection:$p.engine){
                        ForEach(["Auto","Apple","Metal"],id:\.self){Text($0)}
                    }.pickerStyle(.segmented).frame(width:335)
                    Button("Probar Apple"){p.testApple()}.disabled(p.testing || p.live || p.remote != nil).help("Con la imagen parada, prueba el motor de Apple sin usar Metal como alternativa")
                    Spacer()
                    Text("⌘I   Directo / 30 → 60").font(.caption).foregroundStyle(.secondary)
                }
                if !p.appleStatus.isEmpty && !p.live {
                    Text(p.appleStatus).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }
                HStack(spacing:16) {
                    Picker("Imagen",selection:$p.smooth){
                        Text("Directo").tag(false)
                        Text("30 → 60").tag(true)
                    }.pickerStyle(.segmented).frame(width:240)
 
                    Text("Nitidez").foregroundStyle(.secondary)
                    Slider(value:$p.sharp,in:0...1).frame(width:96)
                    Text("\(Int(p.sharp*100)) %").monospacedDigit().frame(width:48)
                    Spacer()
                    Button {p.report()} label:{Image(systemName:p.copied ? "checkmark":"doc.on.doc")}.help("Copiar diagnóstico · Últimos 30 segundos")
                    Picker("Audio USB",selection:$p.buffer){
                        Text("Sistema").tag(0)
                        Text("12 ms").tag(12)
                        Text("24 ms").tag(24)
                        Text("48 ms").tag(48)
                    }.frame(width:190).disabled(p.remoteMode || (p.live && !p.demo))
                }
                Text(p.smooth ? "Experimental para juegos a 30 fps. Añade retardo y puede deformar el movimiento.":(p.route==1 ? "Audio del sistema · El mando se elige antes de conectar.":p.remoteMode ? "El sonido y el mando siguen en el cliente de Remote Play.":"El búfer de audio se aplica al conectar. Para cambiarlo, pulsa Parar.")).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(16)
    }
    var body:some View {
        VStack(spacing:0){
            if !clean {toolbar}
            ZStack {
                Color.black
                Display(screen:p.screen).opacity(p.live ? 1:0).allowsHitTesting(false)
                Color.clear.contentShape(Rectangle()).onTapGesture(count:2){if p.live {clean.toggle()}}
                if !p.live {
                    VStack(spacing:16){
                        Image(systemName:p.remoteMode ? "gamecontroller":"cable.connector").font(.system(size:44)).foregroundStyle(accent)
                        Text(p.state).font(.title3.weight(.medium))
                        Text(p.route==1 ? "Xbox → WebRTC → Metal" : p.remoteMode ? "Inicia el juego en Starfold o en el navegador y comparte solo su ventana.":"Xbox  →  HDMI  →  MS2131  →  USB del Mac").foregroundStyle(.secondary)
                    }
                }
            }
            if !clean {
                if !p.details.isEmpty {
                    Text(p.details).font(.system(size:11,design:.monospaced)).foregroundStyle(accent).padding(.top,10)
                }
                HStack(spacing:12){
                    Circle().fill(p.live ? accent:Color.gray).frame(width:7,height:7)
                    VStack(alignment:.leading,spacing:4){
                        Text(p.demo ? "PRUEBA":(p.live ? p.state:"EN ESPERA")).lineLimit(1)
                        Text(p.stats.isEmpty ? "⌘K para ocultar o mostrar controles":p.stats).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(p.sound.isEmpty ? "Salida del Mac":p.sound).lineLimit(2)
                    if !p.remoteMode {Button {p.muted.toggle()} label:{Image(systemName:p.muted || p.volume==0 ? "speaker.slash":"speaker.wave.2")}.keyboardShortcut("m",modifiers:[.command,.shift])
                    Slider(value:$p.volume,in:0...1).frame(width:106)}
                }.font(.caption.monospacedDigit()).padding(14)
            }
        }.background(Color(red:0.055,green:0.075,blue:0.105))
        .frame(minWidth:900,minHeight:510).preferredColorScheme(.dark).tint(accent)
        .onAppear {p.refresh()}
        .onChange(of:p.route){old,_ in p.stop();if old==1 {xbox.logout()};if p.remoteMode {p.state="Xbox Remote Play"}}
        .onChange(of:p.engine){_,_ in p.resetMotion()}
        .onChange(of:p.smooth){_,_ in p.resetMotion()}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("ToggleMotion"))){_ in p.smooth.toggle()}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("CopyReport"))){_ in p.report()}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("ToggleControls"))){_ in if p.live {clean.toggle()}}
        .onDisappear {p.stop();xbox.logout()}
        .onKeyPress("h"){if p.live {clean.toggle()};return .handled}
        .onKeyPress(.escape){clean=false;return .handled}
        .onReceive(NotificationCenter.default.publisher(for:AVCaptureDevice.wasConnectedNotification)){_ in p.refresh()}
        .onReceive(NotificationCenter.default.publisher(for:AVCaptureDevice.wasDisconnectedNotification)){n in
            if let d = n.object as? AVCaptureDevice, !p.demo,!p.remoteMode, [p.audio,p.video].contains(d.uniqueID){p.stop();clean=false}
            p.refresh()
        }
    }
}

func check(){
    checkRTC()
    precondition(score(1920,1080,59.94,true)>score(1920,1080,30,true))
    precondition(score(1280,720,60,true)>score(1920,1080,30,true))
    precondition(score(3840,2160,60,false)<0)
    for t in [0.0,1.5,2.9] {
        let f = pattern(t)
        precondition(f.width==1920 && f.height==1080)
        let pixels = f.dataProvider!.data!
        let bytes = CFDataGetBytePtr(pixels)!
        let offset = 300*f.bytesPerRow + 4*(166+Int(1576*t/3))
        precondition(bytes[offset]>245 && bytes[offset+1]>245 && bytes[0]<30)
        withExtendedLifetime(pixels){}
    }
    let forced=Motion("Apple")
    forced.switchEngine("Fallo de prueba")
    precondition(!forced.fallback && forced.failure=="Fallo de prueba")
    let fifo=StereoFIFO(12)
    var samples=[Float](repeating:0,count:1200)
    samples[0]=0.5;samples[1] = -0.5
    fifo.write(samples,600)
    var left=[Float](repeating:0,count:600),right=left
    fifo.read(&left,&right,600)
    precondition(left[0]==0.5 && right[0] == -0.5)
    fifo.read(&left,&right,600)
    precondition(left[0]==0 && right[0]==0)
    let r = Receiver()
    var pixel:CVPixelBuffer?
    for w in [64,128,256] {
        CVPixelBufferCreate(nil,w,64,kCVPixelFormatType_32BGRA,nil,&pixel)
        r.push(pixel!)
    }
    precondition(r.skipped==2 && CVPixelBufferGetWidth(r.latest!)==256)
    print("OK · formatos, patrón 1080p, audio estéreo, descarte de fotogramas y selección estricta de Apple")
}
struct Play:App {
    var body:some Scene {
        Window("Capture Gaming",id:"main"){Home()}.defaultSize(width:1120,height:770)
        .commands { CommandMenu("Vídeo"){Button("Mostrar u ocultar controles"){NotificationCenter.default.post(name:Notification.Name("ToggleControls"),object:nil)}.keyboardShortcut("k",modifiers:.command)
            Button("Alternar Directo y 30 → 60"){NotificationCenter.default.post(name:Notification.Name("ToggleMotion"),object:nil)}.keyboardShortcut("i",modifiers:.command)
            Button("Copiar diagnóstico"){NotificationCenter.default.post(name:Notification.Name("CopyReport"),object:nil)}.keyboardShortcut("d",modifiers:[.command,.shift])
        } }
    }
}
@main enum Entry {
    static func main(){
        if CommandLine.arguments.contains("--rtc-test"){checkNegotiation();return}
        if CommandLine.arguments.contains("--apple-test"){print(AppleTest.run());return}
        if CommandLine.arguments.contains("--test"){check();return}
        Play.main()
    }
}
