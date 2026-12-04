import Foundation
@testable import ReWordKit

extension HistoryEntry {
    static func fixture(name: String) -> HistoryEntry {
        HistoryEntry(actionName: name, original: "original", result: "result", outcome: .replaced)
    }
}
