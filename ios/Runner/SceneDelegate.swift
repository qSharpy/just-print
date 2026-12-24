import Flutter
import UIKit

/// Receives files opened with or shared to the app and hands Dart readable local copies.
class SceneDelegate: FlutterSceneDelegate {

  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    IncomingFiles.shared.receive(connectionOptions.urlContexts.map { $0.url })
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    IncomingFiles.shared.receive(URLContexts.map { $0.url })
  }
}

final class IncomingFiles {
  static let shared = IncomingFiles()
  private var channel: FlutterMethodChannel?
  private var ready = false
  private var pending: [URL] = []

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "just_print/incoming", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "ready" else { return result(FlutterMethodNotImplemented) }
      result(nil)
      self?.ready = true
      self?.flush()
    }
  }

  func receive(_ urls: [URL]) {
    pending += urls.filter { $0.isFileURL }
    if ready { flush() }
  }

  private func flush() {
    guard !pending.isEmpty else { return }
    let files = pending.compactMap(copy)
    pending = []
    channel?.invokeMethod(files.isEmpty ? "failed" : "files", arguments: files)
  }

  private func copy(_ url: URL) -> [String: String]? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("incoming")
    let target = dir.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: url, to: target)
    } catch { return nil }
    let mime = url.pathExtension.lowercased() == "pdf" ? "application/pdf" : ""
    return ["path": target.path, "name": url.lastPathComponent, "mime": mime]
  }
}
