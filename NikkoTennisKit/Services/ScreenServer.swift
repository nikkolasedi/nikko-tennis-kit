import Foundation
import Network
import Observation

/// Shows the court on other screens in the same network. Browsers get a web page; another
/// iPhone with this app connects directly. Nothing leaves the local network.
@MainActor @Observable
final class ScreenServer {
    enum State: Equatable {
        case off, starting
        case running(address: String?)
        case failed(String)
    }

    nonisolated static let serviceType = "_nikkotennis._tcp"
    private static let preferredPort: UInt16 = 8080
    private static let maximumFailedCodes = 10

    private(set) var state: State = .off
    private(set) var viewerCount = 0
    /// Keeps others in the same network from watching.
    private(set) var code = ScreenServer.newCode()

    var isOn: Bool { state != .off }

    /// Page address with the code, for the QR code.
    var link: String? {
        guard case .running(let address?) = state else { return nil }
        return "http://\(address)/?code=\(code)"
    }

    @ObservationIgnored private var pageListener: NWListener?
    @ObservationIgnored private var webListener: NWListener?
    @ObservationIgnored private var appListener: NWListener?
    @ObservationIgnored private var viewers: [ObjectIdentifier: ScreenConnection] = [:]
    @ObservationIgnored private var pageConnections: [ObjectIdentifier: NWConnection] = [:]
    @ObservationIgnored private var failedCodes = 0
    @ObservationIgnored private var setup: ScreenSetup?
    @ObservationIgnored private var shot: ScreenShot?
    @ObservationIgnored private var demo: DemoMovie?
    @ObservationIgnored private var demoKey = ""

    /// The second racket of a two-player rally.
    private(set) var hasPlayer = false
    /// Nil refuses second rackets.
    @ObservationIgnored var onPlayerMessage: ((Data) -> Void)?
    @ObservationIgnored private var player: ScreenConnection?

    private static func newCode() -> String { String(format: "%06d", Int.random(in: 0...999_999)) }

    // MARK: Start and stop

    func start() {
        guard state == .off || isFailed else { return }
        state = .starting
        do {
            let web = NWParameters.tcp
            Self.tune(web)
            let socket = NWProtocolWebSocket.Options()
            socket.autoReplyPing = true
            web.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
            webListener = try listen(web, port: .any) { [weak self] in self?.accept($0, isWebSocket: true) }

            let app = NWParameters.tcp
            Self.tune(app)
            app.includePeerToPeer = true // Two iPhones also find each other without Wi-Fi.
            let listener = try listen(app, port: .any) { [weak self] in self?.accept($0, isWebSocket: false) }
            listener.service = NWListener.Service(name: "Nikko Racket", type: Self.serviceType)
            appListener = listener
            startPage(port: NWEndpoint.Port(rawValue: Self.preferredPort) ?? .any)
            for listener in [webListener, appListener] { listener?.start(queue: .main) }
        } catch {
            fail(error)
        }
    }

