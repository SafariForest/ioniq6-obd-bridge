import Combine
import Foundation

/// Single data point along a recorded DC/AC charging curve.
public struct ChargingCurveSample: Codable, Equatable, Sendable {
    public let socPct: Double
    public let powerKw: Double
    public let tempMaxC: Double?
    public let packVoltageV: Double?
    public let timestampMs: Int64

    public init(
        socPct: Double,
        powerKw: Double,
        tempMaxC: Double? = nil,
        packVoltageV: Double? = nil,
        timestampMs: Int64
    ) {
        self.socPct = socPct
        self.powerKw = powerKw
        self.tempMaxC = tempMaxC
        self.packVoltageV = packVoltageV
        self.timestampMs = timestampMs
    }

    public var timestamp: Date {
        Date(timeIntervalSince1970: TimeInterval(timestampMs) / 1000.0)
    }
}

/// Persisted DC or AC charging session with minute-by-minute curve samples, peak kW,
/// and trapezoidally integrated energy added (kWh).
public struct ChargingSession: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let startedAtMs: Int64
    public var endedAtMs: Int64?
    public var isDC: Bool
    public var startSocPct: Double
    public var endSocPct: Double
    public var peakKw: Double
    public var energyAddedKwh: Double
    public var samples: [ChargingCurveSample]

    public init(
        id: UUID = UUID(),
        startedAtMs: Int64,
        endedAtMs: Int64? = nil,
        isDC: Bool,
        startSocPct: Double,
        endSocPct: Double,
        peakKw: Double,
        energyAddedKwh: Double = 0.0,
        samples: [ChargingCurveSample] = []
    ) {
        self.id = id
        self.startedAtMs = startedAtMs
        self.endedAtMs = endedAtMs
        self.isDC = isDC
        self.startSocPct = startSocPct
        self.endSocPct = endSocPct
        self.peakKw = peakKw
        self.energyAddedKwh = energyAddedKwh
        self.samples = samples
    }

    public var durationSeconds: TimeInterval {
        let endMs = endedAtMs ?? samples.last?.timestampMs ?? startedAtMs
        return max(0, TimeInterval(endMs - startedAtMs) / 1000.0)
    }
}

/// Records live DC/AC charging sessions from E-GMP BMS telemetry (minute-by-minute samples +
/// significant inflection points), computes peak power and trapezoidal energy added (kWh),
/// and persists recent sessions to `SharedVehicleStore` for Design #7's 800V Charging Curve.
@MainActor
public final class ChargingCurveRecorder: ObservableObject {
    @Published public private(set) var activeSession: ChargingSession?
    @Published public private(set) var recentSessions: [ChargingSession] = []
    @Published public private(set) var livePeakKw: Double?
    @Published public private(set) var liveEnergyAddedKwh: Double?

    private let store: SharedVehicleStore
    private let sampleIntervalSeconds: TimeInterval
    private let maxStoredSessions: Int
    private let maxGapForIntegrationSeconds: TimeInterval

    private var lastObservationTimeMs: Int64?
    private var lastObservationPowerKw: Double?
    private var nonChargingStreak: Int = 0
    private let nonChargingEndThreshold: Int

    public init(
        store: SharedVehicleStore = .shared,
        sampleIntervalSeconds: TimeInterval = 60.0,
        maxStoredSessions: Int = 25,
        maxGapForIntegrationSeconds: TimeInterval = 600.0,
        nonChargingEndThreshold: Int = 2
    ) {
        self.store = store
        self.sampleIntervalSeconds = max(1.0, sampleIntervalSeconds)
        self.maxStoredSessions = max(1, maxStoredSessions)
        self.maxGapForIntegrationSeconds = max(10.0, maxGapForIntegrationSeconds)
        self.nonChargingEndThreshold = max(1, nonChargingEndThreshold)

        self.recentSessions = store.loadChargingSessions()
        if let active = store.loadActiveChargingSession() {
            self.activeSession = active
            self.livePeakKw = active.peakKw
            self.liveEnergyAddedKwh = active.energyAddedKwh
            if let last = active.samples.last {
                self.lastObservationTimeMs = last.timestampMs
                self.lastObservationPowerKw = last.powerKw
            }
        }
    }

    /// Curve samples to render in Design #7 UI (active session if charging, otherwise most recent completed session).
    public var displayCurveSamples: [ChargingCurveSample] {
        if let active = activeSession, !active.samples.isEmpty {
            return active.samples
        }
        return recentSessions.first?.samples ?? []
    }

    /// Ingests live E-GMP `BMSTelemetry` directly from `BridgeCoordinator`.
    public func ingest(bms: BMSTelemetry, at date: Date = Date()) {
        let isCharging = (bms.charging == true) || (bms.dcCharging == true) || (bms.acCharging == true)
        guard let soc = bms.socDisplayPct ?? bms.socBmsPct else {
            if !isCharging {
                handleNotCharging(at: date)
            }
            return
        }
        // E-GMP BMS current sign convention can be negative during charge; normalize charging power to >= 0 kW.
        let rawPower = bms.powerKw ?? 0.0
        let chargePowerKw = isCharging ? abs(rawPower) : 0.0
        let isDC = (bms.dcCharging == true) || (chargePowerKw >= 20.0)

        ingestSample(
            socPct: soc,
            powerKw: chargePowerKw,
            tempMaxC: bms.tempMaxC,
            packVoltageV: bms.packVoltageV,
            isCharging: isCharging,
            isDC: isDC,
            at: date
        )
    }

