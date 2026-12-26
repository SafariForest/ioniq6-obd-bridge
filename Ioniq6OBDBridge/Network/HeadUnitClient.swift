import Combine
import Darwin
import Foundation
import Network

/// Streams v1 JSON telemetry to the Gen5W NEMESIS receiver over Wireless CarPlay's local Wi-Fi AP
/// (`en0` -> `192.168.0.1:8765`) without switching Wi-Fi SSIDs, interrupting CarPlay, or requiring
/// Apple's restricted multicast entitlement.
public final class HeadUnitClient: ObservableObject, @unchecked Sendable {
    public enum LinkState: String, Sendable {
        case disconnected = "Searching"
        case discovering = "Discovering HU"
        case connectedWS = "Connected (WebSocket)"
        case connectedHTTP = "Connected (HTTP Fallback)"
        case localNetworkDenied = "Local Network Denied"
    }

    private static let lastIPKey = "dev.ioniq6.obdbridge.lastHUIP"
    private let httpPort: UInt16
    private let udpPort: UInt16
    private let netQueue = DispatchQueue(label: "dev.ioniq6.obdbridge.net")
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let encoder = JSONEncoder()
    private var session: URLSession!
    private var wsSession: URLSession!
    private var wsTask: URLSessionWebSocketTask?
    private var wsPingTimer: DispatchSourceTimer?
    private var backoffSec: TimeInterval = 1.0
    private var isActive = false
    private var currentIP: String?
    private var isDiscovering = false

    @Published public private(set) var linkState: LinkState = .disconnected
    @Published public private(set) var endpointIP: String = UserDefaults.standard.string(forKey: lastIPKey) ?? "192.168.0.1"
    @Published public private(set) var lastRTTMs: Int?
    @Published public private(set) var txCount: Int = 0
    @Published public private(set) var txFailures: Int = 0
    @Published public var manualOverrideIP: String = ""
    @Published public var authToken: String = ""

    public init(httpPort: UInt16 = 8765, udpPort: UInt16 = 8766) {
        self.httpPort = httpPort
        self.udpPort = udpPort

        let httpCfg = URLSessionConfiguration.ephemeral
        httpCfg.timeoutIntervalForRequest = 1.5
        httpCfg.timeoutIntervalForResource = 3.0
        httpCfg.waitsForConnectivity = false
        self.session = URLSession(configuration: httpCfg)

        // Dedicated long-lived session for WebSocket so wsTask NEVER gets killed after 3 seconds!
        let wsCfg = URLSessionConfiguration.ephemeral
        wsCfg.timeoutIntervalForRequest = 60.0
        wsCfg.timeoutIntervalForResource = 86400.0
        wsCfg.waitsForConnectivity = false
        self.wsSession = URLSession(configuration: wsCfg)
    }

    public func start() {
        netQueue.async {
            guard !self.isActive else { return }
            self.isActive = true
            self.monitor.pathUpdateHandler = { [weak self] path in
                guard let self, self.isActive else { return }
                if path.status == .satisfied {
                    self.rediscoverIfNeeded()
                } else {
                    self.tearDownWS()
                    self.setState(.disconnected)
                }
            }
            self.monitor.start(queue: self.netQueue)
            self.rediscoverIfNeeded()
        }
    }

    public func stop() {
        netQueue.async {
            self.isActive = false
            self.monitor.cancel()
            self.tearDownWS()
            self.setState(.disconnected)
        }
    }

    public func pingNow() async -> String {
        let candidates = candidateIPs()
        for ip in candidates {
            if let ms = await probeHealth(ip: ip) {
                await MainActor.run {
                    self.endpointIP = ip
                    self.lastRTTMs = ms
                }
                UserDefaults.standard.set(ip, forKey: Self.lastIPKey)
                return "200 OK from \(ip):\(httpPort) (\(ms) ms)"
            }
        }
        return "Unreachable (\(candidates.joined(separator: ", ")))"
    }

