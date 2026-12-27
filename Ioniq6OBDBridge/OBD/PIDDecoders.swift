import Foundation

/// Verified BCM exterior lamp decoder for 2023 US-spec Hyundai IONIQ 6 SEL
/// (`F:\Projects\Ioniq6\b10u\tree\mod\src\ioniq6\cpclimate\ovl\ObdLamps.java`).
/// Note: `d[0]` is the first payload byte AFTER `62 <DID_HI> <DID_LO>`.
public struct BCMLampDecoder: Sendable {
    public static let verifiedOnCar = true
    public var lowFromHead: Bool = true
    public private(set) var state = LampsTelemetry()
    private var lowRaw: Bool = false

    public init(lowFromHead: Bool = true) {
        self.lowFromHead = lowFromHead
        self.state.lowBeamFromHeadFallback = lowFromHead
    }

    @discardableResult
    public mutating func apply(did: UInt16, payload d: [UInt8]) -> Bool {
        var updated = false
        switch did {
        case 0xBC06:
            guard d.count > 4 else { return false }
            state.brake = d[4] != 0
            updated = true
        case 0xBC07:
            guard d.count > 7 else { return false }
            let left = (d[7] & 0x04) != 0
            let right = (d[7] & 0x08) != 0
            state.turnL = left
            state.turnR = right
            state.hazards = left && right
            updated = true
        case 0xBC09:
            guard d.count > 7 else { return false }
            state.highBeam = (d[7] & 0x03) == 0x03
            state.position = (d[7] & 0x30) == 0x30
            lowRaw = (d[6] & 0xC0) == 0xC0
            state.lowBeam = lowRaw || (lowFromHead && (state.headlampsOn ?? false))
            updated = true
        case 0xBC10:
            guard d.count > 4 else { return false }
            let head = (d[4] & 0xF0) == 0xF0
            state.headlampsOn = head
            state.lowBeam = lowRaw || (lowFromHead && head)
            updated = true
        case 0xB008:
            guard d.count > 6 else { return false }
            state.brakeSw = (d[6] & 0x10) != 0
            updated = true
        default:
            return false
        }
        state.lowBeamFromHeadFallback = lowFromHead
        return updated
    }

    public mutating func reset() {
        lowRaw = false
        state = LampsTelemetry()
        state.lowBeamFromHeadFallback = lowFromHead
    }
}

/// E-GMP BMS decoder for `7E4/7EC` Service 0x22 DIDs (`220101`, `220105`, `220102`..`220104`, `22010A`).
///
/// IMPORTANT: Byte offsets are parameterized and marked `verifiedOnCar = false` until confirmed
/// against a Raw Hex Logger capture from this exact 2023 US IONIQ 6 SEL BMS firmware. Every decoded
/// field passes strict physical range sanity guards so a shifted firmware layout emits `nil`
/// rather than bogus telemetry.
///
/// Payload indexing: `d[0]` is the first byte AFTER `62 <DID_HI> <DID_LO>`.
public struct EGMPBMSDecoder: Sendable {
    /// Flip to `true` ONLY after confirming offsets against real `620101` / `620105` hex logs.
    public static let verifiedOnCar = false

    /// Configurable byte-offset layout (baseline HKMC / E-GMP 77.4 kWh layout).
    public struct Offsets: Sendable {
        // 220101 (typical ~57-60 bytes after 620101)
        public var bmsSoc = 4               // u8 * 0.5 (%)
        public var availChargeKw = 5        // u16BE * 0.01 (kW)
        public var availDischargeKw = 7     // u16BE * 0.01 (kW)
        public var statusRelay = 9          // bit flags (charging / relay)
        public var packCurrentA = 10        // s16BE * 0.1 (A)
        public var packVoltageV = 12        // u16BE * 0.1 (V)
        public var tempMaxC = 14            // s8 (C)
        public var tempMinC = 15            // s8 (C)
        public var moduleTempsRange = 16..<21 // 5x s8 (C)
        public var tempInletC = 22          // s8 (C)
        public var cellVMax = 23            // u8 * 0.02 (V)
        public var cellVMaxIdx = 24         // u8 (1-based)
        public var cellVMin = 25            // u8 * 0.02 (V)
        public var cellVMinIdx = 26         // u8 (1-based)
        public var heaterTempC = 28         // s8 (C)
        public var aux12v = 29              // u8 * 0.1 (V)
        public var cumChargeAh = 30         // u32BE * 0.1 (Ah)
        public var cumDischargeAh = 34      // u32BE * 0.1 (Ah)
        public var cecKwh = 38              // u32BE * 0.1 (kWh)
        public var cedKwh = 42              // u32BE * 0.1 (kWh)

