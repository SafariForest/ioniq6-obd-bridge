import Foundation

/// Battery preconditioning strategy exposed in Design #7 UI & Clear-Glass Widgets.
public enum PreconditioningMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case smart
    case always
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smart: return "Smart"
        case .always: return "Always"
        case .off: return "Off"
        }
    }

    /// Cycles `.smart -> .always -> .off -> .smart`.
    public var next: PreconditioningMode {
        switch self {
        case .smart: return .always
        case .always: return .off
        case .off: return .smart
        }
    }
}

/// Highest-priority live data source currently driving the fused `VehicleSnapshot`.
public enum VehicleDataSource: String, Codable, Equatable, Sendable {
    case obdLive = "obd_live"
    case headUnit = "head_unit"
    case blueLink = "bluelink"
    case cached = "cached"

    public var displayLabel: String {
        switch self {
        case .obdLive: return "OBD-II Live"
        case .headUnit: return "Head Unit"
        case .blueLink: return "BlueLink"
        case .cached: return "Cached"
        }
    }
}

/// Tire pressure readings in PSI for all four corners.
public struct TPMSReadings: Codable, Equatable, Sendable {
    public var fl: Double?
    public var fr: Double?
    public var rl: Double?
    public var rr: Double?

    public init(fl: Double? = nil, fr: Double? = nil, rl: Double? = nil, rr: Double? = nil) {
        self.fl = fl
        self.fr = fr
        self.rl = rl
        self.rr = rr
    }

    public var hasAnyReading: Bool {
        fl != nil || fr != nil || rl != nil || rr != nil
    }

    /// Returns `true` if any known corner drops below the given PSI warning threshold (default 31.0 PSI for IONIQ 6).
    public func hasLowPressure(thresholdPsi: Double = 31.0) -> Bool {
        [fl, fr, rl, rr].compactMap { $0 }.contains { $0 < thresholdPsi }
    }
}

/// Active ccNC / Gen5W head-unit theme metadata mirrored to the iPhone Duo app and Clear-Glass Widgets.
public struct HeadUnitThemeInfo: Codable, Equatable, Sendable {
    public var themeId: String
    public var name: String
    public var accentHex: String
    public var bgHexes: [String]
    public var hasWallpaper: Bool
    public var wallpaperHash: String?
    public var cachedWallpaperFilename: String?

    enum CodingKeys: String, CodingKey {
        case themeId = "theme_id"
        case name
        case accentHex = "accent_hex"
        case bgHexes = "bg_hexes"
        case hasWallpaper = "has_wallpaper"
        case wallpaperHash = "wallpaper_hash"
        case cachedWallpaperFilename = "cached_wallpaper_filename"
    }

    public init(
        themeId: String = "ioniq6_default",
        name: String = "IONIQ 6 Midnight",
        accentHex: String = "#00D4FF",
        bgHexes: [String] = ["#070B14", "#0D1526", "#132238"],
        hasWallpaper: Bool = false,
        wallpaperHash: String? = nil,
        cachedWallpaperFilename: String? = nil
    ) {
        self.themeId = themeId
        self.name = name
        self.accentHex = accentHex
        self.bgHexes = bgHexes
        self.hasWallpaper = hasWallpaper
        self.wallpaperHash = wallpaperHash
        self.cachedWallpaperFilename = cachedWallpaperFilename
    }

    public static let defaultTheme = HeadUnitThemeInfo()
}

/// Unified, Codable, Sendable vehicle snapshot consumed by Design #7 iPhone Duo UI and Clear-Glass Widgets.
/// Produced deterministically by `VehicleStateFusion` from live OBD-II/BMS, Gen5W `/api/body`,
/// Hyundai BlueLink US, and `HeadUnitThemeSync`.
public struct VehicleSnapshot: Codable, Equatable, Sendable {
    // MARK: - Battery & Charging
    public var socDisplayPct: Double?
    public var socBmsPct: Double?
    public var rangeMiles: Double?
    public var packVoltageV: Double?
    public var packCurrentA: Double?
    public var powerKw: Double?
    public var sohPct: Double?
    public var cellMinV: Double?
    public var cellMaxV: Double?
    public var cellDeltaMv: Int?
    public var cellsV: [Double]
    public var moduleTempsC: [Double]
    public var tempMinC: Double?
    public var tempMaxC: Double?
    public var tempInletC: Double?
    public var heaterTempC: Double?
    public var aux12vV: Double?
    public var charging: Bool
    public var dcCharging: Bool
    public var acCharging: Bool
    public var chargeLimitAC: Int
    public var chargeLimitDC: Int
    public var timeToTargetMin: Int?
    public var peakChargeKw: Double?
    public var energyAddedKwh: Double?
    public var preconditioningMode: PreconditioningMode
    public var preconditioningActive: Bool

