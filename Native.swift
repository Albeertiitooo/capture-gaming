import SwiftUI
import Combine
import WebRTC

@MainActor final class XboxClient:ObservableObject {
    let auth=AuthManager()
    @Published var consoles=[XboxConsole]()
    @Published var selection=""
    @Published var note=""
    @Published var session:StreamSession?
    @Published var padOnMac=UserDefaults.standard.bool(forKey:"padOnMac")
    @Published var preferHEVC=UserDefaults.standard.bool(forKey:"preferHEVC")
    @Published var quality=StreamQuality(rawValue:UserDefaults.standard.string(forKey:"remoteQuality") ?? "") ?? .p1080HQ
    @Published var network=""
    private var probe:Task<Void,Never>?
    private var watchers=Set<AnyCancellable>()
    var selected:XboxConsole? {consoles.first{$0.id==selection}}
    func enter(){
        auth.bootstrap()
        if auth.state == .signedIn {refresh()}
    }
    func refresh(){
        probe?.cancel()
        note="Looking for consoles…"
        probe=Task {
            do {
                let t=try await auth.streamToken(cloud:false)
                let list=try await ConsoleAPI.homeServers(baseURL:auth.baseURL(cloud:false,token:t),gsToken:t.gsToken)
                try Task.checkCancellation()
                let previous=selection.isEmpty ? UserDefaults.standard.string(forKey:"lastXbox") : selection
                consoles=list
                selection=list.first{$0.id==previous}?.id ?? list.first?.id ?? ""
                note=list.isEmpty ? "No consoles found. Check Remote Features on your Xbox.":""
            }catch{if !Task.isCancelled {note=error.localizedDescription}}
        }
    }
    func disconnect(){
        watchers.removeAll()
        session?.stop()
        session=nil;network=""
    }
    func logout(){
        disconnect();probe?.cancel();auth.signOut();consoles=[];selection="";note=""
    }
    func play(_ p:Player){
        guard let console=consoles.first(where:{$0.id==selection}),auth.state == .signedIn else{return}
        p.stop()
        guard p.screen.queue != nil else{p.state="Metal required";return}
        UserDefaults.standard.set(padOnMac,forKey:"padOnMac")
        UserDefaults.standard.set(preferHEVC,forKey:"preferHEVC")
        UserDefaults.standard.set(quality.rawValue,forKey:"remoteQuality")
        if auth.remember {UserDefaults.standard.set(console.id,forKey:"lastXbox")}
        let settings=AppSettings.shared
        settings.controllerOnConsole = !padOnMac
        settings.quality=quality
        settings.codecPreference=preferHEVC ? .hevcMain : .h264Main
        settings.codecOnlyPreferred=false
        settings.keyboardAsGamepad=false
        settings.mouseAim=false
        settings.mouseKeyboard=false
        let live=StreamSession(target:StreamTarget(kind:.home,id:console.id,name:console.name),auth:auth)
        let id=p.token
        let sink=Receiver()
        p.receiver=sink
        var lastSize=CGSize.zero
        sink.deliver={ [weak p] pixel,time in
            guard let p,p.token==id else{return}
            if !p.live {
                p.live=true;p.count()
                p.sound="Audio · macOS"
            }
            if p.state != "XBOX · WEBRTC" {p.state="XBOX · WEBRTC"}
            let size=CGSize(width:CVPixelBufferGetWidth(pixel),height:CVPixelBufferGetHeight(pixel))
            if size != lastSize {
                lastSize=size
                p.resolution="\(Int(size.width)) × \(Int(size.height))"
            }
            p.ingest(pixel,time)
        }
        live.renderer?.sink=sink
        session=live
        p.endXbox={ [weak self] in MainActor.assumeIsolated {self?.disconnect()} }
        live.$phase.receive(on:DispatchQueue.main).sink { [weak p] phase in
            guard let p,p.token==id else{return}
            switch phase {
            case .starting: p.state="Starting Remote Play…"
            case .connecting: p.state="Negotiating WebRTC…"
            case .provisioning: p.state="Preparing Xbox…"
            case .queued: p.state="Waiting for console…"
            case .streaming: p.state="XBOX · WEBRTC"
            case .failed(let msg),.ended(let msg,_): p.stop();p.state=msg
            }
        }.store(in:&watchers)
        live.$stats.receive(on:DispatchQueue.main).sink{ [weak self,weak p] s in
            guard let p,p.token==id else{return}
            self?.network=String(format:"%@   %.1f Mb/s   RTT %@ ms   Jitter %.1f ms",s.codec,s.bitrateMbps,s.rttMs.map{String(format:"%.0f",$0)} ?? "—",s.jitterMs)
            p.networkSample=self?.network ?? ""
        }.store(in:&watchers)
        live.$dialog.receive(on:DispatchQueue.main).sink{ [weak p] dialog in
            if dialog != nil {p?.clean=false}
        }.store(in:&watchers)
        live.start()
    }
}

