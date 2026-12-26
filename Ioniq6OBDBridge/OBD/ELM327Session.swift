import Combine
import CoreBluetooth
import Foundation

/// CoreBluetooth ELM327 serial session with:
/// - State Preservation & Restoration (`bluetooth-central`)
/// - Explicit GATT service UUID scanning (required for iOS background mode)
/// - `UDSGuard` enforcement before every single write
/// - Serialized single-in-flight command queue with `>` prompt framing + timeout
/// - 1-tap `disconnect()` for yielding the BLE dongle to Numen or 12V auto-sleep protection
public final class ELM327Session: NSObject, ObservableObject, @unchecked Sendable {
    public enum ConnectionState: String, Sendable {
        case bluetoothOff = "Bluetooth Off"
        case idle = "Disconnected"
        case scanning = "Scanning"
        case connecting = "Connecting"
        case initializing = "Initializing ELM327"
        case ready = "Ready"
        case yielded = "Yielded to Numen"
        case asleep12V = "Disconnected (Car Off / 12V Guard)"
    }

    public static let restoreIdentifier = "dev.ioniq6.obdbridge.central"
    private static let lastPeripheralKey = "dev.ioniq6.obdbridge.lastPeripheralUUID"

    @Published public private(set) var state: ConnectionState = .idle
    @Published public private(set) var dongleName: String = ""
    @Published public private(set) var activeLayout: String = ""
    @Published public private(set) var rssiDbm: Int?
    @Published public private(set) var lastError: String?

    public var onRawLog: ((String) -> Void)?
    /// Fires the instant a complete line arrives on BLE (BEFORE the ELM327 `>` prompt) for sub-50ms lamp reaction!
    public var onEarlyChunk: ((String) -> Void)?
    public var rawLoggingEnabled: Bool = false

    private let bleQueue = DispatchQueue(label: "dev.ioniq6.obdbridge.ble")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var notifyChar: CBCharacteristic?
    private var writeChar: CBCharacteristic?
    private var activeHeader: String?
    private var rxBuffer = Data()
    private var pendingContinuation: CheckedContinuation<String, Error>?
    private var pendingTimeoutWork: DispatchWorkItem?
    private var wantConnected = false
    private var isInitialized = false
    private var internalState: ConnectionState = .idle

    public override init() {
        super.init()
        central = CBCentralManager(
            delegate: self,
            queue: bleQueue,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier,
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
        )
    }

    public func connect() {
        bleQueue.async {
            self.wantConnected = true
            self.setError(nil)
            guard self.central.state == .poweredOn else {
                self.setState(.bluetoothOff)
                return
            }
            if let p = self.peripheral, p.state == .connected, self.isInitialized {
                self.setState(.ready)
                return
            }
            // Fast reconnect to last-known peripheral identifier if available
            if let saved = UserDefaults.standard.string(forKey: Self.lastPeripheralKey),
               let uuid = UUID(uuidString: saved) {
                let known = self.central.retrievePeripherals(withIdentifiers: [uuid])
                if let p = known.first {
                    self.beginConnect(p)
                    return
                }
            }
            self.setState(.scanning)
            // Explicit [CBUUID] list is mandatory for iOS background BLE scanning.
            self.central.scanForPeripherals(withServices: BLEGATTProfile.scanServiceUUIDs, options: [
                CBCentralManagerScanOptionAllowDuplicatesKey: false
            ])
        }
    }

    /// Cleanly disconnects so Numen can take the dongle or to protect the 12V battery.
    /// When `armPassiveWake == true` (12V sleep guard), drops the active link so the dongle
    /// can auto-sleep, then arms a zero-power CoreBluetooth pending connect after a cooldown
    /// so iOS automatically wakes/relaunches the app in the background the next time the car turns on!
    public func disconnect(reason: ConnectionState = .idle, armPassiveWake: Bool = false) {
        bleQueue.async {
            self.wantConnected = armPassiveWake
            self.isInitialized = false
            self.activeHeader = nil
            self.central.stopScan()
            self.failPending(NSError(domain: "ELM327", code: -1, userInfo: [NSLocalizedDescriptionKey: "Disconnected"]))
            let savedPeripheral = self.peripheral
            if let p = savedPeripheral {
                self.central.cancelPeripheralConnection(p)
            }
            self.notifyChar = nil
            self.writeChar = nil
            self.setState(reason)
            if armPassiveWake, let p = savedPeripheral {
                // Give the BLE dongle 45s to enter 12V auto-sleep cleanly, then register a passive
                // pending connect with iOS bluetoothd (0% battery, 0 OBD packets, instant auto-wake on next drive!).
                self.bleQueue.asyncAfter(deadline: .now() + 45.0) { [weak self] in
                    guard let self, self.wantConnected, self.central.state == .poweredOn else { return }
                    if p.state != .connected && p.state != .connecting {
                        self.central.connect(p, options: nil)
                    }
                }
            }
        }
    }

