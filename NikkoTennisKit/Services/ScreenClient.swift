import Foundation
import Network
import Observation

/// Makes this iPhone the screen for another iPhone's racket.
@MainActor @Observable
final class ScreenClient {
    struct Racket: Identifiable, Equatable {
        let id: String
        let name: String
        let endpoint: NWEndpoint
    }

    enum State: Equatable {
        case searching, connecting, connected
        /// The connection broke; trying again by itself.
        case lost
        case wrongCode
    }

    private(set) var rackets: [Racket] = []
    private(set) var state: State = .searching
    private(set) var searchError: String?
    /// Refreshed about ten times a second. The 3D view reads `receiver` directly.
    private(set) var status: ScreenState?
    private(set) var decidedShot: ScreenShot?
    private(set) var beatsOn = [false, false, false]

    @ObservationIgnored private(set) var receiver = ScreenReceiver()
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var connection: ScreenConnection?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var target: (racket: Racket, code: String)?

    /// Set for a second racket: messages go here instead of to the screen.
    @ObservationIgnored var onPlayerMessage: ((Data) -> Void)?

    func send(_ data: Data, canSkip: Bool = false) { connection?.send(data, canSkip: canSkip) }

    var now: Double { ProcessInfo.processInfo.systemUptime }

    func search() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let new = NWBrowser(for: .bonjour(type: ScreenServer.serviceType, domain: nil), using: parameters)
        new.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                self?.rackets = results.compactMap { result in
                    guard case .service(let name, _, let domain, _) = result.endpoint else { return nil }
                    return Racket(id: name + domain, name: name, endpoint: result.endpoint)
                }.sorted { $0.name < $1.name }
            }
        }
        new.stateUpdateHandler = { [weak self] update in
            MainActor.assumeIsolated {
                switch update {
                case .failed(let error), .waiting(let error):
                    self?.searchError = "Allow Local Network for this app in the iPhone's settings. \(error.localizedDescription)"
                case .ready:
                    self?.searchError = nil
                default:
                    break
                }
            }
        }
        browser = new
        new.start(queue: .main)
    }

    func connect(to racket: Racket, code: String) {
        target = (racket, code)
        state = .connecting
        open()
    }

    func disconnect() {
        target = nil
        connection?.onClose = nil
        connection?.close()
        connection = nil
        refreshTask?.cancel()
        refreshTask = nil
        receiver = ScreenReceiver()
        status = nil
        decidedShot = nil
        state = .searching
    }

    func stop() {
        disconnect()
        browser?.cancel()
        browser = nil
        rackets = []
    }

    private func open() {
        guard let target else { return }
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        parameters.includePeerToPeer = true
        let new = ScreenConnection(NWConnection(to: target.racket.endpoint, using: parameters), isWebSocket: false)
        connection = new
        receiver = ScreenReceiver()
        let isPlayer = onPlayerMessage != nil
        new.onReady = { [weak new] in
            if let hello = try? JSONEncoder().encode(ScreenHello(code: target.code, isPlayer: isPlayer)) { new?.send(hello) }
        }
        new.onMessage = { [weak self] data in
            guard let self else { return }
            // One damaged message must not end the show.
            try? self.receiver.receive(data, now: self.now)
            if self.receiver.wasDenied {
                self.disconnect()
                self.state = .wrongCode
            } else if let onPlayerMessage = self.onPlayerMessage {
                self.state = .connected
                onPlayerMessage(data)
            } else if self.receiver.state != nil {
                self.state = .connected
            }
        }
        new.onClose = { [weak self] in self?.retry() }
        new.start()
        if refreshTask == nil { startRefreshing() }
    }

    private func retry() {
        guard target != nil else { return }
        state = .lost
        connection = nil
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.target != nil, self.connection == nil else { return }
            self.open()
        }
    }

    private func startRefreshing() {
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func refresh() {
        if onPlayerMessage == nil, state == .connected, receiver.isStale(now: now) {
            // The racket phone may be asleep or out of reach without saying goodbye.
            connection?.close()
        }
        status = receiver.state
        guard let time = receiver.drawTime(now: now) else { return }
        let ball = receiver.visibleBall
        decidedShot = ball.map { time >= $0.decided } == true ? receiver.shot : nil
        beatsOn = (receiver.state?.beats ?? []).map { time + ScreenReceiver.delay >= $0 && time < $0 + 0.5 }
    }

    func courtFrame() -> CourtFrame {
        guard let time = receiver.drawTime(now: now) else { return CourtFrame() }
        return CourtFrame(receiver, time: time)
    }
}