        // 220105
        public var sohPct = 25              // u16BE * 0.1 (%)
        public var sohDetMaxPct = 27        // u16BE * 0.1 (%)
        public var sohDetMinPct = 29        // u16BE * 0.1 (%)
        public var displaySoc = 31          // u8 * 0.5 (%)
        public var conditioningByte = 22    // non-zero heuristic for heater/preconditioning

        public init() {}
    }

    public var offsets = Offsets()
    public private(set) var bms = BMSTelemetry()
    public private(set) var aux12v = Aux12VTelemetry()
    private var cellBlocks: [UInt16: [Double]] = [:]

    public init(offsets: Offsets = Offsets()) {
        self.offsets = offsets
    }

    @discardableResult
    public mutating func apply(did: UInt16, payload d: [UInt8]) -> Bool {
        switch did {
        case 0x0101:
            return decode0101(d)
        case 0x0105:
            return decode0105(d)
        case 0x0102, 0x0103, 0x0104, 0x010A:
            return decodeCellBlock(did: did, d: d)
        default:
            return false
        }
    }

    public var combinedCellsV: [Double] {
        let order: [UInt16] = [0x0102, 0x0103, 0x0104, 0x010A]
        return order.flatMap { cellBlocks[$0] ?? [] }
    }

    private mutating func decode0101(_ d: [UInt8]) -> Bool {
        guard d.count >= 30 else { return false }

        if let soc = u8(d, offsets.bmsSoc).map({ Double($0) * 0.5 }), (0.0...100.0).contains(soc) {
            bms.socBmsPct = round1(soc)
        }
        if let v = u16BE(d, offsets.packVoltageV).map({ Double($0) * 0.1 }), (350.0...900.0).contains(v) {
            bms.packVoltageV = round1(v)
        }
        if let a = s16BE(d, offsets.packCurrentA).map({ Double($0) * 0.1 }), (-1200.0...1200.0).contains(a) {
            bms.packCurrentA = round1(a)
        }
        if let v = bms.packVoltageV, let a = bms.packCurrentA {
            bms.powerKw = round2((v * a) / 1000.0)
        }
        if let chg = u16BE(d, offsets.availChargeKw).map({ Double($0) * 0.01 }), (0.0...400.0).contains(chg) {
            bms.availableChargeKw = round1(chg)
        }
        if let dis = u16BE(d, offsets.availDischargeKw).map({ Double($0) * 0.01 }), (0.0...500.0).contains(dis) {
            bms.availableDischargeKw = round1(dis)
        }
        if let st = u8(d, offsets.statusRelay) {
            bms.bmsRelayOn = (st & 0x01) != 0
            bms.charging = (st & 0x80) != 0
            bms.dcCharging = (st & 0x40) != 0
            bms.acCharging = (st & 0x20) != 0
        }
        if let tMax = s8(d, offsets.tempMaxC).map(Double.init), (-45.0...95.0).contains(tMax) {
            bms.tempMaxC = tMax
        }
        if let tMin = s8(d, offsets.tempMinC).map(Double.init), (-45.0...95.0).contains(tMin) {
            bms.tempMinC = tMin
        }
        var modTemps: [Double] = []
        for idx in offsets.moduleTempsRange {
            if let t = s8(d, idx).map(Double.init), (-45.0...95.0).contains(t) {
                modTemps.append(t)
            }
        }
        if !modTemps.isEmpty {
            bms.moduleTempsC = modTemps
        }
        if let inlet = s8(d, offsets.tempInletC).map(Double.init), (-45.0...95.0).contains(inlet) {
            bms.tempInletC = inlet
        }
        if let heater = s8(d, offsets.heaterTempC).map(Double.init), (-45.0...110.0).contains(heater) {
            bms.heaterTempC = heater
        }
        if let cMax = u8(d, offsets.cellVMax).map({ Double($0) * 0.02 }), (2.5...4.5).contains(cMax) {
            bms.cellVMax = round3(cMax)
        }
        if let cMaxIdx = u8(d, offsets.cellVMaxIdx).map(Int.init), (1...240).contains(cMaxIdx) {
            bms.cellVMaxIdx = cMaxIdx
        }
        if let cMin = u8(d, offsets.cellVMin).map({ Double($0) * 0.02 }), (2.5...4.5).contains(cMin) {
            bms.cellVMin = round3(cMin)
        }
        if let cMinIdx = u8(d, offsets.cellVMinIdx).map(Int.init), (1...240).contains(cMinIdx) {
            bms.cellVMinIdx = cMinIdx
        }
        if let cMax = bms.cellVMax, let cMin = bms.cellVMin, cMax >= cMin {
            bms.cellVDeltaMv = Int(((cMax - cMin) * 1000.0).rounded())
        }
        if let v12 = u8(d, offsets.aux12v).map({ Double($0) * 0.1 }), (6.0...16.5).contains(v12) {
            aux12v.voltageV = round1(v12)
        }
        if let ccc = u32BE(d, offsets.cumChargeAh).map({ Double($0) * 0.1 }), ccc >= 0, ccc < 5_000_000 {
            bms.cumulativeChargeAh = round1(ccc)
        }
        if let ccd = u32BE(d, offsets.cumDischargeAh).map({ Double($0) * 0.1 }), ccd >= 0, ccd < 5_000_000 {
            bms.cumulativeDischargeAh = round1(ccd)
        }
        if let cec = u32BE(d, offsets.cecKwh).map({ Double($0) * 0.1 }), cec >= 0, cec < 5_000_000 {
            bms.cecKwh = round1(cec)
        }
        if let ced = u32BE(d, offsets.cedKwh).map({ Double($0) * 0.1 }), ced >= 0, ced < 5_000_000 {
            bms.cedKwh = round1(ced)
        }
        return true
    }