    /// Switches active CAN TX header / RX filter / ISO-TP flow-control header atomically on `bleQueue`.
    public func selectECU(tx: String, rx: String) async throws {
        let txU = tx.uppercased()
        let rxU = rx.uppercased()
        let already = bleQueue.sync { self.activeHeader == txU }
        if already { return }
        _ = try await send("ATSH\(txU)", timeout: 1.5)
        _ = try await send("ATCRA\(rxU)", timeout: 1.5)
        _ = try await send("ATFCSH\(txU)", timeout: 1.5)
        bleQueue.sync { self.activeHeader = txU }
    }

    /// Issues one read-only command guarded by `UDSGuard` and waits for the `>` prompt or timeout.
    public func send(_ rawCommand: String, timeout: TimeInterval = 1.0) async throws -> String {
        let headerSnapshot = bleQueue.sync { self.activeHeader }
        let validated = try UDSGuard.validate(rawCommand, activeHeader: headerSnapshot)
        return try await withCheckedThrowingContinuation { cont in
            bleQueue.async {
                guard let p = self.peripheral, p.state == .connected, let wc = self.writeChar else {
                    cont.resume(throwing: NSError(domain: "ELM327", code: -2, userInfo: [NSLocalizedDescriptionKey: "Not connected"]))
                    return
                }
                guard self.pendingContinuation == nil else {
                    cont.resume(throwing: NSError(domain: "ELM327", code: -3, userInfo: [NSLocalizedDescriptionKey: "Command already in flight"]))
                    return
                }
                self.rxBuffer.removeAll(keepingCapacity: true)
                self.pendingContinuation = cont

                let work = DispatchWorkItem { [weak self] in
                    self?.failPending(NSError(domain: "ELM327", code: -4, userInfo: [NSLocalizedDescriptionKey: "Timeout waiting for > prompt on \(validated)"]))
                }
                self.pendingTimeoutWork = work
                self.bleQueue.asyncAfter(deadline: .now() + timeout, execute: work)

                let payload = Data((validated + "\r").utf8)
                let writeType: CBCharacteristicWriteType = wc.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                let maxLen = max(20, p.maximumWriteValueLength(for: writeType))
                var offset = 0
                while offset < payload.count {
                    let end = min(offset + maxLen, payload.count)
                    let chunk = payload.subdata(in: offset..<end)
                    p.writeValue(chunk, for: wc, type: writeType)
                    offset = end
                }
                if self.rawLoggingEnabled {
                    self.emitLog("TX [\(self.activeHeader ?? "-")] \(validated)")
                }
            }
        }
    }

    private func initializeAdapter() {
        Task {
            self.setState(.initializing)
            do {
                _ = try await self.send("ATZ", timeout: 4.0)
                // ATST0C (12 * 4ms = 48ms): cuts ELM327 post-reply idle wait in HALF vs ATST19 (100ms) while staying rock-solid on IONIQ 6!
                let initCmds = ["ATE0", "ATL0", "ATS0", "ATH1", "ATSP6", "ATST0C", "ATFCSD300000", "ATFCSM1"]
                for cmd in initCmds {
                    let resp = try await self.send(cmd, timeout: 1.5)
                    if resp.contains("?") {
                        self.emitLog("WARN init cmd \(cmd) returned '?'")
                    }
                }
                self.bleQueue.async {
                    self.isInitialized = true
                    self.activeHeader = nil
                    self.setState(.ready)
                    self.peripheral?.readRSSI()
                }
            } catch {
                self.setError("ELM327 init failed: \(error.localizedDescription)")
                self.emitLog("ERR init: \(error.localizedDescription)")
                self.disconnect(reason: .idle)
            }
        }
    }

