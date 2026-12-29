import CryptoKit
import Foundation

struct UpdateIssue: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

struct Release: Decodable {
  struct Asset: Decodable {
    let id: Int
    let name: String
    let digest: String?
    let size: Int
  }
  let tag_name: String
  let assets: [Asset]
  let draft, prerelease: Bool

  static func version(_ value: String) throws -> [Int] {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    let numbers = parts.compactMap { Int($0) }
    guard (2...3).contains(parts.count), numbers.count == parts.count,
      numbers.allSatisfy({ $0 >= 0 }), numbers.map(String.init).joined(separator: ".") == value
    else { throw UpdateIssue("Invalid release version.") }
    return numbers.count == 2 ? numbers + [0] : numbers
  }
  func newer(than current: String) throws -> Bool {
    guard !draft, !prerelease, tag_name.hasPrefix("v") else { return false }
    return try Self.version(current).lexicographicallyPrecedes(
      Self.version(String(tag_name.dropFirst())))
  }
  func archive() throws -> Asset {
    guard let asset = assets.first(where: { $0.name == "CaptureGaming.zip" }),
      asset.id > 0, asset.size > 0, asset.size <= 150_000_000,
      let hash = asset.digest, hash.hasPrefix("sha256:"), hash.count == 71,
      hash.dropFirst(7).allSatisfy({ $0.isHexDigit })
    else {
      throw UpdateIssue("Missing ZIP or SHA-256 digest in the release.")
    }
    return asset
  }
  static func verify(_ data: Data, _ asset: Asset) throws {
    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard data.count == asset.size, asset.digest == "sha256:" + hash else {
      throw UpdateIssue("Release checksum mismatch.")
    }
  }
}

// GitHub may redirect asset downloads. Credentials never accompany a redirect.
private final class AssetRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard let url = request.url, url.scheme == "https", let host = url.host,
      host.hasSuffix(".githubusercontent.com"), url.user == nil, url.password == nil
    else {
      completionHandler(nil)
      return
    }
    completionHandler(URLRequest(url: url))
  }
}

enum ReleaseAPI {
  enum Access: Error { case restricted }
  static func request(_ token: String?, asset: Int?) -> URLRequest {
    let path = asset.map { "assets/\($0)" } ?? "latest"
    var req = URLRequest(
      url: URL(
        string: "https://api.github.com/repos/Albeertiitooo/capture-gaming/releases/" + path)!)
    if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    req.setValue(
      asset == nil ? "application/vnd.github+json" : "application/octet-stream",
      forHTTPHeaderField: "Accept")
    return req
  }
  static func fetch(_ token: String?, asset: Int? = nil) async throws -> Data {
    let req = request(token, asset: asset)
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpShouldSetCookies = false
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let (data, response) = try await session.data(for: req, delegate: AssetRedirect())
    switch (response as? HTTPURLResponse)?.statusCode {
    case 200: return data
    case 401, 403, 404:
      if token == nil { throw Access.restricted }
      throw UpdateIssue("Check token access to capture-gaming and the latest private release.")
    default: throw UpdateIssue("Cannot get the release from GitHub.")
    }
  }

  static func run(_ tool: String, _ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else {
      throw UpdateIssue("Could not unpack or verify Capture Gaming.")
    }
  }

  static func validate(_ app: URL, version: String) throws {
    let plist = app.appendingPathComponent("Contents/Info.plist")
    let info =
      try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
      as? [String: Any]
    guard app.resolvingSymlinksInPath().standardizedFileURL.path == app.standardizedFileURL.path,
      info?["CFBundleIdentifier"] as? String == "com.lomoalb.capturegaming",
      info?["CFBundleExecutable"] as? String == "CaptureGaming",
      info?["CFBundleShortVersionString"] as? String == version
    else { throw UpdateIssue("Unexpected application identity or version.") }
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
  }

  static func stage(_ release: Release, token: String?, current: URL, folder: URL) async throws
    -> URL
  {
    let fm = FileManager.default
    guard current.pathExtension == "app",
      fm.isWritableFile(atPath: current.deletingLastPathComponent().path),
      fm.isWritableFile(atPath: current.path), !current.path.contains("/AppTranslocation/")
    else {
      throw UpdateIssue("Move Capture Gaming to a writable Applications folder and reopen it.")
    }
    let asset = try release.archive()
    let data = try await fetch(token, asset: asset.id)
    try Release.verify(data, asset)
    let zip = folder.appendingPathComponent("release.zip")
    try data.write(to: zip, options: .withoutOverwriting)
    let unpack = folder.appendingPathComponent("unpacked")
    try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpack.path])
    let app = unpack.appendingPathComponent("Capture Gaming.app")
    try validate(app, version: String(release.tag_name.dropFirst()))
    return app
  }
}

func checkUpdates() {
  for asset: Int? in [nil, 42] {
    precondition(
      ReleaseAPI.request(nil, asset: asset).value(forHTTPHeaderField: "Authorization") == nil)
    precondition(
      ReleaseAPI.request("test", asset: asset).value(forHTTPHeaderField: "Authorization")
        == "Bearer test")
  }
  print("OK · anonymous and private release requests")
  let digest = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
  let asset = Release.Asset(id: 1, name: "CaptureGaming.zip", digest: digest, size: 3)
  let release = Release(tag_name: "v0.10.0", assets: [asset], draft: false, prerelease: false)
  precondition((try? release.newer(than: "0.6.0")) == true)
  precondition((try? release.newer(than: "0.10")) == false)
  precondition((try? release.newer(than: "1.0")) == false)
  precondition((try? Release.version("1.2-rc")) == nil)
  precondition((try? release.archive())?.id == 1)
  precondition((try? Release.verify(Data("abc".utf8), asset)) != nil)
  precondition((try? Release.verify(Data("abc!".utf8), asset)) == nil)
  print("OK · release order and archive checksum")
}
