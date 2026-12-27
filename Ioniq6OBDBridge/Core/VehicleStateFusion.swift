import Combine
import Foundation

/// Deterministic multi-source vehicle state fusion engine and `@MainActor` snapshot publisher.
///
/// Priority hierarchy:
/// 1. **Battery / BMS / Lamps / Charging Curve**: Live OBD-II (`7E4`/`770`) wins whenever fresh,
///    falling back to BlueLink Cloud (e.g. range, charge limits, offline SOC) and cached values.
/// 2. **Doors / Trunk / Hood / Locks / Cabin Climate**: Gen5W Head-Unit `/api/body` wins when
///    in-car and fresh, falling back to BlueLink Cloud (and GPS/TPMS) when away from the car.
/// 3. **Theme Sync**: `HeadUnitThemeSync` drives active ccNC colors & cached wallpaper metadata.
@MainActor
public final class VehicleStateFusion: ObservableObject {
    @Published public private(set) var snapshot: VehicleSnapshot

    private let store: SharedVehicleStore

    private var latestBMS: BMSTelemetry?
    private var latestAux12V: Aux12VTelemetry?
    private var latestLamps: LampsTelemetry?
    private var latestCellsV: [Double]?
    private var lastOBDUpdateAt: Date = .distantPast

    private var latestChargingSession: ChargingSession?
    private var latestBodyState: HeadUnitBodyState?
    private var lastBodyUpdateAt: Date = .distantPast
    private var latestTheme: HeadUnitThemeInfo?
    private var latestBlueLink: BlueLinkVehicleStatus?
    private var lastBlueLinkUpdateAt: Date = .distantPast

    private var bridgeConnected: Bool = false
    private var dongleConnected: Bool = false
    private var pollingHz: Double?
    private var operatingMode: OperatingMode = .full
    private var preconditioningMode: PreconditioningMode

    private var lastPersistedAt: Date = .distantPast

    public init(store: SharedVehicleStore = .shared) {
        self.store = store
        self.preconditioningMode = store.loadPreconditioningMode()
        var hydrated = store.loadSnapshot() ?? VehicleSnapshot()
        // Clear any legacy v0.4.0 hardcoded placeholder fields so live UI never mixes fake demo numbers with real data
        if hydrated.tpmsPsi == TPMSReadings(fl: 36, fr: 36, rl: 35, rr: 36) && hydrated.cabinTempF == 68.0 {
            hydrated.cabinTempF = nil
            hydrated.tpmsPsi = TPMSReadings()
            if hydrated.packVoltageV == 712.4 && hydrated.sohPct == 99.4 {
                hydrated.packVoltageV = nil
                hydrated.sohPct = nil
                hydrated.cellMinV = nil
                hydrated.cellMaxV = nil
                hydrated.cellDeltaMv = nil
                hydrated.moduleTempsC = []
                hydrated.tempMinC = nil
                hydrated.tempMaxC = nil
                hydrated.tempInletC = nil
                hydrated.aux12vV = nil
            }
            if hydrated.socDisplayPct == 78.0 && hydrated.rangeMiles == 248.0 {
                hydrated.socDisplayPct = nil
                hydrated.socBmsPct = nil
                hydrated.rangeMiles = nil
                hydrated.powerKw = nil
                hydrated.packCurrentA = nil
            }
        }
        if hydrated.targetTempF <= 62.0 && !hydrated.climateOn {
            hydrated.targetTempF = 70.0
        }
        hydrated.preconditioningActive = false
        hydrated.preconditioningMode = self.preconditioningMode
        hydrated.bridgeConnected = false
        hydrated.dongleConnected = false
        hydrated.dataSource = .cached
        self.snapshot = hydrated
        self.latestTheme = hydrated.theme
    }

    // MARK: - Live Source Updates

    public func updateFromOBD(
        bms: BMSTelemetry,
        aux12v: Aux12VTelemetry,
        lamps: LampsTelemetry? = nil,
        cellsV: [Double]? = nil,
        pollingHz: Double? = nil,
        dongleConnected: Bool = true,
        operatingMode: OperatingMode? = nil,
        at now: Date = Date()
    ) {
        latestBMS = bms
        latestAux12V = aux12v
        if let lamps { latestLamps = lamps }
        if let cellsV, !cellsV.isEmpty { latestCellsV = cellsV }
        if let pollingHz { self.pollingHz = pollingHz }
        self.dongleConnected = dongleConnected
        if let operatingMode { self.operatingMode = operatingMode }
        lastOBDUpdateAt = now
        recompute(now: now, persistImmediately: true, reloadWidgets: true)
    }