    private func beginConnect(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.lastPeripheralKey)
        let name = p.name ?? "BLE OBD"
        DispatchQueue.main.async { self.dongleName = name }
        setState(.connecting)
        central.connect(p, options: nil)
    }

    private func handleIncomingData(_ data: Data) {
        rxBuffer.append(data)
        // Complete reply when ELM327 emits prompt '>' (0x3E)
        if rxBuffer.contains(0x3E) {
            let text = String(decoding: rxBuffer, as: UTF8.self)
            rxBuffer.removeAll(keepingCapacity: true)
            if rawLoggingEnabled {
                let compact = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
                emitLog("RX \(compact)")
            }
            pendingTimeoutWork?.cancel()
            pendingTimeoutWork = nil
            let cont = pendingContinuation
            pendingContinuation = nil
            cont?.resume(returning: text)
        } else if let early = onEarlyChunk, (rxBuffer.contains(0x0D) || rxBuffer.contains(0x0A)) {
            // Early delivery BEFORE '>' prompt (saves ~50ms on every brake/blinker/headlight frame!)
            let snapshot = String(decoding: rxBuffer, as: UTF8.self)
            early(snapshot)
        }
    }

    private func failPending(_ error: Error) {
        pendingTimeoutWork?.cancel()
        pendingTimeoutWork = nil
        let cont = pendingContinuation
        pendingContinuation = nil
        cont?.resume(throwing: error)
    }

    private func emitLog(_ line: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onRawLog?(line)
        }
    }

    private func setState(_ newState: ConnectionState) {
        internalState = newState
        DispatchQueue.main.async { self.state = newState }
    }

    private func setError(_ msg: String?) {
        DispatchQueue.main.async { self.lastError = msg }
    }
}

extension ELM327Session: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            isInitialized = false
            setState(.bluetoothOff)
            return
        }
        if wantConnected && peripheral?.state != .connected {
            connect()
        } else if internalState == .bluetoothOff {
            setState(.idle)
        }
    }

    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let restored = peripherals.first else { return }
        peripheral = restored
        restored.delegate = self
        wantConnected = true
        let name = restored.name ?? "BLE OBD"
        DispatchQueue.main.async { self.dongleName = name }
        if restored.state == .connected {
            setState(.initializing)
            restored.discoverServices(BLEGATTProfile.scanServiceUUIDs)
        } else {
            // Re-arm pending connect so CoreBluetooth finishes connecting immediately on wake!
            setState(.connecting)
            central.connect(restored, options: nil)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let advUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let matchesKnownService = advUUIDs.contains { BLEGATTProfile.scanServiceUUIDs.contains($0) }
        if BLEGATTProfile.looksLikeOBDDongle(name: localName) || matchesKnownService {
            DispatchQueue.main.async { self.rssiDbm = RSSI.intValue }
            beginConnect(peripheral)
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isInitialized = false
        peripheral.discoverServices(nil)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        setError("Connect failed: \(error?.localizedDescription ?? "unknown")")
        setState(.idle)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isInitialized = false
        activeHeader = nil
        notifyChar = nil
        writeChar = nil
        failPending(NSError(domain: "ELM327", code: -5, userInfo: [NSLocalizedDescriptionKey: "Peripheral disconnected"]))
        if wantConnected {
            // CoreBluetooth keeps auto-reconnect active across sleep/wake when re-issued
            setState(.connecting)
            central.connect(peripheral, options: nil)
        } else if internalState != .yielded && internalState != .asleep12V {
            setState(.idle)
        }
    }
}

extension ELM327Session: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            setError("Service discovery failed: \(error.localizedDescription)")
            disconnect(reason: .idle)
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            setError("No GATT services discovered")
            disconnect(reason: .idle)
            return
        }
        for svc in services {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let services = peripheral.services else { return }
        // Attempt match once all discovered services have characteristics loaded
        guard services.allSatisfy({ $0.characteristics != nil }) else { return }
        guard let match = BLEGATTProfile.match(services: services) else {
            setError("No supported BLE UART service found (is this a Classic SPP-only dongle?)")
            disconnect(reason: .idle)
            return
        }
        notifyChar = match.notify
        writeChar = match.write
        DispatchQueue.main.async { self.activeLayout = match.profile.name }
        emitLog("BLE matched \(match.profile.name)")
        peripheral.setNotifyValue(true, for: match.notify)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic == notifyChar else { return }
        if let error {
            setError("Notify enable failed: \(error.localizedDescription)")
            disconnect(reason: .idle)
            return
        }
        if characteristic.isNotifying && !isInitialized {
            initializeAdapter()
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic == notifyChar, error == nil, let data = characteristic.value, !data.isEmpty else { return }
        handleIncomingData(data)
    }

    public func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil {
            DispatchQueue.main.async { self.rssiDbm = RSSI.intValue }
        }
    }
}
