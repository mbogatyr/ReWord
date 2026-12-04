import Testing
import Foundation
@testable import ReWordKit

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("reword-test-\(UUID())")
}

private func files(in dir: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
}

@Test func jsonStoreRoundTripAndMissingFile() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("nested/actions.json")
    let store = JSONFileStore<[Action]>(url: url)
    #expect(try store.load() == nil)
    let actions = [Action(name: "A", instruction: "i", provider: .openAI, model: "m")]
    try store.save(actions)
    #expect(try store.load() == actions)
}

@Test func jsonStoreThrowsOnCorruptFile() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("actions.json")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("garbage".utf8).write(to: url)
    #expect(throws: (any Error).self) { try JSONFileStore<[Action]>(url: url).load() }
}

@Test func loadOrQuarantineReportsMissingAndLoaded() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = JSONFileStore<AppSettings>(url: dir.appendingPathComponent("settings.json"))
    guard case .missing = store.loadOrQuarantine() else { Issue.record("expected .missing"); return }
    try store.save(AppSettings(lmIdleMinutes: 7))
    guard case .loaded(let s) = store.loadOrQuarantine() else { Issue.record("expected .loaded"); return }
    #expect(s.lmIdleMinutes == 7)
}

@Test func loadOrQuarantineRenamesCorruptFile() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("actions.json")
    try Data("{not json".utf8).write(to: url)
    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 12, 4, 9, 5, 7)
    let now = Calendar.current.date(from: parts)!

    let outcome = JSONFileStore<[Action]>(url: url).loadOrQuarantine(now: now)

    guard case .quarantined(let moved) = outcome else { Issue.record("expected .quarantined, got \(outcome)"); return }
    #expect(moved.lastPathComponent == "actions.corrupt-20261204-090507.json")
    #expect(files(in: dir) == ["actions.corrupt-20261204-090507.json"])
    #expect(try Data(contentsOf: moved) == Data("{not json".utf8))
}

@Test func quarantineDoesNotOverwriteEarlierCopy() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("history.json")
    let store = JSONFileStore<HistoryLog>(url: url)
    let now = Date()
    try Data("1".utf8).write(to: url)
    _ = store.loadOrQuarantine(now: now)
    try Data("2".utf8).write(to: url)
    guard case .quarantined(let second) = store.loadOrQuarantine(now: now) else { Issue.record("expected .quarantined"); return }
    #expect(files(in: dir).count == 2)
    #expect(try Data(contentsOf: second) == Data("2".utf8))
}

@Test func corruptFileMessageNamesTheCopy() {
    #expect(UserMessages.corruptFile("actions.corrupt-20261204-090507.json")
            == "Файл настроек ReWord повреждён и сохранён как actions.corrupt-20261204-090507.json; загружены значения по умолчанию")
}

@Test func supportDirectoryIsReWordUnderApplicationSupport() {
    #expect(AppPaths.supportDirectory.path.hasSuffix("/Library/Application Support/ReWord"))
}