    /// Direct ingestion entry point (also ideal for deterministic unit tests).
    public func ingestSample(
        socPct: Double,
        powerKw: Double,
        tempMaxC: Double? = nil,
        packVoltageV: Double? = nil,
        isCharging: Bool,
        isDC: Bool,
        at date: Date = Date()
    ) {
        let nowMs = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        let clampedSoc = min(max(socPct, 0.0), 100.0)
        let positivePower = max(0.0, powerKw)

        guard isCharging else {
            handleNotCharging(at: date)
            return
        }

        nonChargingStreak = 0

        if var session = activeSession {
            // Trapezoidal integration between every consecutive telemetry observation
            if let prevMs = lastObservationTimeMs, let prevKw = lastObservationPowerKw {
                let dtSec = TimeInterval(nowMs - prevMs) / 1000.0
                if dtSec > 0 && dtSec <= maxGapForIntegrationSeconds {
                    let avgKw = (prevKw + positivePower) * 0.5
                    session.energyAddedKwh = Self.round3(session.energyAddedKwh + (avgKw * (dtSec / 3600.0)))
                }
            }

            if isDC {
                session.isDC = true
            }
            session.endSocPct = Self.round1(clampedSoc)
            session.peakKw = Self.round2(max(session.peakKw, positivePower))

            if shouldAppendSample(to: session, socPct: clampedSoc, powerKw: positivePower, nowMs: nowMs) {
                session.samples.append(
                    ChargingCurveSample(
                        socPct: Self.round1(clampedSoc),
                        powerKw: Self.round2(positivePower),
                        tempMaxC: tempMaxC,
                        packVoltageV: packVoltageV,
                        timestampMs: nowMs
                    )
                )
            }

            activeSession = session
            livePeakKw = session.peakKw
            liveEnergyAddedKwh = session.energyAddedKwh
            lastObservationTimeMs = nowMs
            lastObservationPowerKw = positivePower
            store.saveActiveChargingSession(session)
        } else {
            let firstSample = ChargingCurveSample(
                socPct: Self.round1(clampedSoc),
                powerKw: Self.round2(positivePower),
                tempMaxC: tempMaxC,
                packVoltageV: packVoltageV,
                timestampMs: nowMs
            )
            let session = ChargingSession(
                startedAtMs: nowMs,
                endedAtMs: nil,
                isDC: isDC,
                startSocPct: Self.round1(clampedSoc),
                endSocPct: Self.round1(clampedSoc),
                peakKw: Self.round2(positivePower),
                energyAddedKwh: 0.0,
                samples: [firstSample]
            )
            activeSession = session
            livePeakKw = session.peakKw
            liveEnergyAddedKwh = session.energyAddedKwh
            lastObservationTimeMs = nowMs
            lastObservationPowerKw = positivePower
            store.saveActiveChargingSession(session)
        }
    }

    /// Finalizes the active charging session immediately and archives it into `recentSessions`.
    public func finishActiveSession(at date: Date = Date()) {
        guard var session = activeSession else { return }
        let nowMs = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        session.endedAtMs = max(nowMs, session.samples.last?.timestampMs ?? session.startedAtMs)

        activeSession = nil
        lastObservationTimeMs = nil
        lastObservationPowerKw = nil
        nonChargingStreak = 0
        store.saveActiveChargingSession(nil)

        // Archive only if meaningful (at least 2 samples, or >= 0.05 kWh, or peak >= 1.0 kW)
        if session.samples.count >= 2 || session.energyAddedKwh >= 0.05 || session.peakKw >= 1.0 {
            recentSessions.insert(session, at: 0)
            if recentSessions.count > maxStoredSessions {
                recentSessions.removeLast(recentSessions.count - maxStoredSessions)
            }
            store.saveChargingSessions(recentSessions)
        }
    }

    /// Clears all persisted session history.
    public func clearHistory() {
        recentSessions.removeAll()
        store.saveChargingSessions([])
    }

    /// Pure trapezoidal integration over an ordered array of `ChargingCurveSample`s.
    public nonisolated static func integrateEnergyKwh(
        samples: [ChargingCurveSample],
        maxGapSeconds: TimeInterval = 600.0
    ) -> Double {
        guard samples.count >= 2 else { return 0.0 }
        var total = 0.0
        for idx in 1..<samples.count {
            let prev = samples[idx - 1]
            let curr = samples[idx]
            let dtSec = TimeInterval(curr.timestampMs - prev.timestampMs) / 1000.0
            guard dtSec > 0 && dtSec <= maxGapSeconds else { continue }
            let avgKw = (max(0.0, prev.powerKw) + max(0.0, curr.powerKw)) * 0.5
            total += avgKw * (dtSec / 3600.0)
        }
        return round3(total)
    }

    // MARK: - Private Helpers

    private func handleNotCharging(at date: Date) {
        guard activeSession != nil else { return }
        nonChargingStreak += 1
        if nonChargingStreak >= nonChargingEndThreshold {
            finishActiveSession(at: date)
        }
    }

    private func shouldAppendSample(
        to session: ChargingSession,
        socPct: Double,
        powerKw: Double,
        nowMs: Int64
    ) -> Bool {
        guard let last = session.samples.last else { return true }
        let elapsedSec = TimeInterval(nowMs - last.timestampMs) / 1000.0
        if elapsedSec >= sampleIntervalSeconds {
            return true
        }
        // Capture meaningful curve knees (e.g., E-GMP 800V step-downs or >=1% SOC step) without flooding
        if elapsedSec >= 5.0 && (abs(socPct - last.socPct) >= 1.0 || abs(powerKw - last.powerKw) >= 10.0) {
            return true
        }
        return false
    }

    private nonisolated static func round1(_ v: Double) -> Double { (v * 10.0).rounded() / 10.0 }
    private nonisolated static func round2(_ v: Double) -> Double { (v * 100.0).rounded() / 100.0 }
    private nonisolated static func round3(_ v: Double) -> Double { (v * 1000.0).rounded() / 1000.0 }
}
