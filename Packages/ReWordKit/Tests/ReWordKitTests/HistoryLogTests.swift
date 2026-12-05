import Foundation
import Testing
@testable import ReWordKit

@Test func historyLimitOptionsAndDefault() {
    #expect(HistoryLog.limitOptions == [0, 5, 10, 25, 50])
    #expect(HistoryLog.defaultLimit == 10)
    #expect(AppSettings().historyLimit == 10)
}

@Test func historyAppendKeepsNewestUpToLimit() {
    var log = HistoryLog()
    for i in 0..<12 { log.append(.fixture(name: "\(i)"), limit: 10) }
    #expect(log.entries.count == 10)
    #expect(log.entries.first?.actionName == "11")
    #expect(log.entries.last?.actionName == "2")
}

@Test func historyLimitZeroKeepsNothing() {
    var log = HistoryLog(entries: [.fixture(name: "old")])
    log.append(.fixture(name: "new"), limit: 0)
    #expect(log.entries.isEmpty)
}

@Test func historyTrimDropsOldestOnly() {
    var log = HistoryLog()
    for i in 0..<25 { log.append(.fixture(name: "\(i)"), limit: 50) }
    log.trim(to: 5)
    #expect(log.entries.map(\.actionName) == ["24", "23", "22", "21", "20"])
    log.trim(to: 10)
    #expect(log.entries.count == 5)
    log.trim(to: 0)
    #expect(log.entries.isEmpty)
}

@Test func settingsDecodeSanitizesHistoryLimit() throws {
    func decode(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }
    #expect(try decode("{}").historyLimit == 10)
    #expect(try decode(#"{"historyLimit":25}"#).historyLimit == 25)
    #expect(try decode(#"{"historyLimit":0}"#).historyLimit == 0)
    #expect(try decode(#"{"historyLimit":7}"#).historyLimit == 10)
    #expect(try decode(#"{"historyLimit":-3}"#).historyLimit == 10)
}
