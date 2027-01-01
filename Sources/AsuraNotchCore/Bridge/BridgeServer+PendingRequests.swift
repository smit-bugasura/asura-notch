import Foundation

/// A request whose hook still waits for the user's answer.
protocol PendingRequest {
    var clientID: UUID { get }
    /// What shows the request in the app.
    var event: AgentEvent { get }
}

/// Parallel tools of one session can ask at the same time, and every hook needs its own
/// answer. So requests wait in line: the app shows the first one, and an answer is for it.
extension BridgeServer {
    typealias PendingRequests<Request> = ReferenceWritableKeyPath<BridgeServer, [String: [Request]]>

    /// The next request shows a moment after the one before it, so that a double click
    /// cannot answer something the user has not seen.
    private static let nextRequestDelay: TimeInterval = 0.5

    func ask<Request: PendingRequest>(_ request: Request, for sessionID: String, in line: PendingRequests<Request>) {
        self[keyPath: line][sessionID, default: []].append(request)
        if self[keyPath: line][sessionID]?.count == 1 {
            emit(request.event)
        }
    }

    /// Takes the request of this client out of the line. Returns whether it was the one on show.
    @discardableResult
    func settle<Request: PendingRequest>(_ clientID: UUID, for sessionID: String, in line: PendingRequests<Request>) -> Bool {
        guard var waiting = self[keyPath: line][sessionID],
              let index = waiting.firstIndex(where: { $0.clientID == clientID }) else {
            return false
        }

        waiting.remove(at: index)
        self[keyPath: line][sessionID] = waiting.isEmpty ? nil : waiting
        guard index == 0 else {
            return false
        }

        if let next = waiting.first {
            queue.asyncAfter(deadline: .now() + Self.nextRequestDelay) { [weak self] in
                // It may have been answered elsewhere by now.
                guard let self, self[keyPath: line][sessionID]?.first?.clientID == next.clientID else { return }
                self.emit(next.event)
            }
        }
        return true
    }
}
