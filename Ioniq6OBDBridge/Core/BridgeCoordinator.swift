import Combine
import Foundation
import UIKit

/// Coordinates tiered OBD polling (fast BCM lamps, 1-2s BMS, 20s cells), 12V battery protection,
/// Numen 1-tap Yield, Raw Hex Logging, and streaming to `HeadUnitClient`.
@MainActor
public final class BridgeCoordinator: ObservableObject {
    public static let shared = BridgeCoordinator()

    public let elm = ELM327Session()
    public let hu = HeadUnitClient()

    @Published public var mode: OperatingMode = .full {
        didSet { onModeChanged(mode) }
    }
    @Published public var rawHexLogging: Bool = false {
        didSet { elm.rawLoggingEnabled = rawHexLogging }
    }
    @Published public var keepScreenAwake: Bool = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = keepScreenAwake }
    }
    @Published public var includeBrakeSwitch: Bool = false

    @Published public private(set) var bms = BMSTelemetry()
    @Published public private(set) var aux12v = Aux12VTelemetry()
    @Published public private(set) var lamps = LampsTelemetry()
    @Published public private(set) var cellsV: [Double] = []
    @Published public private(set) var hexLog: [String] = []
    @Published public private(set) var pingResult: String = ""

    private var lampDecoder = BCMLampDecoder(lowFromHead: true)
    private var bmsDecoder = EGMPBMSDecoder()
    private var pollTask: Task<Void, Never>?
    private var seq = 0
    private var bmsFastSeq = 0
    private var lampsSeq = 0
    private var cellsSeq = 0
    private var errorsTotal = 0
    private var nrcBusyCount = 0
    private var isotpRetries = 0
    private var consecutiveFailures = 0
    private var lastBmsPoll = Date.distantPast
    private var lastCellsPoll = Date.distantPast
    private var lastLampEmit = Date.distantPast
    private var lastTurnOrBrakeActive = Date.distantPast
    private var lastEmittedLamps = LampsTelemetry()
    private var activeLampQuery: (rx: String, did: UInt16)?
    private var earlyDeliveredForQuery = false
    private var turnJitterIdx = 0
    private static let turnJitterMs: [UInt64] = [0, 19, 7, 29, 13, 3, 23, 17, 31, 11]
    private var rawSnapshot: [String: String] = [:]

    private var cancellables = Set<AnyCancellable>()
    private var bgTaskId: UIBackgroundTaskIdentifier = .invalid

    /// Auto-disconnect BLE after this many consecutive NO DATA / timeout responses (12V protection).
    private let maxConsecutiveFailuresForSleep = 10

    public init() {
        elm.onRawLog = { [weak self] line in
            guard let self else { return }
            Task { @MainActor in
                self.appendLog(line)
            }
        }
        // Instant early-data delivery: parses complete BCM lamp reply the millisecond it arrives on BLE (before '>' prompt!)
        elm.onEarlyChunk = { [weak self] partialText in
            guard let self else { return }
            Task { @MainActor in
                guard !self.earlyDeliveredForQuery, let q = self.activeLampQuery else { return }
                let reply = ISOTPReassembler.parse(rawText: partialText, rxID: q.rx, did: q.did)
                if reply.status == .ok {
                    self.earlyDeliveredForQuery = true
                    self.applyLampPayload(did: q.did, data: reply.data)
                }
            }
        }
        // Automatically resume polling whenever CoreBluetooth wakes & reconnects in the background!
        elm.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in
                guard let self else { return }
                if st == .ready && self.mode != .passiveWait {
                    self.consecutiveFailures = 0
                    self.hu.start()
                    if self.pollTask == nil {
                        self.startPollingLoop()
                    }
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.armShortBackgroundHandoff()
            }
        }

        hu.start()
        elm.connect()
        startPollingLoop()
    }

    /// Called by Shortcuts (`StartOBDBridgeIntent`) or background restore to ensure seamless streaming with screen locked.
    public func ensureRunningInBackground() {
        consecutiveFailures = 0
        if mode == .passiveWait {
            mode = .full
        } else {
            hu.start()
            elm.connect()
            if pollTask == nil {
                startPollingLoop()
            }
        }
    }

    private func armShortBackgroundHandoff() {
        guard mode != .passiveWait else { return }
        if bgTaskId != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskId)
            bgTaskId = .invalid
        }
        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "OBDBridgeHandoff") { [weak self] in
            Task { @MainActor in
                if let self, self.bgTaskId != .invalid {
                    UIApplication.shared.endBackgroundTask(self.bgTaskId)
                    self.bgTaskId = .invalid
                }
            }
        }
    }

    public func toggleYieldForNumen() {
        if mode == .passiveWait {
            mode = .full
        } else {
            mode = .passiveWait
        }
    }

    public func reconnectBLE() {
        consecutiveFailures = 0
        if mode == .passiveWait {
            mode = .full
        } else {
            elm.connect()
        }
    }

    public func pingHeadUnit() {
        Task {
            pingResult = "Pinging..."
            pingResult = await hu.pingNow()
        }
    }

    public func clearLog() {
        hexLog.removeAll()
        rawSnapshot.removeAll()
    }

    public func exportedLogText() -> String {
        hexLog.joined(separator: "\n")
    }

    private func onModeChanged(_ newMode: OperatingMode) {
        consecutiveFailures = 0
        if newMode == .passiveWait {
            stopPollingLoop()
            elm.disconnect(reason: .yielded)
            appendLog("INFO Yielded BLE dongle (Numen can connect)")
        } else {
            elm.connect()
            startPollingLoop()
        }
    }

    private func startPollingLoop() {
        stopPollingLoop()
        pollTask = Task { [weak self] in
            var lampSlot = 0
            while !Task.isCancelled {
                guard let self else { break }
                guard self.mode != .passiveWait else { break }
                guard self.elm.state == .ready else {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }

                let now = Date()
                let signalingRecently = now.timeIntervalSince(self.lastTurnOrBrakeActive) < 3.5

                // 1. Slow BMS cell sweep (every 60 s) — NEVER interrupt active turn signals or braking!
                if (self.mode == .full || self.mode == .bmsOnly),
                   !signalingRecently,
                   now.timeIntervalSince(self.lastCellsPoll) >= 60.0 {
                    self.lastCellsPoll = now
                    await self.pollCellBlocks()
                    continue
                }

                // 2. Fast BMS tier (every 6.0 s in full mode, 1.5 s in bmsOnly) — yields during turn signals/braking!
                let bmsInterval: TimeInterval = (self.mode == .bmsOnly) ? 1.5 : 6.0
                if (self.mode == .full || self.mode == .bmsOnly),
                   !signalingRecently,
                   now.timeIntervalSince(self.lastBmsPoll) >= bmsInterval {
                    self.lastBmsPoll = now
                    await self.pollFastBMS()
                    continue
                }

                // 3. Real-time BCM exterior lamp tier — ZERO artificial sleep, full BLE speed (~15-22 Hz locked on 770)!
                if self.mode == .full || self.mode == .lampsOnly {
                    await self.pollLampSlot(&lampSlot)
                } else {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
    }

    private func stopPollingLoop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func pollFastBMS() async {
        var anyOK = false
        for (cmd, did) in [("220101", UInt16(0x0101)), ("220105", UInt16(0x0105))] {
            if let data = await query(tx: "7E4", rx: "7EC", cmd: cmd, did: did, timeout: 1.2) {
                anyOK = true
                bmsDecoder.apply(did: did, payload: data)
            }
        }
        guard anyOK else { return }
        bmsFastSeq += 1
        bms = bmsDecoder.bms
        aux12v = bmsDecoder.aux12v
        emitTelemetry(sendBMS: true, sendLamps: false, sendCells: false)
    }

    private func pollCellBlocks() async {
        var anyOK = false
        let blocks: [(String, UInt16)] = [
            ("220102", 0x0102), ("220103", 0x0103), ("220104", 0x0104), ("22010A", 0x010A)
        ]
        for (cmd, did) in blocks {
            if let data = await query(tx: "7E4", rx: "7EC", cmd: cmd, did: did, timeout: 1.5) {
                anyOK = true
                bmsDecoder.apply(did: did, payload: data)
            }
        }
        guard anyOK else { return }
        cellsSeq += 1
        cellsV = bmsDecoder.combinedCellsV
        emitTelemetry(sendBMS: false, sendLamps: false, sendCells: true)
    }

    private func pollLampSlot(_ slot: inout Int) async {
        let now = Date()
        let turnActive = (lamps.turnL ?? false) || (lamps.turnR ?? false) || (lamps.hazards ?? false)
            || now.timeIntervalSince(lastTurnOrBrakeActive) < 1.5
        // Anti-aliasing jitter while signaling so BLE polls never phase-lock onto the 350ms OFF half-cycle!
        if turnActive {
            let jitter = Self.turnJitterMs[turnJitterIdx % Self.turnJitterMs.count]
            turnJitterIdx += 1
            if jitter > 0 {
                try? await Task.sleep(nanoseconds: jitter * 1_000_000)
            }
        }
        // Balanced low-latency schedule:
        // - Signaling: BC07 (turn/hazard) every other read + paired reads for ~50ms edge pinning, BC06 (brake), BC09/BC10
        // - Idle: BC07 & BC06 interleaved tightly with BC09/BC10 (~150-220ms stalk response!)
        let schedule: [(String, String, String, UInt16)] = turnActive
            ? [("770", "778", "22BC07", 0xBC07), ("770", "778", "22BC07", 0xBC07),
               ("770", "778", "22BC06", 0xBC06), ("770", "778", "22BC07", 0xBC07),
               ("770", "778", "22BC06", 0xBC06), ("770", "778", "22BC09", 0xBC09),
               ("770", "778", "22BC07", 0xBC07), ("770", "778", "22BC06", 0xBC06),
               ("770", "778", "22BC07", 0xBC07), ("770", "778", "22BC10", 0xBC10)]
            : [("770", "778", "22BC07", 0xBC07), ("770", "778", "22BC06", 0xBC06),
               ("770", "778", "22BC09", 0xBC09), ("770", "778", "22BC07", 0xBC07),
               ("770", "778", "22BC06", 0xBC06), ("770", "778", "22BC10", 0xBC10)]

        let entry = schedule[slot % schedule.count]
        slot += 1
        if includeBrakeSwitch && slot % 20 == 0 {
            if let data = await query(tx: "7A0", rx: "7A8", cmd: "22B008", did: 0xB008, timeout: 0.6) {
                lampDecoder.apply(did: 0xB008, payload: data)
            }
        }
        activeLampQuery = (rx: entry.1, did: entry.3)
        earlyDeliveredForQuery = false
        defer {
            activeLampQuery = nil
            earlyDeliveredForQuery = false
        }
        guard let data = await query(tx: entry.0, rx: entry.1, cmd: entry.2, did: entry.3, timeout: 0.55) else { return }
        if !earlyDeliveredForQuery {
            applyLampPayload(did: entry.3, data: data)
        }
    }

    private func applyLampPayload(did: UInt16, data: [UInt8]) {
        guard lampDecoder.apply(did: did, payload: data) else { return }
        let newState = lampDecoder.state
        let now = Date()
        if (newState.turnL ?? false) || (newState.turnR ?? false) || (newState.hazards ?? false) {
            lastTurnOrBrakeActive = now
        }
        let stateChanged = newState != lastEmittedLamps
        let heartbeatDue = now.timeIntervalSince(lastLampEmit) >= 0.40
        lampsSeq += 1
        lamps = newState
        if stateChanged || heartbeatDue {
            lastEmittedLamps = newState
            lastLampEmit = now
            emitTelemetry(sendBMS: false, sendLamps: true, sendCells: false)
        }
    }

    private func query(tx: String, rx: String, cmd: String, did: UInt16, timeout: TimeInterval) async -> [UInt8]? {
        for attempt in 0...1 {
            do {
                try await elm.selectECU(tx: tx, rx: rx)
                let raw = try await elm.send(cmd, timeout: timeout)
                let reply = ISOTPReassembler.parse(rawText: raw, rxID: rx, did: did)
                if reply.status == .ok {
                    consecutiveFailures = 0
                    if rawHexLogging {
                        rawSnapshot["\(tx):\(cmd)"] = ISOTPReassembler.bytesToHex(reply.data)
                    }
                    return reply.data
                }
                if reply.isBusyNRC {
                    nrcBusyCount += 1
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    continue
                }
                if reply.status == .collision && attempt == 0 {
                    isotpRetries += 1
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    continue
                }
                if reply.isCanError {
                    errorsTotal += 1
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                handleFailure("\(tx):\(cmd) \(reply.status.rawValue) \(reply.note)")
                return nil
            } catch {
                handleFailure("\(tx):\(cmd) \(error.localizedDescription)")
                return nil
            }
        }
        return nil
    }

    private func handleFailure(_ reason: String) {
        errorsTotal += 1
        consecutiveFailures += 1
        appendLog("ERR \(reason)")
        if consecutiveFailures >= maxConsecutiveFailuresForSleep {
            appendLog("12V GUARD: \(consecutiveFailures) failures in a row — sleeping BLE & arming passive auto-wake")
            stopPollingLoop()
            elm.disconnect(reason: .asleep12V, armPassiveWake: true)
        }
    }

    private func emitTelemetry(sendBMS: Bool, sendLamps: Bool, sendCells: Bool) {
        seq += 1
        let payload = TelemetryPayload(
            seq: seq,
            source: mode == .lampsOnly ? "obd_y_splitter" : "ios_obd_bridge",
            mode: mode,
            ecuMeta: ECUMeta(
                bmsDecodedVerified: EGMPBMSDecoder.verifiedOnCar,
                lampsDecodedVerified: BCMLampDecoder.verifiedOnCar,
                bmsFastSeq: bmsFastSeq,
                lampsSeq: lampsSeq,
                cellsSeq: cellsSeq
            ),
            bms: sendBMS ? bms : nil,
            aux12v: sendBMS ? aux12v : nil,
            lamps: sendLamps ? lamps : nil,
            cellsV: sendCells ? cellsV : nil,
            link: LinkStats(
                dongleName: elm.dongleName.isEmpty ? nil : elm.dongleName,
                dongleLayout: elm.activeLayout.isEmpty ? nil : elm.activeLayout,
                rssiDbm: elm.rssiDbm,
                pollingHz: nil,
                errorsTotal: errorsTotal,
                nrcBusyCount: nrcBusyCount,
                isotpRetries: isotpRetries,
                rawHexLogging: rawHexLogging
            ),
            raw: rawHexLogging && !rawSnapshot.isEmpty ? rawSnapshot : nil
        )
        hu.send(payload)
    }

    private func appendLog(_ line: String) {
        let ts = Self.timeFormatter.string(from: Date())
        hexLog.append("[\(ts)] \(line)")
        if hexLog.count > 400 {
            hexLog.removeFirst(hexLog.count - 400)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()
}