    private mutating func decode0105(_ d: [UInt8]) -> Bool {
        guard d.count >= 26 else { return false }
        if let soh = u16BE(d, offsets.sohPct).map({ Double($0) * 0.1 }), (50.0...105.0).contains(soh) {
            bms.sohPct = round1(soh)
        }
        if let dMax = u16BE(d, offsets.sohDetMaxPct).map({ Double($0) * 0.1 }), (0.0...50.0).contains(dMax) {
            bms.sohDetMaxPct = round1(dMax)
        }
        if let dMin = u16BE(d, offsets.sohDetMinPct).map({ Double($0) * 0.1 }), (0.0...50.0).contains(dMin) {
            bms.sohDetMinPct = round1(dMin)
        }
        if let disp = u8(d, offsets.displaySoc).map({ Double($0) * 0.5 }), (0.0...100.0).contains(disp) {
            bms.socDisplayPct = round1(disp)
        }
        // Only flag active battery preconditioning when heater core is demonstrably hot above pack temp
        if let heater = bms.heaterTempC, let packMax = bms.tempMaxC {
            bms.preconditioningActive = (heater >= 35.0) && ((heater - packMax) >= 12.0)
        } else {
            bms.preconditioningActive = false
        }
        return true
    }

    /// Cell voltage blocks (`220102`..`220104`, `22010A`): standard HKMC 1 byte * 0.02 V starting at payload offset 4
    /// (verified as fallback/sanity-clamped to 2.5–4.5 V; skips 0x00 / 0xFF padding slots on smaller packs).
    private mutating func decodeCellBlock(did: UInt16, d: [UInt8]) -> Bool {
        let startOffset = 4
        guard d.count > startOffset else { return false }
        var volts: [Double] = []
        volts.reserveCapacity(min(32, d.count - startOffset))
        for i in startOffset..<min(d.count, startOffset + 32) {
            let v = Double(d[i]) * 0.02
            if (2.5...4.5).contains(v) {
                volts.append(round3(v))
            }
        }
        guard !volts.isEmpty else { return false }
        cellBlocks[did] = volts
        return true
    }

    // MARK: - Byte helpers
    private func u8(_ d: [UInt8], _ i: Int) -> UInt8? {
        guard i >= 0, i < d.count else { return nil }
        return d[i]
    }
    private func s8(_ d: [UInt8], _ i: Int) -> Int8? {
        u8(d, i).map { Int8(bitPattern: $0) }
    }
    private func u16BE(_ d: [UInt8], _ i: Int) -> UInt16? {
        guard i >= 0, i + 1 < d.count else { return nil }
        return (UInt16(d[i]) << 8) | UInt16(d[i + 1])
    }
    private func s16BE(_ d: [UInt8], _ i: Int) -> Int16? {
        u16BE(d, i).map { Int16(bitPattern: $0) }
    }
    private func u32BE(_ d: [UInt8], _ i: Int) -> UInt32? {
        guard i >= 0, i + 3 < d.count else { return nil }
        return (UInt32(d[i]) << 24) | (UInt32(d[i + 1]) << 16) | (UInt32(d[i + 2]) << 8) | UInt32(d[i + 3])
    }
    private func round1(_ v: Double) -> Double { (v * 10.0).rounded() / 10.0 }
    private func round2(_ v: Double) -> Double { (v * 100.0).rounded() / 100.0 }
    private func round3(_ v: Double) -> Double { (v * 1000.0).rounded() / 1000.0 }
}
