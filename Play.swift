@preconcurrency import AVFoundation
import CoreImage
import Metal
import QuartzCore
import SwiftUI

let boundsHD = CGRect(x: 0, y: 0, width: 1920, height: 1080)
func pattern(_ t: Double) -> CGImage {
  let c = CGContext(
    data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 7680,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  c.setFillColor(red: 0.026, green: 0.055, blue: 0.102, alpha: 1)
  c.fill(boundsHD)
  let colors: [[CGFloat]] = [
    [0.28, 1, 0.8], [0, 0.8, 1], [0.2, 0.3, 1], [0.8, 0.1, 1], [1, 0.2, 0.2], [1, 0.8, 0.2],
    [1, 1, 1], [0.5, 0.5, 0.5],
  ]
  for (i, v) in colors.enumerated() {
    c.setFillColor(red: v[0], green: v[1], blue: v[2], alpha: 1)
    c.fill(CGRect(x: 164 + 200 * i, y: 370, width: 192, height: 340))
  }
  let x = 164 + 1576 * (t / 3).truncatingRemainder(dividingBy: 1)
  c.setFillColor(gray: 1, alpha: 1)
  c.fill(CGRect(x: x, y: 284, width: 16, height: 512))
  return c.makeImage()!
}

func score(_ w: Int, _ h: Int, _ hz: Double, _ raw: Bool) -> Int {
  guard w <= 1920, h <= 1080, hz >= 23 else { return -1 }
  return (hz >= 59 ? 4_000_000 : 0) + w * h + (raw ? 10000 : 0) + Int(min(60, hz))
}
func configure(_ device: AVCaptureDevice) throws {
  var best = -1
  var chosen: (AVCaptureDevice.Format, CMTime)?
  for format in device.formats {
    let desc = format.formatDescription
    let d = CMVideoFormatDescriptionGetDimensions(desc)
    let raw = [
      kCVPixelFormatType_422YpCbCr8, kCVPixelFormatType_422YpCbCr8_yuvs,
      kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
    ].contains(CMFormatDescriptionGetMediaSubType(desc))
    for range in format.videoSupportedFrameRateRanges where range.minFrameRate <= 60.01 {
      let rank = score(Int(d.width), Int(d.height), range.maxFrameRate, raw)
      if rank > best {
        best = rank
        chosen = (
          format,
          range.maxFrameRate > 60.01 ? CMTime(value: 1, timescale: 60) : range.minFrameDuration
        )
      }
    }
  }
  guard let (format, duration) = chosen else { return }
  try device.lockForConfiguration()
  defer { device.unlockForConfiguration() }
  device.activeFormat = format
  device.activeVideoMinFrameDuration = duration
  device.activeVideoMaxFrameDuration = duration
}
final class Player: NSObject, ObservableObject {
  @Published var route = UserDefaults.standard.integer(forKey: "source") == 1 ? 1 : 0
  var remoteMode: Bool { route != 0 }
  var endXbox: (() -> Void)?
  @Published var pictureMode = PictureMode.direct {
    didSet {
      screen.picture.mode = pictureMode
      if pictureMode == .direct { compare = false }
      screen.resetScale()
      UserDefaults.standard.set(pictureMode.rawValue, forKey: "pictureMode")
    }
  }
  @Published var compare = false {
    didSet {
      screen.picture.compare = compare
      screen.resetScale()
    }
  }
  var networkSample = ""
  @Published var extra = false
  @Published var buffer = 0
  @Published var details = ""
  @Published var sharp = 0.45 {
    didSet {
      screen.picture.strength = Float(sharp)
      UserDefaults.standard.set(sharp, forKey: "casStrength")
    }
  }
  override init() {
    super.init()
    restorePicture()
  }
  private func restorePicture() {
    let prefs = UserDefaults.standard
    pictureMode = PictureMode(rawValue: prefs.string(forKey: "pictureMode") ?? "") ?? .direct
    sharp = min(1, max(0, prefs.object(forKey: "casStrength") as? Double ?? 0.45))
  }
  @Published var muted = false { didSet { setGain() } }
  func setGain() {
    let gain: Float = muted ? 0 : Float(volume)
    monitor?.volume = gain
    custom?.volume = gain
  }
  @Published var copied = false
  var history = [String]()
  func report() {
    let heading = [
      "Capture Gaming " + Updates.version, ProcessInfo.processInfo.operatingSystemVersionString,
      screen.gpu?.name ?? "CPU", demo ? "Test signal" : (route == 1 ? "WebRTC" : "USB"),
      pictureMode.rawValue, "Sharpness \(Int(sharp*100)) %",
      buffer == 0 ? "System audio" : "Audio buffer \(buffer) ms", sound,
      "Recent samples at one-second intervals",
    ]
    let clipboard = NSPasteboard.general
    clipboard.clearContents()
    clipboard.setString((heading + history).joined(separator: "\n"), forType: .string)
    copied = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.copied = false }
  }
  var custom: Monitor?
  var link: CADisplayLink?
  var signal: TestSignal?
  var startTime = 0.0
  var countIn = 0
  private var lastSize = CGSize.zero
  func ingest(_ pixel: CVPixelBuffer) {
    let size = CGSize(width: CVPixelBufferGetWidth(pixel), height: CVPixelBufferGetHeight(pixel))
    if lastSize != size {
      resolution = "\(Int(size.width)) × \(Int(size.height))"
      lastSize = size
    }
    countIn += 1
    screen.displayPixel(pixel)
  }
  @objc func tick(_ sender: CADisplayLink) {
    guard demo else { return }
    let time = sender.targetTimestamp - startTime
    if screen.queue == nil {
      screen.demoFrame(pattern(time))
      return
    }
    if let p = signal?.frame(time) { ingest(p) }
  }
  func clock() {
    startTime = CACurrentMediaTime()
    let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
    l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    l.add(to: .main, forMode: .common)
    link = l
  }
  @Published var cameras: [AVCaptureDevice] = []
  @Published var inputs: [AVCaptureDevice] = []
  @Published var video = ""
  @Published var audio = ""
  @Published var state = "Select a capture device or run the video test"
  @Published var sound = ""
  @Published var stats = ""
  @Published var live = false
  @Published var clean = false
  @Published var demo = false
  @Published var volume = 0.45 { didSet { setGain() } }
  let screen = Screen(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
  let worker = DispatchQueue(label: "play.session", qos: .userInitiated)
  let frames = DispatchQueue(label: "play.frames", qos: .userInteractive)
  var receiver: Receiver?
  var monitor: AVCaptureAudioPreviewOutput?
  var sessions: [AVCaptureSession] = []  // worker only
  var token = UUID()

  var meters: Timer?
  var resolution = ""
  func refresh() {
    cameras =
      AVCaptureDevice.DiscoverySession(
        deviceTypes: [.external], mediaType: .video, position: .unspecified
      ).devices
    inputs = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
    ).devices.filter {
      $0.transportType == 0x7573_6220 || $0.localizedName.lowercased().contains("usb")
        || $0.modelID.lowercased().contains("macrosilicon")
    }
    if !cameras.contains(where: { $0.uniqueID == video }) { video = "" }
    if !inputs.contains(where: { $0.uniqueID == audio }) { audio = "" }
  }
  func stop() {
    let finish = endXbox
    endXbox = nil
    finish?()
    token = UUID()
    link?.invalidate()
    link = nil
    signal = nil
    networkSample = ""
    screen.picture.qp = nil
    screen.resetScale()
    meters?.invalidate()
    screen.metrics = PresentationMetrics()
    lastSize = .zero
    countIn = 0
    details = ""
    clean = false
    history = []
    custom?.volume = 0
    custom?.engine.stop()
    custom = nil
    monitor?.volume = 0
    monitor = nil
    receiver = nil
    live = false
    demo = false
    sound = ""
    stats = ""
    resolution = ""
    state = "Select a capture device or run the video test"
    worker.async { [self] in
      sessions.forEach { $0.stopRunning() }
      sessions.removeAll()
    }
  }
  func count() {
    var last = CACurrentMediaTime()
    screen.shown = 0
    meters = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let self else { return }
      let now = CACurrentMediaTime()
      let elapsed = now - last
      let rate = Int((Double(self.screen.shown) / elapsed).rounded())
      let sample = self.screen.metrics.sample()
      let visible = Int((Double(sample.frames) / elapsed).rounded())
      let presentation =
        visible == 0 && rate > 0 ? "presentation data unavailable" : "\(visible) fps presented"
      let incoming = Int((Double(self.countIn) / elapsed).rounded())
      self.screen.shown = 0
      self.countIn = 0
      last = now
      let lost = self.receiver?.snapshot().skipped ?? 0
      let mode = self.screen.scaleStatus
      let path = self.screen.queue == nil ? "CPU" : self.screen.path
      self.stats = "\(self.resolution)   ·   \(presentation)   ·   \(path)"
      self.details =
        "\(incoming) fps in · \(rate) submitted · \(lost) dropped · GPU "
        + String(format: "%.2f", sample.gpuMS) + " ms · " + mode
      if let custom = self.custom { self.sound = custom.fifo.summary() }
      self.history.append(
        self.stats + " · " + self.details
          + (self.networkSample.isEmpty ? "" : " · " + self.networkSample))
      if self.history.count > 30 { self.history.removeFirst() }
      if !self.demo && incoming == 0 {
        self.state = self.route == 1 ? "Waiting for Xbox video" : "No frames · Check HDMI and USB"
      }
    }
    if let meters { RunLoop.main.add(meters, forMode: .common) }
  }
  func test() {
    stop()
    demo = true
    live = true
    state = "Video test"
    resolution = "1920 × 1080"
    signal = TestSignal()
    clock()
    count()
  }
  func start() {

    guard let camera = cameras.first(where: { $0.uniqueID == video }) else { return }
    let mic = inputs.first(where: { $0.uniqueID == audio })
    stop()
    let id = token
    let latency = buffer
    state = "Connecting…"
    Task { @MainActor [self] in
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      guard id == token else { return }
      guard granted else {
        state = "Allow Camera access in System Settings → Privacy & Security"
        return
      }
      var allowed = false
      if mic != nil { allowed = await AVCaptureDevice.requestAccess(for: .audio) }
      guard id == token else { return }
      if mic != nil && !allowed { sound = "Microphone access denied" }
      let r = Receiver()
      receiver = r
      let cameraName = camera.localizedName
      r.deliver = { [weak self] pixel in
        guard let self, self.token == id else { return }
        if !self.live { self.live = true }
        if self.state != cameraName { self.state = cameraName }
        self.ingest(pixel)
      }
      let source = allowed ? mic : nil
      let software = screen.queue == nil
      worker.async { [self] in
        do {
          let session = AVCaptureSession()
          let input = try AVCaptureDeviceInput(device: camera)
          let out = AVCaptureVideoDataOutput()
          if software {
            out.videoSettings = [
              kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
          }
          out.alwaysDiscardsLateVideoFrames = true
          out.setSampleBufferDelegate(r, queue: frames)
          guard session.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
          session.addInput(input)
          guard session.canAddOutput(out) else { throw CocoaError(.featureUnsupported) }
          session.addOutput(out)
          try configure(camera)
          if !software && out.availableVideoPixelFormatTypes.contains(nv12) {
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: nv12]
          }
          session.startRunning()
          guard session.isRunning else { throw CocoaError(.featureUnsupported) }
          sessions.append(session)
          DispatchQueue.main.async { if self.token == id { self.count() } }
        } catch {
          DispatchQueue.main.async {
            if self.token == id { self.state = "Video · " + error.localizedDescription }
          }
          return
        }
        guard let source else { return }
        do {
          let s = AVCaptureSession()
          let input = try AVCaptureDeviceInput(device: source)
          let manual = latency > 0 ? Monitor(ms: latency) : nil
          let standard = latency == 0 ? AVCaptureAudioPreviewOutput() : nil
          standard?.volume = 0
          let preview: AVCaptureOutput = manual?.output ?? (standard! as AVCaptureOutput)
          guard s.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
          s.addInput(input)
          guard s.canAddOutput(preview) else { throw CocoaError(.featureUnsupported) }
          s.addOutput(preview)
          try manual?.run()
          s.startRunning()
          guard s.isRunning else { throw CocoaError(.featureUnsupported) }
          sessions.append(s)
          DispatchQueue.main.async {
            guard self.token == id else { return }
            self.monitor = standard
            self.custom = manual
            self.setGain()
            self.sound = "Audio · " + source.localizedName
          }
        } catch {
          DispatchQueue.main.async {
            if self.token == id { self.sound = "Audio · " + error.localizedDescription }
          }
        }
      }
    }
  }
}