struct NativePanel:View {
    @ObservedObject var client:XboxClient
    @ObservedObject var auth:AuthManager
    @ObservedObject var p:Player
    var body:some View {
        VStack {
            if let session=client.session {
                HStack {
                    Text(client.network).monospacedDigit()
                    Spacer()
                    Button("Request keyframe"){session.requestKeyframe()}
                    Button("Disconnect"){p.stop()}
                }
                XboxDialog(session:session)
            } else {
                switch auth.state {
                case .checking: ProgressView("Checking Keychain…")
                case .signedOut:
                    HStack {
                        Toggle("Remember me on this Mac",isOn:$auth.remember).help("Save only the Microsoft refresh token in Keychain.")
                        Spacer()
                        Button("Sign in with Microsoft"){auth.startSignIn()}.buttonStyle(.borderedProminent)
                    }
                case .awaitingCode(let code,let url):
                    HStack {
                        Text("Microsoft code").foregroundStyle(.secondary)
                        Text(code).font(.title2.monospaced()).textSelection(.enabled)
                        Button("Open Microsoft"){auth.openVerificationPage(url)}
                        Button("Cancel"){client.logout()}
                    }
                case .signingIn: HStack {Text("Connecting to Xbox…");Button("Cancel"){client.logout()}}
                case .failed(let error):
                    HStack {
                        Text(error).lineLimit(2)
                        if auth.canRetry {Button("Try again"){auth.retry()}}
                        Button("Sign out"){client.logout()}
                    }
                case .signedIn:
                    HStack {
                        Label(auth.gamertag ?? "Microsoft account",systemImage:"person.crop.circle")
                        Spacer()
                        Picker("Xbox",selection:$client.selection){
                            if client.consoles.isEmpty {Text("No console").tag("")}
                            ForEach(client.consoles){x in Text(x.name+" · "+x.powerLabel).tag(x.id)}
                        }.frame(maxWidth:310)
                        Button {client.refresh()} label:{Image(systemName:"arrow.clockwise")}.help("Refresh consoles")
                        Button("Sign out"){client.logout()}
                    }
                    HStack {
                        if let console=client.selected {Text(console.typeLabel).foregroundStyle(.secondary)}
                        Spacer()
                        Picker("Controller",selection:$client.padOnMac){Text("Xbox").tag(false);Text("Mac").tag(true)}.frame(width:145)
                        Picker("Video",selection:$client.quality){
                            ForEach([StreamQuality.p720HQ,.p1080,.p1080HQ,.p1440]){q in Text(q == .p1440 ? "1440p" : q.label).tag(q)}
                        }.frame(width:155)
                        Toggle("Prefer H.265",isOn:$client.preferHEVC)
                            .help("Offer HEVC Main first, keeping H.264 available. Applies on connection.")
                        Button(client.selected?.powerState=="ConnectedStandby" ? "Wake & Connect":"Connect"){client.play(p)}
                            .disabled(client.selected==nil).buttonStyle(.borderedProminent)
                            .help("Start Remote Play. This can wake a console in standby with Remote Features enabled.")
                    }
                    if !client.note.isEmpty {Text(client.note).lineLimit(2)}
                }
            }
            if !auth.storageNotice.isEmpty {Text(auth.storageNotice).foregroundStyle(.orange)}
        }.onAppear {client.enter()}
        .onChange(of:auth.state){_,s in
            if s == .signedIn {client.refresh()}
            if case .failed = s {client.consoles=[];client.selection=""}
        }
    }
}
struct XboxDialog:View {
    @ObservedObject var session:StreamSession
    var body:some View {
        if let d=session.dialog {
            Text(d.title).bold();Text(d.text)
            HStack {ForEach(d.buttons.indices,id:\.self){i in Button(d.buttons[i]){session.answerDialog(d,result:i)}}}
        }
    }
}
