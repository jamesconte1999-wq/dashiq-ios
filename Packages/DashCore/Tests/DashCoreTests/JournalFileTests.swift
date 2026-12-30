import Foundation
import Testing
@testable import DashCore

@Suite struct JournalFileTests {
    func scratch() -> JournalFile {
        let f = JournalFile(folder: FileManager.default.temporaryDirectory.appendingPathComponent("dashiq-test-\(UUID().uuidString)"))
        try! FileManager.default.createDirectory(at: f.folder, withIntermediateDirectories: true)
        return f
    }
    /// One fixed record per amount, so two calls compare equal.
    func journal(_ pay: Double) -> Journal {
        var j = Journal(), o = Offer(offered: pay, km: 3, minutes: 18)
        o.id = UUID(uuidString: "04462840-AC25-4FDD-AB04-0D4A64A20AE2")!; o.date = Date(timeIntervalSinceReferenceDate: 820_000_000); o.status = .completed
        j.offers = [o]
        return j
    }

    @Test func savesAndLoads() throws {
        let f = scratch()
        #expect(f.load() == .missing)
        try f.save(journal(10), keepPrevious: false)
        #expect(f.load() == .loaded(journal(10)))
    }
    @Test func keepsThePreviousGoodSave() throws {
        let f = scratch()
        try f.save(journal(10), keepPrevious: false)
        try f.save(journal(20), keepPrevious: true)
        #expect(f.load() == .loaded(journal(20)))
        #expect(try JSONDecoder().decode(Journal.self, from: Data(contentsOf: f.previous)) == journal(10))
    }
    @Test func recoversFromDamageWithoutLosingTheEvidence() throws {
        let f = scratch()
        try f.save(journal(10), keepPrevious: false)
        try f.save(journal(20), keepPrevious: true)
        try Data("{ half a file".utf8).write(to: f.main)
        guard case .recovered(let j, let kept) = f.load() else { Issue.record("damage went unnoticed"); return }
        #expect(j == journal(10) && kept.hasPrefix("journal.damaged-"))
        #expect(FileManager.default.fileExists(atPath: f.folder.appendingPathComponent(kept).path), "the damaged bytes are kept, not deleted")
        try f.save(journal(30), keepPrevious: true)
        #expect(f.load() == .loaded(journal(30)))
        #expect(try JSONDecoder().decode(Journal.self, from: Data(contentsOf: f.previous)) == journal(10), "a damaged file never becomes the previous save")
    }
    @Test func reportsWhenNothingCanBeRecovered() throws {
        let f = scratch()
        try Data("garbage".utf8).write(to: f.main)
        guard case .recovered(let j, _) = f.load() else { Issue.record("damage went unnoticed"); return }
        #expect(j == nil)
    }
    #if !os(Windows)
    @Test func failedSaveIsReportedAndKeepsTheLastGoodFile() throws {
        let f = scratch()
        try f.save(journal(10), keepPrevious: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: f.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.folder.path) }
        #expect(throws: JournalFile.SaveError.self) { try f.save(journal(99), keepPrevious: true) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.folder.path)
        #expect(f.load() == .loaded(journal(10)), "a failed save must not damage the last good save")
        try f.save(journal(99), keepPrevious: true)
        #expect(f.load() == .loaded(journal(99)), "saving works again once the cause is gone")
    }
    @Test func unwritableFolderOnFirstSaveIsReported() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("dashiq-ro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
        #expect(throws: JournalFile.SaveError.self) { try JournalFile(folder: parent.appendingPathComponent("DashIQ")).save(journal(1), keepPrevious: false) }
    }
    #endif
}