    public func updateCells(_ cellsV: [Double], at now: Date = Date()) {
        guard !cellsV.isEmpty else { return }
        latestCellsV = cellsV
        lastOBDUpdateAt = now
        recompute(now: now, persistImmediately: false, reloadWidgets: false)
    }

    /// High-frequency BCM lamp update (up to ~20 Hz): updates in-memory `@Published snapshot`
    /// immediately while throttling disk & WidgetKit writes so we never thrash flash/budget.
    public func updateLamps(_ lamps: LampsTelemetry, pollingHz: Double? = nil, at now: Date = Date()) {
        latestLamps = lamps
        if let pollingHz { self.pollingHz = pollingHz }
        lastOBDUpdateAt = now
        let shouldPersist = now.timeIntervalSince(lastPersistedAt) >= 5.0
        recompute(now: now, persistImmediately: shouldPersist, reloadWidgets: false)
    }

    public func updateChargingSession(_ session: ChargingSession?, at now: Date = Date()) {
        latestChargingSession = session
        recompute(now: now, persistImmediately: true, reloadWidgets: true)
    }

    public func updateHeadUnitBody(_ body: HeadUnitBodyState, at now: Date = Date()) {
        latestBodyState = body
        lastBodyUpdateAt = now
        recompute(now: now, persistImmediately: true, reloadWidgets: true)
    }

    public func updateTheme(_ theme: HeadUnitThemeInfo, at now: Date = Date()) {
        latestTheme = theme
        recompute(now: now, persistImmediately: true, reloadWidgets: true, forceWidgetReload: true)
    }

    public func updateBlueLink(_ status: BlueLinkVehicleStatus, at now: Date = Date()) {
        latestBlueLink = status
        lastBlueLinkUpdateAt = now
        recompute(now: now, persistImmediately: true, reloadWidgets: true, forceWidgetReload: true)
    }

    public func updateConnectivity(
        dongleConnected: Bool,
        bridgeConnected: Bool,
        operatingMode: OperatingMode,
        pollingHz: Double? = nil,
        at now: Date = Date()
    ) {
        self.dongleConnected = dongleConnected
        self.bridgeConnected = bridgeConnected
        self.operatingMode = operatingMode
        if let pollingHz { self.pollingHz = pollingHz }
        recompute(now: now, persistImmediately: true, reloadWidgets: true)
    }

    public func setPreconditioningMode(_ mode: PreconditioningMode, at now: Date = Date()) {
        preconditioningMode = mode
        store.savePreconditioningMode(mode)
        recompute(now: now, persistImmediately: true, reloadWidgets: true, forceWidgetReload: true)
    }

    /// Applies an immediate local/optimistic UI state mutation (e.g., from an interactive Widget intent)
    /// and persists it to `SharedVehicleStore` right away.
    public func applyLocalMutation(_ mutate: (inout VehicleSnapshot) -> Void, forceWidgetReload: Bool = true) {
        var next = snapshot
        mutate(&next)
        next.lastUpdatedMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
        snapshot = next
        lastPersistedAt = Date()
        store.saveSnapshot(next, reloadWidgets: true, forceWidgetReload: forceWidgetReload)
    }

    // MARK: - Pure Deterministic Fusion Engine

