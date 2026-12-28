import SwiftUI
import Combine
import WebRTC

@MainActor final class XboxClient:ObservableObject {
    let auth=AuthManager()
    @Published var consoles=[XboxConsole]()
    @Published var selection=""
    @Published var note=""
    @Published var session:StreamSession?
    @Published var padOnMac=false
    @Published var quality=StreamQuality.p1080HQ
    @Published var network=""
    private var probe:Task<Void,Never>?
    private var watchers=Set<AnyCancellable>()
    init(){auth.bootstrap()}
    func refresh(){
        probe?.cancel()
        note="Buscando consolas…"
        probe=Task {
            do {
                let t=try await auth.streamToken(cloud:false)
                let list=try await ConsoleAPI.homeServers(baseURL:auth.baseURL(cloud:false,token:t),gsToken:t.gsToken)
                try Task.checkCancellation()
                consoles=list;selection=list.first?.id ?? ""
                note=list.isEmpty ? "Sin consolas. Comprueba las funciones remotas de la Xbox.":""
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
        guard p.screen.queue != nil else{p.state="Se necesita Metal";return}
        let settings=AppSettings.shared
        settings.controllerOnConsole = !padOnMac
        settings.quality=quality
        settings.keyboardAsGamepad=false
        settings.mouseAim=false
        settings.mouseKeyboard=false
        let live=StreamSession(target:StreamTarget(kind:.home,id:console.id,name:console.name),auth:auth)
        let id=p.token
        let sink=Receiver()
        p.receiver=sink
        p.resetMotion()
        sink.deliver={ [weak p] pixel,time in
            guard let p,p.token==id else{return}
            if !p.live {
                p.live=true;p.clock();p.count()
                p.sound="Audio · macOS"
            }
            if p.state != "XBOX · WEBRTC" {p.state="XBOX · WEBRTC"}
            p.resolution="\(CVPixelBufferGetWidth(pixel)) × \(CVPixelBufferGetHeight(pixel))"
            p.ingest(pixel,time)
        }
        live.renderer?.sink=sink
        session=live
        p.endXbox={ [weak self] in MainActor.assumeIsolated {self?.disconnect()} }
        live.$phase.receive(on:DispatchQueue.main).sink { [weak p] phase in
            guard let p,p.token==id else{return}
            switch phase {
            case .starting: p.state="Iniciando sesión de juego…"
            case .connecting: p.state="Negociando WebRTC…"
            case .provisioning: p.state="Preparando la Xbox…"
            case .queued: p.state="Esperando a la consola…"
            case .streaming: p.state="XBOX · WEBRTC"
            case .failed(let msg),.ended(let msg,_): p.stop();p.state=msg
            }
        }.store(in:&watchers)
        live.$stats.receive(on:DispatchQueue.main).sink{ [weak self] s in
            self?.network=String(format:"%@   %.1f Mb/s   RTT %@ ms   Jitter %.1f ms",s.codec,s.bitrateMbps,s.rttMs.map{String(format:"%.0f",$0)} ?? "—",s.jitterMs)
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
                    Button("Solicitar imagen clave"){session.requestKeyframe()}
                    Button("Desconectar"){p.stop()}
                }
                XboxDialog(session:session)
            } else {
                switch auth.state {
                case .signedOut,.checking:
                    HStack {
                        Text("Cliente no oficial · Sesión temporal en este Mac").foregroundStyle(.secondary)
                        Spacer()
                        Button("Iniciar sesión con Microsoft"){auth.startSignIn()}.buttonStyle(.borderedProminent)
                    }
                case .awaitingCode(let code,let url):
                    HStack {
                        Text("Código de Microsoft").foregroundStyle(.secondary)
                        Text(code).font(.title2.monospaced()).textSelection(.enabled)
                        Button("Abrir Microsoft"){auth.openVerificationPage(url)}
                        Button("Cancelar"){client.logout()}
                    }
                case .signingIn: HStack {Text("Conectando con Xbox…");Button("Cancelar"){client.logout()}}
                case .failed(let error): HStack{Text(error).lineLimit(3);Button("Volver"){client.logout()}}
                case .signedIn:
                    HStack {
                        Picker("Xbox",selection:$client.selection){
                            if client.consoles.isEmpty {Text("Sin consola").tag("")}
                            ForEach(client.consoles){x in Text(x.name+" · "+x.powerLabel).tag(x.id)}
                        }.frame(maxWidth:240)
                        Button {client.refresh()} label:{Image(systemName:"arrow.clockwise")}
                        Picker("Mando",selection:$client.padOnMac){Text("Xbox").tag(false);Text("Mac").tag(true)}.frame(width:145)
                        Picker("Vídeo",selection:$client.quality){
                            ForEach([StreamQuality.p720HQ,.p1080,.p1080HQ]){q in Text(q.label).tag(q)}
                        }.frame(width:155)
                        Button("Jugar"){client.play(p)}.disabled(client.selection.isEmpty || p.testing).buttonStyle(.borderedProminent)
                        Button("Cerrar sesión"){client.logout()}
                    }
                    if !client.note.isEmpty {Text(client.note).lineLimit(2)}
                }
            }
        }.onChange(of:auth.state){_,s in if s == .signedIn {client.refresh()}}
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
