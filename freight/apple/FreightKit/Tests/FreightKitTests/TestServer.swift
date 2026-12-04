import Foundation
import Network
import Synchronization

/// An HTTP server on loopback for tests: each request's path answered as
/// `answer` says, a body sent in chunks a pause apart (so a test can stop
/// reading partway), what it was asked and when a connection ended
/// recorded.
final class TestServer: Sendable {
    struct Answer: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var chunks: [Data] = []
        var pause: Duration = .zero
        /// Whether to say the body's length, else sent until the
        /// connection closes, as a streamed answer is.
        var sayLength = true

        static func redirect(_ location: String) -> Answer {
            Answer(status: 302, headers: ["Location": location])
        }

        static func body(_ text: String) -> Answer {
            Answer(chunks: [Data(text.utf8)])
        }
    }

    private let listener: NWListener
    private let answer: @Sendable (String) -> Answer
    private let state = Mutex<(paths: [String], ended: Int, sent: Int)>(([], 0, 0))
    private let queue = DispatchQueue(label: "TestServer")

    var paths: [String] { state.withLock { $0.paths } }
    /// Connections ended, by either side.
    var ended: Int { state.withLock { $0.ended } }
    /// Body bytes sent so far.
    var sent: Int { state.withLock { $0.sent } }
    let port: UInt16

    init(_ answer: @escaping @Sendable (String) -> Answer) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = AsyncStream<UInt16> { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    continuation.yield(listener.port?.rawValue ?? 0)
                    continuation.finish()
                case .failed, .cancelled: continuation.finish()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: queue)
        var iterator = ready.makeAsyncIterator()
        port = await iterator.next() ?? 0
        self.listener = listener
        self.answer = answer
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
    }

    var base: String { "http://127.0.0.1:\(port)" }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed: self?.state.withLock { $0.ended += 1 }
            default: break
            }
        }
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let head = String(data: data, encoding: .utf8),
                  let line = head.split(separator: "\r\n").first else { return connection.cancel() }
            let parts = line.split(separator: " ")
            let path = parts.count > 1 ? String(parts[1]) : "/"
            self.state.withLock { $0.paths.append(path) }
            let answer = self.answer(path)
            let length = answer.chunks.reduce(0) { $0 + $1.count }
            var text = "HTTP/1.1 \(answer.status) X\r\n\(answer.sayLength ? "Content-Length: \(length)\r\n" : "")Connection: close\r\n"
            for (name, value) in answer.headers { text += "\(name): \(value)\r\n" }
            text += "\r\n"
            connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
            Task { await self.send(answer, on: connection) }
        }
    }

    private func send(_ answer: Answer, on connection: NWConnection) async {
        for chunk in answer.chunks {
            if answer.pause > .zero { try? await Task.sleep(for: answer.pause) }
            let failed = await withCheckedContinuation { continuation in
                connection.send(content: chunk, completion: .contentProcessed { continuation.resume(returning: $0 != nil) })
            }
            if failed { return connection.cancel() }
            state.withLock { $0.sent += chunk.count }
            if case .cancelled = connection.state { return }
        }
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
    }
}