    /// Pure, side-effect-free fusion function combining all telemetry layers according to strict source priority.
    public nonisolated static func fuse(
        previous: VehicleSnapshot,
        obdBMS: BMSTelemetry? = nil,
        obdAux12V: Aux12VTelemetry? = nil,
        obdLamps: LampsTelemetry? = nil,
        obdCellsV: [Double]? = nil,
        obdFresh: Bool = false,
        chargingSession: ChargingSession? = nil,
        headUnitBody: HeadUnitBodyState? = nil,
        headUnitFresh: Bool = false,
        headUnitTheme: HeadUnitThemeInfo? = nil,
        blueLinkStatus: BlueLinkVehicleStatus? = nil,
        blueLinkFresh: Bool = false,
        bridgeConnected: Bool = false,
        dongleConnected: Bool = false,
        pollingHz: Double? = nil,
        operatingMode: OperatingMode = .full,
        preconditioningMode: PreconditioningMode? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) -> VehicleSnapshot {
        var out = previous

        let useOBD = obdFresh && (obdBMS != nil || obdAux12V != nil || obdLamps != nil || (obdCellsV?.isEmpty == false))
        let useBody = headUnitFresh && headUnitBody != nil

        // 1. Battery & BMS: OBD-II live (priority 1) -> BlueLink Cloud (priority 2) -> cached
        let bms = useOBD ? obdBMS : nil
        let bl = blueLinkStatus

        out.socDisplayPct = bms?.socDisplayPct ?? bl?.socDisplayPct ?? previous.socDisplayPct
        out.socBmsPct = bms?.socBmsPct ?? previous.socBmsPct
        out.rangeMiles = (useBody ? headUnitBody?.rangeMiles : nil) ?? bl?.rangeMiles ?? previous.rangeMiles
        out.packVoltageV = bms?.packVoltageV ?? previous.packVoltageV
        out.packCurrentA = bms?.packCurrentA ?? previous.packCurrentA
        out.powerKw = bms?.powerKw ?? previous.powerKw
        out.sohPct = bms?.sohPct ?? previous.sohPct
        out.cellMinV = bms?.cellVMin ?? previous.cellMinV
        out.cellMaxV = bms?.cellVMax ?? previous.cellMaxV
        out.cellDeltaMv = bms?.cellVDeltaMv ?? previous.cellDeltaMv

        if useOBD, let cells = obdCellsV, !cells.isEmpty {
            out.cellsV = cells
        }
        if let modTemps = bms?.moduleTempsC, !modTemps.isEmpty {
            out.moduleTempsC = modTemps
        }
        out.tempMinC = bms?.tempMinC ?? previous.tempMinC
        out.tempMaxC = bms?.tempMaxC ?? previous.tempMaxC
        out.tempInletC = bms?.tempInletC ?? previous.tempInletC
        out.heaterTempC = bms?.heaterTempC ?? previous.heaterTempC
        out.aux12vV = (useOBD ? obdAux12V?.voltageV : nil) ?? bl?.aux12vV ?? previous.aux12vV

        out.charging = bms?.charging ?? bl?.charging ?? previous.charging
        out.dcCharging = bms?.dcCharging ?? bl?.dcCharging ?? previous.dcCharging
        out.acCharging = bms?.acCharging ?? bl?.acCharging ?? previous.acCharging

        if let acLim = bl?.chargeLimitAC {
            out.chargeLimitAC = VehicleSnapshot.clampChargeLimit(acLim)
        }
        if let dcLim = bl?.chargeLimitDC {
            out.chargeLimitDC = VehicleSnapshot.clampChargeLimit(dcLim)
        }
        out.timeToTargetMin = bl?.timeToTargetMin ?? previous.timeToTargetMin

        if let session = chargingSession {
            out.peakChargeKw = session.peakKw
            out.energyAddedKwh = session.energyAddedKwh
        } else if !out.charging {
            // Preserve last session peak/energy if previously recorded
            out.peakChargeKw = previous.peakChargeKw
            out.energyAddedKwh = previous.energyAddedKwh
        }

        if let precondMode = preconditioningMode {
            out.preconditioningMode = precondMode
        }
        out.preconditioningActive = (bms?.preconditioningActive ?? false) && useOBD

        // 2. Climate: Head-Unit /api/body (priority 1 when in car) -> BlueLink Cloud (priority 2) -> cached
        let huBody = useBody ? headUnitBody : nil
        out.cabinTempF = huBody?.cabinTempF ?? bl?.cabinTempF ?? previous.cabinTempF
        out.targetTempF = huBody?.targetTempF ?? bl?.targetTempF ?? previous.targetTempF
        out.climateOn = huBody?.climateOn ?? bl?.climateOn ?? previous.climateOn
        out.defrostFront = huBody?.defrostFront ?? bl?.defrostFront ?? previous.defrostFront
        out.defrostRear = huBody?.defrostRear ?? bl?.defrostRear ?? previous.defrostRear
        out.steeringWheelHeat = huBody?.steeringWheelHeat ?? bl?.steeringWheelHeat ?? previous.steeringWheelHeat

        if let drvSeat = huBody?.driverSeatHeat ?? bl?.driverSeatHeat {
            out.driverSeatHeat = VehicleSnapshot.clampSeatLevel(drvSeat)
        }
        if let pasSeat = huBody?.passengerSeatHeat ?? bl?.passengerSeatHeat {
            out.passengerSeatHeat = VehicleSnapshot.clampSeatLevel(pasSeat)
        }

        // 3. Body & Security: Head-Unit /api/body (priority 1 when in car) -> BlueLink Cloud (priority 2) -> cached
        out.locked = huBody?.locked ?? bl?.locked ?? previous.locked
        out.doorFL = huBody?.doorFL ?? bl?.doorFL ?? previous.doorFL
        out.doorFR = huBody?.doorFR ?? bl?.doorFR ?? previous.doorFR
        out.doorRL = huBody?.doorRL ?? bl?.doorRL ?? previous.doorRL
        out.doorRR = huBody?.doorRR ?? bl?.doorRR ?? previous.doorRR
        out.trunkOpen = huBody?.trunkOpen ?? bl?.trunkOpen ?? previous.trunkOpen
        out.hoodOpen = huBody?.hoodOpen ?? bl?.hoodOpen ?? previous.hoodOpen
        out.chargePortOpen = huBody?.chargePortOpen ?? bl?.chargePortOpen ?? previous.chargePortOpen

        if let huTpms = huBody?.tpmsPsi, huTpms.hasAnyReading {
            out.tpmsPsi = TPMSReadings(
                fl: huTpms.fl ?? bl?.tpmsPsi?.fl ?? previous.tpmsPsi.fl,
                fr: huTpms.fr ?? bl?.tpmsPsi?.fr ?? previous.tpmsPsi.fr,
                rl: huTpms.rl ?? bl?.tpmsPsi?.rl ?? previous.tpmsPsi.rl,
                rr: huTpms.rr ?? bl?.tpmsPsi?.rr ?? previous.tpmsPsi.rr
            )
        } else if let blTpms = bl?.tpmsPsi, blTpms.hasAnyReading {
            out.tpmsPsi = TPMSReadings(
                fl: blTpms.fl ?? previous.tpmsPsi.fl,
                fr: blTpms.fr ?? previous.tpmsPsi.fr,
                rl: blTpms.rl ?? previous.tpmsPsi.rl,
                rr: blTpms.rr ?? previous.tpmsPsi.rr
            )
        }

        out.latitude = bl?.latitude ?? previous.latitude
        out.longitude = bl?.longitude ?? previous.longitude

        // 4. Live OBD & Head-Unit connectivity
        if useOBD, let lamps = obdLamps {
            out.lamps = lamps
        }
        out.bridgeConnected = bridgeConnected
        out.dongleConnected = dongleConnected
        out.pollingHz = dongleConnected ? pollingHz : nil
        out.operatingMode = operatingMode

        // 5. Theme Sync
        if let theme = headUnitTheme {
            out.theme = theme
        }

        // 6. Data source & timestamp determination
        if dongleConnected && useOBD {
            out.dataSource = .obdLive
            out.lastUpdatedMs = nowMs
        } else if bridgeConnected && useBody {
            out.dataSource = .headUnit
            out.lastUpdatedMs = max(huBody?.timestampMs ?? nowMs, previous.lastUpdatedMs)
        } else if blueLinkFresh, let bl {
            out.dataSource = .blueLink
            out.lastUpdatedMs = max(bl.timestampMs, previous.lastUpdatedMs)
        } else {
            out.dataSource = .cached
        }

        return out
    }

