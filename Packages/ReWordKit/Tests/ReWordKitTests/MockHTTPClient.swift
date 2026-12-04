import Foundation
@testable import ReWordKit

/// General-purpose HTTP stub: an ordered queue of canned replies (status + body, or a thrown
/// error) and a record of every request sent. Reused by provider tests.
final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    enum Reply {
        case response(status: Int, body: Data)
        case failure(Error)
    }

    private let lock = NSLock()
    private var queue: [Reply]
    private var recorded: [URLRequest] = []

    init(replies: [Reply] = []) { queue = replies }

    convenience init(responses: [(Int, Data)]) {
        self.init(replies: responses.map { .response(status: $0.0, body: $0.1) })
    }

    convenience init(error: Error) { self.init(replies: [.failure(error)]) }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func enqueue(_ reply: Reply) { lock.withLock { queue.append(reply) } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply? = lock.withLock {
            recorded.append(request)
            return queue.isEmpty ? nil : queue.removeFirst()
        }
        switch reply {
        case .none:
            throw URLError(.badServerResponse)
        case .failure(let e):
            throw e
        case .response(let status, let body):
            let url = request.url ?? URL(string: "https://mock.invalid")!
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (body, resp)
        }
    }
}
