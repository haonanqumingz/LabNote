import Foundation
import Testing

@testable import Runner

struct RunnerTests {
  @Test func importedBackupIsAnIndependentPrivateCopy() throws {
    let manager = FileManager.default
    let source = manager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).labnote")
    let original = Data("sample backup".utf8)
    try original.write(to: source, options: .withoutOverwriting)
    defer { try? manager.removeItem(at: source) }

    let copy = try LabNoteDocuments.importBackup(source)
    let cache = try #require(manager.urls(for: .cachesDirectory, in: .userDomainMask).first)
    #expect(copy.deletingLastPathComponent().path == cache.path)
    #expect(copy.lastPathComponent.hasPrefix("labnote-import-"))
    #expect(copy.pathExtension == "labnote")
    #expect(try Data(contentsOf: copy) == original)
    try manager.removeItem(at: copy)
    #expect(try Data(contentsOf: source) == original)
  }

  @Test func exportsAreRestrictedToTheRequestedKindOfTemporaryFile() throws {
    let manager = FileManager.default
    let cache = try #require(manager.urls(for: .cachesDirectory, in: .userDomainMask).first)
    let backup = cache.appendingPathComponent("labnote-export-\(UUID().uuidString)")
    let report = cache.appendingPathComponent("labnote-report-\(UUID().uuidString)")
    try manager.createDirectory(at: backup, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: backup) }
    try manager.createDirectory(at: report, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: report) }

    for (folder, name, isReport) in [
      (backup, "sample.labnote", false), (report, "sample.html", true), (report, "sample.csv", true)
    ] {
      let file = folder.appendingPathComponent(name)
      try Data("example".utf8).write(to: file)
      #expect(LabNoteDocuments.exportFile(file.path, report: isReport) != nil)
      #expect(LabNoteDocuments.exportFile(file.path, report: !isReport) == nil)
    }
    let wrong = backup.appendingPathComponent("sample.csv")
    try Data("wrong folder".utf8).write(to: wrong)
    #expect(LabNoteDocuments.exportFile(wrong.path, report: true) == nil)
    #expect(LabNoteDocuments.exportFile(wrong.path, report: false) == nil)
    let link = report.appendingPathComponent("link.csv")
    try manager.createSymbolicLink(at: link, withDestinationURL: wrong)
    #expect(LabNoteDocuments.exportFile(link.path, report: true) == nil)
  }
}
