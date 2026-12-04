import Testing
import Foundation
@testable import ReWordKit

@Test func jsonStoreRoundTripAndCorruptFile() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reword-test-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("nested/actions.json")
    let store = JSONFileStore<[Action]>(url: url)
    #expect(store.load() == nil)
    let actions = [Action(name: "A", instruction: "i", provider: .openAI, model: "m")]
    try store.save(actions)
    #expect(store.load() == actions)
    try Data("garbage".utf8).write(to: url)
    #expect(store.load() == nil)
}

@Test func supportDirectoryIsReWordUnderApplicationSupport() {
    #expect(AppPaths.supportDirectory.path.hasSuffix("/Library/Application Support/ReWord"))
}