struct Home: View {
  @StateObject var p = Player()
  @StateObject var xbox = XboxClient()
  @StateObject var updates = Updates()
  var clean: Bool {
    get { p.clean }
    nonmutating set { p.clean = newValue }
  }
  let accent = Color(red: 0.36, green: 0.94, blue: 0.78)
  var toolbar: some View {
    VStack(spacing: 14) {
      HStack(spacing: 14) {
        Image(systemName: "play.rectangle.fill").foregroundStyle(accent).font(.title2)
        Text("CAPTURE GAMING").font(.headline).tracking(2)
        Spacer()
        Button {
          updates.presented = true
        } label: {
          Label(
            updates.available == nil ? "Updates" : "Update available",
            systemImage: "arrow.down.circle")
        }
        Button {
          p.extra.toggle()
        } label: {
          Label("Settings", systemImage: "slider.horizontal.3")
        }
        Button("Test video") { p.test() }
        Button("Test sound") { NSSound(named: "Pop")?.play() }.disabled(p.live && !p.demo)
        Button {
          NSApp.keyWindow?.toggleFullScreen(nil)
        } label: {
          Image(systemName: "arrow.up.left.and.arrow.down.right")
        }
        if p.live { Button("Hide ⌘K") { clean = true } }
      }
      HStack {
        Picker("", selection: $p.route) {
          Text("USB / Capture").tag(0)
          Text("Xbox Remote").tag(1)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 266)
        if p.route == 1 {
          Spacer()
          Text("Xbox Remote Play · Beta").foregroundStyle(.secondary)
        } else {
          Picker("Video", selection: $p.video) {
            Text("No input").tag("")
            ForEach(p.cameras, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
          }
          Picker("Audio", selection: $p.audio) {
            Text("No audio").tag("")
            ForEach(p.inputs, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
          }
          Button {
            p.refresh()
          } label: {
            Image(systemName: "arrow.clockwise")
          }.help("Refresh devices")
          Button("Connect") { p.start() }.buttonStyle(.borderedProminent).disabled(p.video.isEmpty)
        }
        Button("Stop") { p.stop() }
      }
      if p.route == 1 { NativePanel(client: xbox, auth: xbox.auth, p: p) }
      if p.extra {
        HStack(spacing: 16) {
          Picker("Picture", selection: $p.pictureMode) {
            ForEach(PictureMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
          }.frame(width: 182)
          Toggle("Before / After", isOn: $p.compare).disabled(p.pictureMode == .direct)
            .help("Original on the left. Filtered on the right. Scaling pauses for comparison.")
          if p.pictureMode.usesSharpness {
            Text("CAS").foregroundStyle(.secondary)
            Slider(value: $p.sharp, in: 0...1).frame(width: 92)
            Text("\(Int((p.sharp*100).rounded())) %").monospacedDigit().frame(width: 48)
          }
          Spacer()
          Button {
            p.report()
          } label: {
            Image(systemName: p.copied ? "checkmark" : "doc.on.doc")
          }.help("Copy diagnostics · Last 30 seconds")
          if !p.remoteMode {
            Picker("USB audio", selection: $p.buffer) {
              Text("System").tag(0)
              Text("12 ms").tag(12)
              Text("24 ms").tag(24)
              Text("48 ms").tag(48)
            }.frame(width: 190).disabled(p.live && !p.demo)
          }
        }
        Text(
          p.compare
            ? "Left · Original     |     Right · " + p.pictureMode.rawValue
              + "     ·     MetalFX paused"
            : (p.route == 1
              ? "System audio · Select your controller before connecting."
              : "Audio buffering takes effect on connection. Stop playback to change it.")
        ).font(.caption).foregroundStyle(.secondary)
      }
    }.padding(16)
  }
  var body: some View {
    VStack(spacing: 0) {
      if !clean { toolbar }
      ZStack {
        Color.black
        Display(screen: p.screen).opacity(p.live ? 1 : 0).allowsHitTesting(false)
        Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
          if p.live { clean.toggle() }
        }
        if !p.live {
          VStack(spacing: 16) {
            Image(systemName: p.remoteMode ? "gamecontroller" : "cable.connector").font(
              .system(size: 44)
            ).foregroundStyle(accent)
            Text(p.state).font(.title3.weight(.medium))
            Text(p.route == 1 ? "Xbox → WebRTC → Metal" : "Xbox  →  HDMI  →  MS2131  →  Mac USB")
              .foregroundStyle(.secondary)
          }
        }
      }
      if !clean {
        if !p.details.isEmpty {
          Text(p.details).font(.system(size: 11, design: .monospaced)).foregroundStyle(accent)
            .padding(.top, 10)
        }
        HStack(spacing: 12) {
          Circle().fill(p.live ? accent : Color.gray).frame(width: 7, height: 7)
          VStack(alignment: .leading, spacing: 4) {
            Text(p.demo ? "TEST" : (p.live ? p.state : "STANDBY")).lineLimit(1)
            Text(p.stats.isEmpty ? "⌘K to show or hide controls" : p.stats).foregroundStyle(
              .secondary)
          }
          Spacer()
          if !p.remoteMode {
            if !p.sound.isEmpty {
              Text(p.sound).lineLimit(2).foregroundStyle(.secondary)
            }
            Button {
              p.muted.toggle()
            } label: {
              Image(systemName: p.muted || p.volume == 0 ? "speaker.slash" : "speaker.wave.2")
            }.keyboardShortcut("m", modifiers: [.command, .shift])
            Slider(value: $p.volume, in: 0...1).frame(width: 106)
          }
          Text("v" + Updates.version)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityLabel("Capture Gaming version " + Updates.version)
        }.font(.caption.monospacedDigit()).padding(14)
      }
    }.background(Color(red: 0.055, green: 0.075, blue: 0.105))
      .frame(minWidth: 900, minHeight: 510).preferredColorScheme(.dark).tint(accent)
      .sheet(isPresented: $updates.presented) { UpdatePanel(updates: updates, player: p) }
      .onAppear {
        p.refresh()
        if p.remoteMode { p.state = "Xbox Remote" }
        updates.start()
      }
      .onChange(of: p.route) { _, route in
        p.stop()
        UserDefaults.standard.set(route, forKey: "source")
        if p.remoteMode { p.state = "Xbox Remote" }
      }

      .onReceive(NotificationCenter.default.publisher(for: Notification.Name("CopyReport"))) { _ in
        p.report()
      }
      .onReceive(NotificationCenter.default.publisher(for: Notification.Name("ToggleControls"))) {
        _ in if p.live { clean.toggle() }
      }
      .onDisappear { p.stop() }
      .onKeyPress("h") {
        if p.live { clean.toggle() }
        return .handled
      }
      .onKeyPress(.escape) {
        clean = false
        return .handled
      }
      .onReceive(
        NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
      ) { _ in p.refresh() }
      .onReceive(
        NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)
      ) { n in
        if let d = n.object as? AVCaptureDevice, !p.demo, !p.remoteMode,
          [p.audio, p.video].contains(d.uniqueID)
        {
          p.stop()
          clean = false
        }
        p.refresh()
      }
  }
}

func check() {
  checkRTC()
  checkUpdates()
  checkPicture()
  precondition(score(1920, 1080, 59.94, true) > score(1920, 1080, 30, true))
  precondition(score(1280, 720, 60, true) > score(1920, 1080, 30, true))
  precondition(score(3840, 2160, 60, false) < 0)
  for t in [0.0, 1.5, 2.9] {
    let f = pattern(t)
    precondition(f.width == 1920 && f.height == 1080)
    let pixels = f.dataProvider!.data!
    let bytes = CFDataGetBytePtr(pixels)!
    let offset = 300 * f.bytesPerRow + 4 * (166 + Int(1576 * t / 3))
    precondition(bytes[offset] > 245 && bytes[offset + 1] > 245 && bytes[0] < 30)
    withExtendedLifetime(pixels) {}
  }
  let hd = CGSize(width: 1920, height: 1080)
  precondition(Spatial.target(hd, hd) == nil)
  precondition(Spatial.target(hd, CGSize(width: 1280, height: 720)) == nil)
  precondition(
    Spatial.target(hd, CGSize(width: 2560, height: 1664)) == CGSize(width: 2560, height: 1440))
  precondition(
    Spatial.target(hd, CGSize(width: 5120, height: 2880)) == CGSize(width: 3840, height: 2160))
  let fifo = StereoFIFO(12)
  var samples = [Float](repeating: 0, count: 1200)
  samples[0] = 0.5
  samples[1] = -0.5
  fifo.write(samples, 600)
  var left = [Float](repeating: 0, count: 600)
  var right = left
  fifo.read(&left, &right, 600)
  precondition(left[0] == 0.5 && right[0] == -0.5)
  fifo.read(&left, &right, 600)
  precondition(left[0] == 0 && right[0] == 0)
  let r = Receiver()
  var pixel: CVPixelBuffer?
  for w in [64, 128, 256] {
    CVPixelBufferCreate(nil, w, 64, kCVPixelFormatType_32BGRA, nil, &pixel)
    r.push(pixel!)
  }
  let snapshot = r.snapshot()
  precondition(snapshot.skipped == 2 && snapshot.width == 256)
  checkFramePipeline()
  print("OK · formats, 1080p pattern, stereo audio, frame drops and spatial sizing")
}
struct Play: App {
  var body: some Scene {
    Window("Capture Gaming", id: "main") { Home() }.defaultSize(width: 1120, height: 770)
      .commands {
        CommandMenu("Video") {
          Button("Show or Hide Controls") {
            NotificationCenter.default.post(name: Notification.Name("ToggleControls"), object: nil)
          }.keyboardShortcut("k", modifiers: .command)
          Button("Copy Diagnostics") {
            NotificationCenter.default.post(name: Notification.Name("CopyReport"), object: nil)
          }.keyboardShortcut("d", modifiers: [.command, .shift])
        }
      }
  }
}
@main enum Entry {
  static func main() {
    if CommandLine.arguments.contains("--rtc-test") {
      checkNegotiation()
      return
    }
    if CommandLine.arguments.contains("--hevc-test") {
      checkNegotiation(hevc: true)
      return
    }
    if CommandLine.arguments.contains("--test") {
      check()
      return
    }
    Play.main()
  }
}
