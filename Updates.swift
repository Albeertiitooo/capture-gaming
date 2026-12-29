import Darwin
import SwiftUI

// Exchange two complete bundles on the same volume. The old bundle stays in
// the private staging directory until Launch Services accepts the new one.
func swapApplications(_ current: URL, _ staged: URL) throws {
  guard renamex_np(current.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
    throw UpdateIssue("Could not replace the app. Check write access to its folder.")
  }
}

@MainActor final class Updates: ObservableObject {
  nonisolated static let version =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
  @Published var available: Release?
  @Published var presented = false
  @Published var input = ""
  @Published var busy = false
  @Published var message = ""
  @Published var configured = UserDefaults.standard.bool(forKey: "releaseReader")
  private var started = false
  private var requiresToken = false
  @Published var restricted = false
  func start() {
    guard !started else { return }
    started = true
    if UserDefaults.standard.object(forKey: "checkAtLaunch") as? Bool != false {
      check()
    }
  }
  func save(_ input: String) {
    let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard key.hasPrefix("github_pat_"), key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
    else {
      message = "Enter a fine-grained GitHub token."
      return
    }
    do {
      try Vault.github.save(key)
      configured = true
      UserDefaults.standard.set(true, forKey: "releaseReader")
      check()
    } catch { message = error.localizedDescription }
  }
  func forget() {
    do {
      try Vault.github.remove()
      configured = false
      UserDefaults.standard.removeObject(forKey: "releaseReader")
      available = nil
      message = "GitHub access removed from this Mac."
    } catch { message = error.localizedDescription }
  }
  func check() {
    guard !busy else { return }
    busy = true
    available = nil
    message = "Checking GitHub…"
    Task {
      defer { busy = false }
      do {
        let data: Data
        do {
          data = try await ReleaseAPI.fetch(nil)
          requiresToken = false
          restricted = false
        } catch ReleaseAPI.Access.restricted {
          restricted = true
          guard configured, let token = try Vault.github.read() else {
            message = "No public release available. For private access, configure GitHub below."
            return
          }
          data = try await ReleaseAPI.fetch(token)
          requiresToken = true
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        if try release.newer(than: Self.version) {
          _ = try release.archive()
          available = release
          message = "Capture Gaming \(release.tag_name) is ready."
        } else {
          message = "No newer stable release."
        }
      } catch { message = error.localizedDescription }
    }
  }

  func install() {
    guard !busy, let release = available else { return }
    busy = true
    message = "Downloading and checking the release…"
    Task {
      let fm = FileManager.default
      var cleanup: URL?
      defer {
        if let cleanup { try? fm.removeItem(at: cleanup) }
        busy = false
      }
      do {
        let token = requiresToken ? try Vault.github.read() : nil
        guard !requiresToken || token != nil else {
          message = "GitHub access missing. Check again."
          return
        }
        let current = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let folder = try fm.url(
          for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true
        )
        cleanup = folder
        let staged = try await ReleaseAPI.stage(
          release, token: token, current: current, folder: folder)
        message = "Restarting Capture Gaming…"
        try swapApplications(current, staged)
        do {
          let config = NSWorkspace.OpenConfiguration()
          config.createsNewApplicationInstance = true
          let launched = try await NSWorkspace.shared.openApplication(
            at: current, configuration: config)
          if launched.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            throw UpdateIssue("The new instance did not start.")
          }
        } catch {
          do { try swapApplications(current, staged) } catch {
            cleanup = nil
            throw UpdateIssue("Recovery required. Previous version at " + staged.path)
          }
          throw UpdateIssue("Launch failed. Previous version restored.")
        }
        try? fm.removeItem(at: folder)
        cleanup = nil
        NSApp.terminate(nil)
      } catch { message = error.localizedDescription }
    }
  }
}

struct UpdatePanel: View {
  @ObservedObject var updates: Updates
  @ObservedObject var player: Player
  @Environment(\.dismiss) var dismiss
  @AppStorage("checkAtLaunch") var automatic = true
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("Capture Gaming " + Updates.version, systemImage: "arrow.down.circle").font(
        .title2.bold())
      Toggle("Check for updates at launch", isOn: $automatic)
      HStack {
        Button("Check now") { updates.check() }
        if updates.configured {
          Button("Remove GitHub access") { updates.forget() }
        }
      }
      if !updates.configured && updates.restricted {
        Text(
          "Private releases require a fine-grained GitHub token. Select only Albeertiitooo/capture-gaming and grant Contents read-only. The token stays in macOS Keychain."
        )
        Link(
          "Create read-only token on GitHub",
          destination: URL(
            string:
              "https://github.com/settings/personal-access-tokens/new?name=Capture%20Gaming&contents=read"
          )!)
        HStack {
          SecureField("Fine-grained GitHub token", text: $updates.input)
          Button("Save & Check") {
            updates.save(updates.input)
            updates.input = ""
          }.disabled(updates.input.isEmpty)
        }
      }
      Text(updates.message).foregroundStyle(.secondary).textSelection(.enabled)
      if player.live || player.endXbox != nil { Text("Stop playback before installing an update.") }
      HStack {
        if updates.busy { ProgressView().controlSize(.small) }
        Spacer()
        Button("Close") { dismiss() }
        if updates.available != nil {
          Button("Install & Restart") { updates.install() }
            .disabled(player.live || player.endXbox != nil).buttonStyle(.borderedProminent)
        }
      }
    }.onDisappear { updates.input = "" }.disabled(updates.busy).interactiveDismissDisabled(
      updates.busy
    ).padding(24).frame(width: 500)
  }
}
