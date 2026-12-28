import Foundation
import Network

/// One connection between racket and screen. Browsers use WebSocket messages; the app uses
/// one line of JSON per message.
@MainActor
final class ScreenConnection {
    var isAccepted = false
    var onMessage: ((Data) -> Void)?
    var onReady: (() -> Void)?
    /// Called once.
    var onClose: (() -> Void)?

    private static let newline = UInt8(ascii: "\n")
    private static let maximumMessage = 1 << 20

    private let connection: NWConnection
    private let isWebSocket: Bool
    private var received = Data()
    private var unsent = 0
    private var isClosed = false

    init(_ connection: NWConnection, isWebSocket: Bool) {
        self.connection = connection
        self.isWebSocket = isWebSocket
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] update in
            MainActor.assumeIsolated {
                switch update {
                case .ready: self?.onReady?()
                case .failed, .cancelled: self?.finish()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive()
    }

    func close() {
        connection.cancel()
        finish()
    }

    /// Lets the last message out first.
    func closeAfterSending() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.close()
        }
    }

    /// - Parameter canSkip: drop the message when the network can't keep up. The next one
    ///   is newer anyway.
    func send(_ data: Data, canSkip: Bool = false) {
        guard !isClosed, !(canSkip && unsent > 4) else { return }
        unsent += 1
        let completion = NWConnection.SendCompletion.contentProcessed { [weak self] _ in
            MainActor.assumeIsolated { self?.unsent -= 1 }
        }
        if isWebSocket {
            let context = NWConnection.ContentContext(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
            connection.send(content: data, contentContext: context, isComplete: true, completion: completion)
        } else {
            connection.send(content: data + [Self.newline], completion: completion)
        }
    }

    private func receive() {
        if isWebSocket {
            connection.receiveMessage { [weak self] data, context, _, error in
                MainActor.assumeIsolated {
                    guard let self, !self.isClosed else { return }
                    let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                    guard error == nil, let metadata, metadata.opcode != .close else { self.close(); return }
                    if let data, !data.isEmpty { self.onMessage?(data) }
                    self.receive()
                }
            }
        } else {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
                MainActor.assumeIsolated {
                    guard let self, !self.isClosed else { return }
                    if let data { self.received.append(data) }
                    while let end = self.received.firstIndex(of: Self.newline) {
                        let line = Data(self.received[..<end])
                        self.received = Data(self.received[self.received.index(after: end)...])
                        self.onMessage?(line)
                    }
                    guard error == nil, !isComplete, self.received.count < Self.maximumMessage else { self.close(); return }
                    self.receive()
                }
            }
        }
    }

    private func finish() {
        guard !isClosed else { return }
        isClosed = true
        onClose?()
        onMessage = nil
        onReady = nil
        onClose = nil
    }
}
