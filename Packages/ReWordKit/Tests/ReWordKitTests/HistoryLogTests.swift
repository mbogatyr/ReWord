import Testing
@testable import ReWordKit

@Test func historyCapsAtFiftyNewestFirst() {
    var log = HistoryLog()
    for i in 0..<55 { log.append(.fixture(name: "\(i)")) }
    #expect(log.entries.count == 50)
    #expect(log.entries.first?.actionName == "54")
    #expect(log.entries.last?.actionName == "5")
}