    // MARK: - Climate
    public var cabinTempF: Double?
    public var targetTempF: Double
    public var climateOn: Bool
    public var defrostFront: Bool
    public var defrostRear: Bool
    public var steeringWheelHeat: Bool
    public var driverSeatHeat: Int
    public var passengerSeatHeat: Int

    // MARK: - Body & Security
    public var locked: Bool
    public var doorFL: Bool
    public var doorFR: Bool
    public var doorRL: Bool
    public var doorRR: Bool
    public var trunkOpen: Bool
    public var hoodOpen: Bool
    public var chargePortOpen: Bool
    public var tpmsPsi: TPMSReadings
    public var latitude: Double?
    public var longitude: Double?
    public var lastUpdatedMs: Int64

    // MARK: - Live OBD & Head-Unit
    public var lamps: LampsTelemetry
    public var bridgeConnected: Bool
    public var dongleConnected: Bool
    public var pollingHz: Double?
    public var operatingMode: OperatingMode
    public var dataSource: VehicleDataSource

    // MARK: - Active Theme Sync
    public var theme: HeadUnitThemeInfo

    public init(
        socDisplayPct: Double? = nil,
        socBmsPct: Double? = nil,
        rangeMiles: Double? = nil,
        packVoltageV: Double? = nil,
        packCurrentA: Double? = nil,
        powerKw: Double? = nil,
        sohPct: Double? = nil,
        cellMinV: Double? = nil,
        cellMaxV: Double? = nil,
        cellDeltaMv: Int? = nil,
        cellsV: [Double] = [],
        moduleTempsC: [Double] = [],
        tempMinC: Double? = nil,
        tempMaxC: Double? = nil,
        tempInletC: Double? = nil,
        heaterTempC: Double? = nil,
        aux12vV: Double? = nil,
        charging: Bool = false,
        dcCharging: Bool = false,
        acCharging: Bool = false,
        chargeLimitAC: Int = 80,
        chargeLimitDC: Int = 80,
        timeToTargetMin: Int? = nil,
        peakChargeKw: Double? = nil,
        energyAddedKwh: Double? = nil,
        preconditioningMode: PreconditioningMode = .smart,
        preconditioningActive: Bool = false,
        cabinTempF: Double? = nil,
        targetTempF: Double = 70.0,
        climateOn: Bool = false,
        defrostFront: Bool = false,
        defrostRear: Bool = false,
        steeringWheelHeat: Bool = false,
        driverSeatHeat: Int = 0,
        passengerSeatHeat: Int = 0,
        locked: Bool = true,
        doorFL: Bool = false,
        doorFR: Bool = false,
        doorRL: Bool = false,
        doorRR: Bool = false,
        trunkOpen: Bool = false,
        hoodOpen: Bool = false,
        chargePortOpen: Bool = false,
        tpmsPsi: TPMSReadings = TPMSReadings(),
        latitude: Double? = nil,
        longitude: Double? = nil,
        lastUpdatedMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0),
        lamps: LampsTelemetry = LampsTelemetry(),
        bridgeConnected: Bool = false,
        dongleConnected: Bool = false,
        pollingHz: Double? = nil,
        operatingMode: OperatingMode = .full,
        dataSource: VehicleDataSource = .cached,
        theme: HeadUnitThemeInfo = .defaultTheme
    ) {
        self.socDisplayPct = socDisplayPct
        self.socBmsPct = socBmsPct
        self.rangeMiles = rangeMiles
        self.packVoltageV = packVoltageV
        self.packCurrentA = packCurrentA
        self.powerKw = powerKw
        self.sohPct = sohPct
        self.cellMinV = cellMinV
        self.cellMaxV = cellMaxV
        self.cellDeltaMv = cellDeltaMv
        self.cellsV = cellsV
        self.moduleTempsC = moduleTempsC
        self.tempMinC = tempMinC
        self.tempMaxC = tempMaxC
        self.tempInletC = tempInletC
        self.heaterTempC = heaterTempC
        self.aux12vV = aux12vV
        self.charging = charging
        self.dcCharging = dcCharging
        self.acCharging = acCharging
        self.chargeLimitAC = Self.clampChargeLimit(chargeLimitAC)
        self.chargeLimitDC = Self.clampChargeLimit(chargeLimitDC)
        self.timeToTargetMin = timeToTargetMin
        self.peakChargeKw = peakChargeKw
        self.energyAddedKwh = energyAddedKwh
        self.preconditioningMode = preconditioningMode
        self.preconditioningActive = preconditioningActive
        self.cabinTempF = cabinTempF
        self.targetTempF = targetTempF
        self.climateOn = climateOn
        self.defrostFront = defrostFront
        self.defrostRear = defrostRear
        self.steeringWheelHeat = steeringWheelHeat
        self.driverSeatHeat = Self.clampSeatLevel(driverSeatHeat)
        self.passengerSeatHeat = Self.clampSeatLevel(passengerSeatHeat)
        self.locked = locked
        self.doorFL = doorFL
        self.doorFR = doorFR
        self.doorRL = doorRL
        self.doorRR = doorRR
        self.trunkOpen = trunkOpen
        self.hoodOpen = hoodOpen
        self.chargePortOpen = chargePortOpen
        self.tpmsPsi = tpmsPsi
        self.latitude = latitude
        self.longitude = longitude
        self.lastUpdatedMs = lastUpdatedMs
        self.lamps = lamps
        self.bridgeConnected = bridgeConnected
        self.dongleConnected = dongleConnected
        self.pollingHz = pollingHz
        self.operatingMode = operatingMode
        self.dataSource = dataSource
        self.theme = theme
    }

    // MARK: - Computed Helpers

    /// Best display state-of-charge percentage (`socDisplayPct` preferred, falling back to `socBmsPct`).
    public var effectiveSocPct: Double? {
        socDisplayPct ?? socBmsPct
    }

    public var anyDoorOpen: Bool {
        doorFL || doorFR || doorRL || doorRR
    }

    public var anyOpeningAjar: Bool {
        anyDoorOpen || trunkOpen || hoodOpen || chargePortOpen
    }

    public var lastUpdatedDate: Date {
        Date(timeIntervalSince1970: TimeInterval(lastUpdatedMs) / 1000.0)
    }

    public func isStale(now: Date = Date(), thresholdSeconds: TimeInterval = 300) -> Bool {
        now.timeIntervalSince(lastUpdatedDate) > thresholdSeconds
    }

    public static func clampSeatLevel(_ level: Int) -> Int {
        min(max(level, 0), 3)
    }

    /// Hyundai / Kia IONIQ 6 seat heater button sequence: Off(0) -> High(3) -> Med(2) -> Low(1) -> Off(0).
    public static func nextSeatHeatLevel(from current: Int) -> Int {
        switch clampSeatLevel(current) {
        case 0: return 3
        case 3: return 2
        case 2: return 1
        default: return 0
        }
    }

    public static func clampChargeLimit(_ pct: Int) -> Int {
        min(max(pct, 50), 100)
    }

    /// Realistic preview / WidgetKit placeholder snapshot for Design #7.
    public static let placeholder = VehicleSnapshot(
        socDisplayPct: 78.0,
        socBmsPct: 76.5,
        rangeMiles: 248.0,
        packVoltageV: 712.4,
        packCurrentA: 0.0,
        powerKw: 0.0,
        sohPct: 99.4,
        cellMinV: 3.94,
        cellMaxV: 3.96,
        cellDeltaMv: 20,
        moduleTempsC: [23, 24, 24, 23, 24],
        tempMinC: 23,
        tempMaxC: 24,
        tempInletC: 22,
        aux12vV: 13.8,
        charging: false,
        dcCharging: false,
        acCharging: false,
        chargeLimitAC: 80,
        chargeLimitDC: 80,
        preconditioningMode: .smart,
        preconditioningActive: false,
        cabinTempF: 68.0,
        targetTempF: 70.0,
        climateOn: false,
        locked: true,
        tpmsPsi: TPMSReadings(fl: 36, fr: 36, rl: 35, rr: 36),
        bridgeConnected: false,
        dongleConnected: false,
        operatingMode: .full,
        dataSource: .cached,
        theme: .defaultTheme
    )
}