    // MARK: - Private

    private func recompute(
        now: Date,
        persistImmediately: Bool,
        reloadWidgets: Bool,
        forceWidgetReload: Bool = false
    ) {
        let nowMs = Int64((now.timeIntervalSince1970 * 1000.0).rounded())
        let obdFresh = now.timeIntervalSince(lastOBDUpdateAt) < 15.0
        let bodyFresh = now.timeIntervalSince(lastBodyUpdateAt) < 15.0
        let blFresh = latestBlueLink != nil && now.timeIntervalSince(lastBlueLinkUpdateAt) < 1800.0

        let next = Self.fuse(
            previous: snapshot,
            obdBMS: latestBMS,
            obdAux12V: latestAux12V,
            obdLamps: latestLamps,
            obdCellsV: latestCellsV,
            obdFresh: obdFresh,
            chargingSession: latestChargingSession,
            headUnitBody: latestBodyState,
            headUnitFresh: bodyFresh,
            headUnitTheme: latestTheme,
            blueLinkStatus: latestBlueLink,
            blueLinkFresh: blFresh,
            bridgeConnected: bridgeConnected,
            dongleConnected: dongleConnected,
            pollingHz: pollingHz,
            operatingMode: operatingMode,
            preconditioningMode: preconditioningMode,
            nowMs: nowMs
        )

        snapshot = next

        if persistImmediately {
            lastPersistedAt = now
            store.saveSnapshot(next, reloadWidgets: reloadWidgets, forceWidgetReload: forceWidgetReload)
        }
    }
}
