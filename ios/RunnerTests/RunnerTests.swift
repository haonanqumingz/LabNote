import Foundation
import Testing

@testable import Runner

@Suite(.serialized)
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

  @Test func invalidImportsLeaveTheOriginalAndCacheIntact() throws {
    let manager = FileManager.default
    let cache = try #require(manager.urls(for: .cachesDirectory, in: .userDomainMask).first)
    let source = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: source, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: source) }
    let original = source.appendingPathComponent("实验 01.LABNOTE")
    let empty = source.appendingPathComponent("empty.labnote")
    let other = source.appendingPathComponent("file.csv")
    let link = source.appendingPathComponent("link.labnote")
    try Data("data".utf8).write(to: original)
    try Data().write(to: empty)
    try Data("value".utf8).write(to: other)
    try manager.createSymbolicLink(at: link, withDestinationURL: original)
    let before = try manager.contentsOfDirectory(atPath: cache.path).filter {
      $0.hasPrefix("labnote-import-")
    }
    for file in [empty, other, link] {
      #expect(throws: (any Error).self) { try LabNoteDocuments.importBackup(file) }
      #expect(manager.fileExists(atPath: file.path))
    }
    let after = try manager.contentsOfDirectory(atPath: cache.path).filter {
      $0.hasPrefix("labnote-import-")
    }
    #expect(Set(before) == Set(after))
    let copy = try LabNoteDocuments.importBackup(original)
    defer { try? manager.removeItem(at: copy) }
    #expect(try Data(contentsOf: copy) == Data(contentsOf: original))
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
    let empty = report.appendingPathComponent("空白.csv")
    try Data().write(to: empty)
    #expect(LabNoteDocuments.exportFile(empty.path, report: true) == nil)
    let alias = report.appendingPathComponent("alias.html")
    try manager.createSymbolicLink(
      at: alias, withDestinationURL: report.appendingPathComponent("sample.html")
    )
    #expect(LabNoteDocuments.exportFile(alias.path, report: true) == nil)
    let folderLink = cache.appendingPathComponent("labnote-report-\(UUID().uuidString)")
    try manager.createSymbolicLink(at: folderLink, withDestinationURL: report)
    defer { try? manager.removeItem(at: folderLink) }
    #expect(LabNoteDocuments.exportFile(folderLink.appendingPathComponent("sample.html").path, report: true) == nil)
    let wrong = backup.appendingPathComponent("sample.csv")
    try Data("wrong folder".utf8).write(to: wrong)
    #expect(LabNoteDocuments.exportFile(wrong.path, report: true) == nil)
    #expect(LabNoteDocuments.exportFile(wrong.path, report: false) == nil)
    let link = report.appendingPathComponent("link.csv")
    try manager.createSymbolicLink(at: link, withDestinationURL: wrong)
    #expect(LabNoteDocuments.exportFile(link.path, report: true) == nil)
  }
}