    /// Sends one telemetry frame via WebSocket if open, falling back seamlessly to HTTP POST `/api/obd`.
    public func send(_ payload: TelemetryPayload) {
        guard let jsonData = try? encoder.encode(payload),
              let jsonText = String(data: jsonData, encoding: .utf8) else { return }

        netQueue.async {
            if let ws = self.wsTask, ws.state == .running {
                ws.send(.string(jsonText)) { [weak self] err in
                    guard let self else { return }
                    if let err {
                        self.recordFailure(err)
                        self.tearDownWS()
                        self.sendHTTPFallback(ip: self.currentIP ?? self.endpointIP, body: jsonData)
                        self.scheduleReconnect()
                    } else {
                        DispatchQueue.main.async { self.txCount += 1 }
                    }
                }
            } else {
                let ip = self.currentIP ?? self.endpointIP
                self.sendHTTPFallback(ip: ip, body: jsonData)
                self.rediscoverIfNeeded()
            }
        }
    }

    private func rediscoverIfNeeded() {
        guard isActive, !isDiscovering, wsTask == nil else { return }
        isDiscovering = true
        setState(.discovering)
        Task {
            defer { self.netQueue.async { self.isDiscovering = false } }
            let candidates = self.candidateIPs()
            for ip in candidates {
                if let rtt = await self.probeHealth(ip: ip) {
                    self.applyEndpoint(ip: ip, rttMs: rtt)
                    return
                }
                if let discIP = await self.unicastUDPDiscover(targetIP: ip) {
                    if let rtt = await self.probeHealth(ip: discIP) {
                        self.applyEndpoint(ip: discIP, rttMs: rtt)
                        return
                    }
                }
            }
            self.scheduleReconnect()
        }
    }

    private func applyEndpoint(ip: String, rttMs: Int) {
        UserDefaults.standard.set(ip, forKey: Self.lastIPKey)
        DispatchQueue.main.async {
            self.endpointIP = ip
            self.lastRTTMs = rttMs
        }
        netQueue.async {
            self.currentIP = ip
            self.backoffSec = 1.0
            self.openWebSocket(ip: ip)
        }
    }

    private func openWebSocket(ip: String) {
        tearDownWS()
        var comps = URLComponents()
        comps.scheme = "ws"
        comps.host = ip
        comps.port = Int(httpPort)
        comps.path = "/ws"
        if !authToken.isEmpty {
            comps.queryItems = [URLQueryItem(name: "token", value: authToken)]
        }
        guard let url = comps.url else { return }
        let task = wsSession.webSocketTask(with: url)
        self.wsTask = task
        task.resume()
        setState(.connectedWS)
        listenWS(task)
        startWSPing(task)
    }