    func stop() {
        for listener in [pageListener, webListener, appListener] { listener?.cancel() }
        pageListener = nil
        webListener = nil
        appListener = nil
        viewers.values.forEach { $0.close() }
        viewers.removeAll()
        pageConnections.values.forEach { $0.cancel() }
        pageConnections.removeAll()
        viewerCount = 0
        shot = nil
        demo = nil
        demoKey = ""
        player = nil
        hasPlayer = false
        state = .off
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private static func tune(_ parameters: NWParameters) {
        // Send every small message at once instead of collecting them.
        (parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        parameters.allowLocalEndpointReuse = true
    }

    private func startPage(port: NWEndpoint.Port) {
        do {
            let parameters = NWParameters.tcp
            Self.tune(parameters)
            let listener = try NWListener(using: parameters, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.servePage(connection) }
            }
            listener.stateUpdateHandler = { [weak self] update in
                MainActor.assumeIsolated {
                    guard let self, self.pageListener === listener else { return }
                    switch update {
                    case .ready:
                        self.state = .running(address: Self.localAddress().map { "\($0):\(listener.port?.rawValue ?? 0)" })
                    case .failed(let error):
                        // The usual port may be taken by another app.
                        if port != .any { self.startPage(port: .any) } else { self.fail(error) }
                    default:
                        break
                    }
                }
            }
            pageListener = listener
            listener.start(queue: .main)
        } catch {
            if port != .any { startPage(port: .any) } else { fail(error) }
        }
    }

    private func listen(_ parameters: NWParameters, port: NWEndpoint.Port,
                        onConnection: @escaping @MainActor (NWConnection) -> Void) throws -> NWListener {
        let listener = try NWListener(using: parameters, on: port)
        listener.newConnectionHandler = { connection in MainActor.assumeIsolated { onConnection(connection) } }
        listener.stateUpdateHandler = { [weak self] update in
            MainActor.assumeIsolated { if case .failed(let error) = update { self?.fail(error) } }
        }
        return listener
    }

    private func fail(_ error: Error) {
        guard isOn else { return }
        stop()
        state = .failed("The second screen couldn't be started. Allow Local Network for this app in the iPhone's settings. \(error.localizedDescription)")
    }

    /// The network may have changed since the start.
    func refreshAddress() {
        guard case .running = state, let port = pageListener?.port else { return }
        state = .running(address: Self.localAddress().map { "\($0):\(port.rawValue)" })
    }

    // MARK: Viewers

    private func accept(_ connection: NWConnection, isWebSocket: Bool) {
        let viewer = ScreenConnection(connection, isWebSocket: isWebSocket)
        viewers[ObjectIdentifier(viewer)] = viewer
        viewer.onMessage = { [weak self, weak viewer] data in
            guard let self, let viewer else { return }
            if viewer === self.player { self.onPlayerMessage?(data) } else if !viewer.isAccepted { self.checkCode(data, from: viewer) }
        }
        viewer.onClose = { [weak self, weak viewer] in
            guard let self, let viewer else { return }
            self.viewers[ObjectIdentifier(viewer)] = nil
            if viewer === self.player {
                self.player = nil
                self.hasPlayer = false
            }
            self.countViewers()
        }
        viewer.start()
    }

    private func checkCode(_ data: Data, from viewer: ScreenConnection) {
        guard let hello = try? JSONDecoder().decode(ScreenHello.self, from: data), hello.code == code else {
            failedCodes += 1
            if failedCodes >= Self.maximumFailedCodes {
                code = Self.newCode()
                failedCodes = 0
            }
            if let answer = try? ScreenMessage(denied: true).data() { viewer.send(answer) }
            viewer.closeAfterSending()
            return
        }
        if hello.isPlayer == true {
            guard onPlayerMessage != nil else {
                viewer.close()
                return
            }
            player?.close()
            player = viewer
            hasPlayer = true
            return
        }
        viewer.isAccepted = true
        if let setup, let data = try? ScreenMessage(setup: setup).data() { viewer.send(data) }
        if let shot, let data = try? ScreenMessage(shot: shot).data() { viewer.send(data) }
        if let demo, let data = try? ScreenMessage(demo: demo).data() { viewer.send(data) }
        countViewers()
    }

    func sendToPlayer(_ message: RallyMessage, canSkip: Bool = false) {
        guard let player, let data = try? message.data() else { return }
        player.send(data, canSkip: canSkip)
    }

    private func countViewers() { viewerCount = viewers.values.filter(\.isAccepted).count }

    func publish(setup new: ScreenSetup) {
        guard new != setup else { return }
        setup = new
        broadcast(ScreenMessage(setup: new))
    }

    func publish(demo clip: DemoClip, handedness: Handedness, stance: Stance, offset: Vector3) {
        let key = "\(clip) \(handedness) \(stance) \(offset)"
        guard key != demoKey else { return }
        demoKey = key
        let movie = DemoMovie(clip: clip, handedness: handedness, stance: stance, offset: offset)
        demo = movie
        broadcast(ScreenMessage(demo: movie))
    }

    func publish(shot new: Shot) {
        guard new.id != shot?.id else { return }
        publish(shot: ScreenShot(new))
    }

    func publish(shot message: ScreenShot) {
        guard message.id != shot?.id else { return }
        shot = message
        broadcast(ScreenMessage(shot: message))
    }

    func publish(state: ScreenState) { broadcast(ScreenMessage(state: state), canSkip: true) }

    private func broadcast(_ message: ScreenMessage, canSkip: Bool = false) {
        guard viewerCount > 0, let data = try? message.data() else { return }
        for viewer in viewers.values where viewer.isAccepted { viewer.send(data, canSkip: canSkip) }
    }

    // MARK: Web page

    private func servePage(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        pageConnections[id] = connection
        connection.stateUpdateHandler = { [weak self] update in
            MainActor.assumeIsolated {
                switch update {
                case .failed, .cancelled: self?.pageConnections[id] = nil
                default: break
                }
            }
        }
        connection.start(queue: .main)
        readRequest(connection, Data())
        // Browsers open spare connections and never use them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { connection.cancel() }
    }

    private func readRequest(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let data, error == nil, received.count < 32_768 else { connection.cancel(); return }
                let all = received + data
                if let path = ScreenPage.requestedPath(all) {
                    connection.send(content: self.answer(path), completion: .contentProcessed { _ in connection.cancel() })
                } else if isComplete {
                    connection.cancel()
                } else {
                    self.readRequest(connection, all)
                }
            }
        }
    }

    private func answer(_ path: String) -> Data {
        guard path == "/" else { return ScreenPage.response(status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8)) }
        guard let file = Bundle.main.url(forResource: "SecondScreen", withExtension: "html"),
              let page = try? String(contentsOf: file, encoding: .utf8), let port = webListener?.port?.rawValue else {
            return ScreenPage.response(status: "500 Internal Server Error", type: "text/plain", body: Data("The page is missing.".utf8))
        }
        let filled = page.replacingOccurrences(of: "__WS_PORT__", with: String(port))
        return ScreenPage.response(status: "200 OK", type: "text/html", body: Data(filled.utf8))
    }

    /// This phone's address in the Wi-Fi network, or in its own hotspot.
    private static func localAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var found: [String: String] = [:]
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found[String(cString: entry.ifa_name)] = String(cString: host)
        }
        return found["en0"] ?? found.first { $0.key.hasPrefix("bridge") }?.value
    }
}
