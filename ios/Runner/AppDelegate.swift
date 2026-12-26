import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let documents = LabNoteDocuments()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "org.labnote/backup",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [documents] call, result in
      documents.handle(call, result: result)
    }
  }
}

final class LabNoteDocuments: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  private var pending: FlutterResult?
  private var picker: UIDocumentPickerViewController?
  private var exportName: String?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "请先完成当前文件选择。", details: nil))
      return
    }
    let dialog: UIDocumentPickerViewController
    let name: String?
    switch call.method {
    case "open":
      // Read a coordinated copy from the selected provider. Only the private
      // copy can reach Dart, whose cleanup deletes the path returned by open.
      let backup = UTType(exportedAs: "org.labnote.labnote.backup", conformingTo: .data)
      dialog = UIDocumentPickerViewController(forOpeningContentTypes: [backup], asCopy: false)
      name = nil
    case "save", "saveReport":
      guard let path = call.arguments as? String,
        let file = Self.exportFile(path, report: call.method == "saveReport")
      else {
        result(FlutterError(code: "document", message: "无法读取待导出的临时文件。", details: nil))
        return
      }
      dialog = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
      name = file.lastPathComponent
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .compactMap { $0.keyWindow }
      .first
    guard let presenter = window?.rootViewController, presenter.presentedViewController == nil,
      presenter.viewIfLoaded?.window != nil
    else {
      result(FlutterError(code: "picker", message: "请返回 LabNote 后重新选择文件。", details: nil))
      return
    }
    pending = result
    picker = dialog
    exportName = name
    dialog.delegate = self
    dialog.allowsMultipleSelection = false
    presenter.present(dialog, animated: true)
    // UIKit may create the presentation controller only when the sheet opens.
    dialog.presentationController?.delegate = self
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    if controller === picker { finish(nil) }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if presentationController.presentedViewController === picker { finish(nil) }
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    guard controller === picker else { return }
    picker = nil
    guard let selected = urls.first else {
      finish(nil)
      return
    }
    if let name = exportName {
      finish(name)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let copy = try? Self.importBackup(selected)
      DispatchQueue.main.async {
        if let copy = copy {
          self.finish(copy.path)
        } else {
          self.finish(FlutterError(
            code: "document", message: "请检查备份文件、读取权限及剩余空间。", details: nil
          ))
        }
      }
    }
  }

  private func finish(_ value: Any?) {
    let reply = pending
    pending = nil
    picker = nil
    exportName = nil
    reply?(value)
  }

  nonisolated private static func documentSize(_ url: URL) throws -> Int {
    let values = try url.resourceValues(forKeys: [
      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
    ])
    guard values.isRegularFile == true, values.isSymbolicLink == false,
      let size = values.fileSize, size > 0
    else { throw CocoaError(.fileReadCorruptFile) }
    return size
  }

  // path_provider_foundation uses Library/Caches for getTemporaryDirectory().
  nonisolated static func exportFile(_ path: String, report: Bool) -> URL? {
    guard path.hasPrefix("/"),
      let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else { return nil }
    let file = URL(fileURLWithPath: path)
    let folder = file.deletingLastPathComponent()
    let prefix = report ? "labnote-report-" : "labnote-export-"
    let allowed = report ? ["csv", "html"] : ["labnote"]
    // Only resolve aliases above the cache (e.g. /var and /private/var).
    // Resolving the entire path first would hide a link in the export folder.
    guard folder.deletingLastPathComponent().resolvingSymlinksInPath().path ==
        cache.resolvingSymlinksInPath().path,
      folder.lastPathComponent.hasPrefix(prefix), folder.lastPathComponent != prefix,
      allowed.contains(file.pathExtension),
      let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
      values.isDirectory == true, values.isSymbolicLink == false,
      (try? documentSize(file)) != nil
    else { return nil }
    return file
  }

  nonisolated static func importBackup(_ source: URL) throws -> URL {
    guard source.isFileURL, source.pathExtension.lowercased() == "labnote" else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    // A coordinator can hand the accessor the target URL of a symbolic link.
    if try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
      throw CocoaError(.fileReadCorruptFile)
    }
    let manager = FileManager.default
    let cache = try manager.url(
      for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    )
    let copy = cache.appendingPathComponent("labnote-import-\(UUID().uuidString).labnote")
    var error: NSError?
    var copied = false
    NSFileCoordinator(filePresenter: nil).coordinate(
      readingItemAt: source, options: .withoutChanges, error: &error
    ) { url in
      do {
        let size = try documentSize(url)
        try manager.copyItem(at: url, to: copy)
        copied = try documentSize(copy) == size
      } catch {
        copied = false
      }
    }
    guard copied, error == nil else {
      try? manager.removeItem(at: copy)
      if let error = error { throw error }
      throw CocoaError(.fileReadUnknown)
    }
    return copy
  }
}
