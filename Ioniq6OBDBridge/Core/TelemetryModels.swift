import Foundation

public enum OperatingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Bridge owns the dongle: polls BMS (7E4) + BCM lamps (770). Recommended default.
    case full
    /// Disjoint ECU mode for Y-splitter fallback when Numen owns 7E4 BMS.
    case lampsOnly = "lamps_only"
    /// BMS-only logging mode (7E4).
    case bmsOnly = "bms_only"
    /// Polling paused and BLE disconnected so Numen can connect immediately.
    case passiveWait = "passive_wait"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .full: return "Full (BMS + Lamps)"
        case .lampsOnly: return "Lamps Only (770)"
        case .bmsOnly: return "BMS Only (7E4)"
        case .passiveWait: return "Yield / Paused"
        }
    }
}

public struct TelemetryPayload: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let timestampMs: Int64
    public let seq: Int
    public let source: String
    public let vehicle: String
    public let mode: String
    public var ecuMeta: ECUMeta?
    public var bms: BMSTelemetry?
    public var aux12v: Aux12VTelemetry?
    public var lamps: LampsTelemetry?
    public var cellsV: [Double]?
    public var link: LinkStats?
    public var raw: [String: String]?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case timestampMs = "timestamp_ms"
        case seq, source, vehicle, mode
        case ecuMeta = "ecu_meta"
        case bms
        case aux12v = "aux_12v"
        case lamps
        case cellsV = "cells_v"
        case link, raw
    }

    public init(
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0),
        seq: Int,
        source: String = "ios_obd_bridge",
        vehicle: String = "ioniq6_egmp",
        mode: OperatingMode,
        ecuMeta: ECUMeta? = nil,
        bms: BMSTelemetry? = nil,
        aux12v: Aux12VTelemetry? = nil,
        lamps: LampsTelemetry? = nil,
        cellsV: [Double]? = nil,
        link: LinkStats? = nil,
        raw: [String: String]? = nil
    ) {
        self.schemaVersion = 1
        self.timestampMs = timestampMs
        self.seq = seq
        self.source = source
        self.vehicle = vehicle
        self.mode = mode.rawValue
        self.ecuMeta = ecuMeta
        self.bms = bms
        self.aux12v = aux12v
        self.lamps = lamps
        self.cellsV = cellsV
        self.link = link
        self.raw = raw
    }
}

public struct ECUMeta: Codable, Equatable, Sendable {
    public var bmsDecodedVerified: Bool
    public var lampsDecodedVerified: Bool
    public var bmsFastSeq: Int
    public var lampsSeq: Int
    public var cellsSeq: Int

    enum CodingKeys: String, CodingKey {
        case bmsDecodedVerified = "bms_decoded_verified"
        case lampsDecodedVerified = "lamps_decoded_verified"
        case bmsFastSeq = "bms_fast_seq"
        case lampsSeq = "lamps_seq"
        case cellsSeq = "cells_seq"
    }
}

public struct BMSTelemetry: Codable, Equatable, Sendable {
    public var socDisplayPct: Double?
    public var socBmsPct: Double?
    public var sohPct: Double?
    public var sohDetMaxPct: Double?
    public var sohDetMinPct: Double?
    public var packVoltageV: Double?
    public var packCurrentA: Double?
    public var powerKw: Double?
    public var availableChargeKw: Double?
    public var availableDischargeKw: Double?
    public var cellVMin: Double?
    public var cellVMinIdx: Int?
    public var cellVMax: Double?
    public var cellVMaxIdx: Int?
    public var cellVDeltaMv: Int?
    public var tempMinC: Double?
    public var tempMaxC: Double?
    public var tempInletC: Double?
    public var heaterTempC: Double?
    public var moduleTempsC: [Double]?
    public var preconditioningActive: Bool?
    public var charging: Bool?
    public var dcCharging: Bool?
    public var acCharging: Bool?
    public var bmsRelayOn: Bool?
    public var cecKwh: Double?
    public var cedKwh: Double?
    public var cumulativeChargeAh: Double?
    public var cumulativeDischargeAh: Double?

    enum CodingKeys: String, CodingKey {
        case socDisplayPct = "soc_display_pct"
        case socBmsPct = "soc_bms_pct"
        case sohPct = "soh_pct"
        case sohDetMaxPct = "soh_det_max_pct"
        case sohDetMinPct = "soh_det_min_pct"
        case packVoltageV = "pack_voltage_v"
        case packCurrentA = "pack_current_a"
        case powerKw = "power_kw"
        case availableChargeKw = "available_charge_kw"
        case availableDischargeKw = "available_discharge_kw"
        case cellVMin = "cell_v_min"
        case cellVMinIdx = "cell_v_min_idx"
        case cellVMax = "cell_v_max"
        case cellVMaxIdx = "cell_v_max_idx"
        case cellVDeltaMv = "cell_v_delta_mv"
        case tempMinC = "temp_min_c"
        case tempMaxC = "temp_max_c"
        case tempInletC = "temp_inlet_c"
        case heaterTempC = "heater_temp_c"
        case moduleTempsC = "module_temps_c"
        case preconditioningActive = "preconditioning_active"
        case charging
        case dcCharging = "dc_charging"
        case acCharging = "ac_charging"
        case bmsRelayOn = "bms_relay_on"
        case cecKwh = "cec_kwh"
        case cedKwh = "ced_kwh"
        case cumulativeChargeAh = "cumulative_charge_ah"
        case cumulativeDischargeAh = "cumulative_discharge_ah"
    }

    public init() {}
}

public struct Aux12VTelemetry: Codable, Equatable, Sendable {
    public var voltageV: Double?

    enum CodingKeys: String, CodingKey {
        case voltageV = "voltage_v"
    }

    public init(voltageV: Double? = nil) {
        self.voltageV = voltageV
    }
}

public struct LampsTelemetry: Codable, Equatable, Sendable {
    public var brake: Bool?
    public var brakeSw: Bool?
    public var turnL: Bool?
    public var turnR: Bool?
    public var hazards: Bool?
    public var highBeam: Bool?
    public var lowBeam: Bool?
    public var position: Bool?
    public var headlampsOn: Bool?
    public var lowBeamFromHeadFallback: Bool = true

    enum CodingKeys: String, CodingKey {
        case brake
        case brakeSw = "brake_sw"
        case turnL = "turn_l"
        case turnR = "turn_r"
        case hazards
        case highBeam = "high_beam"
        case lowBeam = "low_beam"
        case position
        case headlampsOn = "headlamps_on"
        case lowBeamFromHeadFallback = "low_beam_from_head_fallback"
    }

    public init() {}
}

public struct LinkStats: Codable, Equatable, Sendable {
    public var dongleName: String?
    public var dongleLayout: String?
    public var rssiDbm: Int?
    public var pollingHz: Double?
    public var errorsTotal: Int
    public var nrcBusyCount: Int
    public var isotpRetries: Int
    public var rawHexLogging: Bool

    enum CodingKeys: String, CodingKey {
        case dongleName = "dongle_name"
        case dongleLayout = "dongle_layout"
        case rssiDbm = "rssi_dbm"
        case pollingHz = "polling_hz"
        case errorsTotal = "errors_total"
        case nrcBusyCount = "nrc_busy_count"
        case isotpRetries = "isotp_retries"
        case rawHexLogging = "raw_hex_logging"
    }
}