    private func startWSPing(_ task: URLSessionWebSocketTask) {
        wsPingTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: netQueue)
        t.schedule(deadline: .now() + 20.0, repeating: 20.0)
        t.setEventHandler { [weak self, weak task] in
            guard let self, let task, self.wsTask === task else { return }
            task.sendPing { err in
                if let err {
                    self.recordFailure(err)
                    self.netQueue.async {
                        self.tearDownWS()
                        self.scheduleReconnect()
                    }
                }
            }
        }
        t.resume()
        wsPingTimer = t
    }

    private func listenWS(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.wsTask === task else { return }
            switch result {
            case .success:
                self.listenWS(task)
            case .failure(let err):
                self.recordFailure(err)
                self.netQueue.async {
                    self.tearDownWS()
                    self.scheduleReconnect()
                }
            }
        }
    }

    private func sendHTTPFallback(ip: String, body: Data) {
        guard let url = URL(string: "http://\(ip):\(httpPort)/api/obd") else { return }
        var req = URLRequest(url: url, timeoutInterval: 1.5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty {
            req.setValue(authToken, forHTTPHeaderField: "X-OBD-Token")
        }
        req.httpBody = body
        session.dataTask(with: req) { [weak self] _, resp, err in
            guard let self else { return }
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                DispatchQueue.main.async {
                    self.txCount += 1
                    if self.wsTask == nil { self.linkState = .connectedHTTP }
                }
            } else if let err {
                self.recordFailure(err)
            }
        }.resume()
    }

    private func probeHealth(ip: String) async -> Int? {
        guard let url = URL(string: "http://\(ip):\(httpPort)/api/health") else { return nil }
        let start = Date()
        do {
            var req = URLRequest(url: url, timeoutInterval: 1.0)
            req.httpMethod = "GET"
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                return Int(Date().timeIntervalSince(start) * 1000.0)
            }
        } catch let nwErr as URLError where nwErr.code == .notConnectedToInternet {
            setState(.disconnected)
        } catch {
            // Unreachable on this candidate
        }
        return nil
    }

    /// Unicast UDP 8766 discovery probe constrained to `.wifi` (no multicast entitlement required).
    private func unicastUDPDiscover(targetIP: String) async -> String? {
        await withCheckedContinuation { cont in
            let params = NWParameters.udp
            params.requiredInterfaceType = .wifi
            guard let port = NWEndpoint.Port(rawValue: udpPort) else {
                cont.resume(returning: nil)
                return
            }
            let conn = NWConnection(host: NWEndpoint.Host(targetIP), port: port, using: params)
            final class ResumeOnce: @unchecked Sendable {
                private let lock = NSLock()
                private var done = false
                func run(_ block: () -> Void) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !done else { return }
                    done = true
                    block()
                }
            }
            let once = ResumeOnce()
            let finish: @Sendable (String?) -> Void = { val in
                once.run {
                    conn.cancel()
                    cont.resume(returning: val)
                }
            }

            conn.stateUpdateHandler = { [weak self] st in
                switch st {
                case .ready:
                    let msg = Data(#"{"type":"discover","v":1}"#.utf8)
                    conn.send(content: msg, completion: .contentProcessed { _ in
                        conn.receiveMessage { data, _, _, _ in
                            if let data,
                               let text = String(data: data, encoding: .utf8),
                               text.contains("obd_bridge_hu") {
                                finish(targetIP)
                            } else {
                                finish(nil)
                            }
                        }
                    })
                case .waiting(let err):
                    if case .posix(let code) = err, code == .EPERM || code == .EACCES {
                        self?.setState(.localNetworkDenied)
                        finish(nil)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            conn.start(queue: netQueue)
            netQueue.asyncAfter(deadline: .now() + 0.8) { finish(nil) }
        }
    }

    /// Ordered candidate IPs: manual override -> last known IP -> en0 /24 `.1` -> Gen5W hotspot `192.168.0.1`.
    private func candidateIPs() -> [String] {
        var list: [String] = []
        let manual = manualOverrideIP.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { list.append(manual) }
        if let saved = UserDefaults.standard.string(forKey: Self.lastIPKey), !saved.isEmpty {
            list.append(saved)
        }
        if let gw = Self.en0GatewayGuess() {
            list.append(gw)
        }
        list.append("192.168.0.1")
        // De-duplicate preserving order
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// Reads local `en0` IPv4 address via POSIX `getifaddrs` and returns `<a.b.c>.1`.
    private static func en0GatewayGuess() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0", let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var sin = sockaddr_in()
                memcpy(&sin, addr, MemoryLayout<sockaddr_in>.size)
                var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sin.sin_addr, &ipBuf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    let ip = String(cString: ipBuf)
                    let parts = ip.split(separator: ".")
                    if parts.count == 4 {
                        return "\(parts[0]).\(parts[1]).\(parts[2]).1"
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return nil
    }

    private func scheduleReconnect() {
        guard isActive else { return }
        let delay = backoffSec
        backoffSec = min(15.0, backoffSec * 1.8)
        netQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.rediscoverIfNeeded()
        }
    }

    private func tearDownWS() {
        wsPingTimer?.cancel()
        wsPingTimer = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
    }

    private func recordFailure(_ err: Error) {
        DispatchQueue.main.async { self.txFailures += 1 }
        if (err as NSError).code == NSURLErrorCannotConnectToHost {
            // Leave state discovering/disconnected until next probe
        }
    }

    private func setState(_ st: LinkState) {
        DispatchQueue.main.async { self.linkState = st }
    }
}
