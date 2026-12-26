import Combine
import Foundation

/// Decoded live native CAN body/climate/TPMS mirror returned by `GET http://<HU>:8765/api/body`.
public struct HeadUnitBodyState: Codable, Equatable, Sendable {
    public var locked: Bool?
    public var doorFL: Bool?
    public var doorFR: Bool?
    public var doorRL: Bool?
    public var doorRR: Bool?
    public var trunkOpen: Bool?
    public var hoodOpen: Bool?
    public var chargePortOpen: Bool?
    public var cabinTempF: Double?
    public var targetTempF: Double?
    public var climateOn: Bool?
    public var defrostFront: Bool?
    public var defrostRear: Bool?
    public var steeringWheelHeat: Bool?
    public var driverSeatHeat: Int?
    public var passengerSeatHeat: Int?
    public var tpmsPsi: TPMSReadings?
    public var rangeMiles: Double?
    public var timestampMs: Int64?

    public init(
        locked: Bool? = nil,
        doorFL: Bool? = nil,
        doorFR: Bool? = nil,
        doorRL: Bool? = nil,
        doorRR: Bool? = nil,
        trunkOpen: Bool? = nil,
        hoodOpen: Bool? = nil,
        chargePortOpen: Bool? = nil,
        cabinTempF: Double? = nil,
        targetTempF: Double? = nil,
        climateOn: Bool? = nil,
        defrostFront: Bool? = nil,
        defrostRear: Bool? = nil,
        steeringWheelHeat: Bool? = nil,
        driverSeatHeat: Int? = nil,
        passengerSeatHeat: Int? = nil,
        tpmsPsi: TPMSReadings? = nil,
        rangeMiles: Double? = nil,
        timestampMs: Int64? = nil
    ) {
        self.locked = locked
        self.doorFL = doorFL
        self.doorFR = doorFR
        self.doorRL = doorRL
        self.doorRR = doorRR
        self.trunkOpen = trunkOpen
        self.hoodOpen = hoodOpen
        self.chargePortOpen = chargePortOpen
        self.cabinTempF = cabinTempF
        self.targetTempF = targetTempF
        self.climateOn = climateOn
        self.defrostFront = defrostFront
        self.defrostRear = defrostRear
        self.steeringWheelHeat = steeringWheelHeat
        self.driverSeatHeat = driverSeatHeat
        self.passengerSeatHeat = passengerSeatHeat
        self.tpmsPsi = tpmsPsi
        self.rangeMiles = rangeMiles
        self.timestampMs = timestampMs
    }
}

public enum HeadUnitSyncError: Error, LocalizedError, Sendable {
    case invalidURL
    case badStatus(Int)
    case invalidJSON

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid head-unit URL."
        case .badStatus(let code): return "Head unit returned HTTP \(code)."
        case .invalidJSON: return "Head unit returned malformed JSON."
        }
    }
}

/// Synchronizes active ccNC / Gen5W theme metadata (`GET /api/theme`), wallpaper JPEG
/// (`GET /api/wallpaper.jpg` with `If-None-Match` ETag caching), and live native CAN
/// body state (`GET /api/body`) from the head unit over Wireless CarPlay Wi-Fi (`192.168.0.1:8765`).
@MainActor
public final class HeadUnitThemeSync: ObservableObject {
    @Published public private(set) var activeTheme: HeadUnitThemeInfo
    @Published public private(set) var wallpaperData: Data?
    @Published public private(set) var bodyState: HeadUnitBodyState?
    @Published public private(set) var lastThemeSyncAt: Date?
    @Published public private(set) var lastBodySyncAt: Date?
    @Published public private(set) var lastError: String?

    private let store: SharedVehicleStore
    private let httpPort: UInt16
    private let jsonSession: URLSession
    private let mediaSession: URLSession
    private var syncTask: Task<Void, Never>?

    public init(
        store: SharedVehicleStore = .shared,
        httpPort: UInt16 = 8765,
        jsonSession: URLSession? = nil,
        mediaSession: URLSession? = nil
    ) {
        self.store = store
        self.httpPort = httpPort

        if let jsonSession {
            self.jsonSession = jsonSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 2.0
            cfg.timeoutIntervalForResource = 4.0
            cfg.waitsForConnectivity = false
            self.jsonSession = URLSession(configuration: cfg)
        }

        if let mediaSession {
            self.mediaSession = mediaSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 5.0
            cfg.timeoutIntervalForResource = 12.0
            cfg.waitsForConnectivity = false
            self.mediaSession = URLSession(configuration: cfg)
        }

        // Hydrate from cached snapshot & wallpaper immediately for instant cold-launch rendering
        self.activeTheme = store.loadSnapshot()?.theme ?? .defaultTheme
        let cachedFile = self.activeTheme.cachedWallpaperFilename ?? SharedVehicleStore.defaultWallpaperFilename
        self.wallpaperData = store.loadWallpaperData(filename: cachedFile)
    }

    // MARK: - Periodic Polling Lifecycle

    /// Starts periodic polling of `/api/body` (~2.5s) and `/api/theme` + `/api/wallpaper.jpg` (~15s)
    /// whenever the head-unit link is reachable.
    public func start(
        hostProvider: @escaping @MainActor () -> String,
        authTokenProvider: @escaping @MainActor () -> String,
        shouldPollProvider: @escaping @MainActor () -> Bool
    ) {
        stop()
        syncTask = Task { [weak self] in
            var lastThemeFetch = Date.distantPast
            while !Task.isCancelled {
                guard let self else { break }
                if shouldPollProvider() {
                    let host = hostProvider()
                    let token = authTokenProvider()
                    let now = Date()

                    _ = try? await self.fetchBody(host: host, authToken: token)

                    if now.timeIntervalSince(lastThemeFetch) >= 15.0 {
                        lastThemeFetch = now
                        _ = try? await self.syncThemeAndWallpaper(host: host, authToken: token)
                    }
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                } else {
                    lastThemeFetch = .distantPast
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
    }

    public func stop() {
        syncTask?.cancel()
        syncTask = nil
    }

    /// Triggers an immediate one-shot sync of theme, wallpaper (ETag-cached), and body state.
    public func syncAllNow(host: String, authToken: String = "") async {
        _ = try? await syncThemeAndWallpaper(host: host, authToken: authToken)
        _ = try? await fetchBody(host: host, authToken: authToken)
    }

    // MARK: - Endpoint Fetchers

    @discardableResult
    public func syncThemeAndWallpaper(host: String, authToken: String = "") async throws -> HeadUnitThemeInfo {
        guard let url = makeURL(host: host, path: "/api/theme") else {
            throw HeadUnitSyncError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        applyAuth(to: &req, token: authToken)

        let (data, resp) = try await jsonSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HeadUnitSyncError.badStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw HeadUnitSyncError.badStatus(http.statusCode)
        }

        var theme = try Self.decodeTheme(from: data)
        if theme.hasWallpaper {
            let needsFetch = (wallpaperData == nil)
                || (theme.wallpaperHash != nil && theme.wallpaperHash != activeTheme.wallpaperHash)
                || (store.cachedWallpaperETag == nil)
            if needsFetch {
                if let filename = try? await fetchWallpaperIfModified(
                    host: host,
                    authToken: authToken,
                    expectedHash: theme.wallpaperHash
                ) {
                    theme.cachedWallpaperFilename = filename
                }
            } else if wallpaperData != nil {
                theme.cachedWallpaperFilename = SharedVehicleStore.defaultWallpaperFilename
            }
        } else {
            theme.cachedWallpaperFilename = nil
        }

        activeTheme = theme
        lastThemeSyncAt = Date()
        lastError = nil
        return theme
    }

    /// Fetches `/api/wallpaper.jpg` sending `If-None-Match` with the cached ETag / hash.
    /// Returns the cached filename inside `SharedVehicleStore` on both `200 OK` and `304 Not Modified`.
    @discardableResult
    public func fetchWallpaperIfModified(
        host: String,
        authToken: String = "",
        expectedHash: String? = nil
    ) async throws -> String? {
        guard let url = makeURL(host: host, path: "/api/wallpaper.jpg") else {
            throw HeadUnitSyncError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        applyAuth(to: &req, token: authToken)

        if let etag = store.cachedWallpaperETag ?? expectedHash, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, resp) = try await mediaSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HeadUnitSyncError.badStatus(0) }

        if http.statusCode == 304 {
            // Unchanged — ensure in-memory wallpaper is hydrated from disk
            if wallpaperData == nil {
                wallpaperData = store.loadWallpaperData(filename: SharedVehicleStore.defaultWallpaperFilename)
            }
            return wallpaperData != nil ? SharedVehicleStore.defaultWallpaperFilename : nil
        }

        guard (200...299).contains(http.statusCode), !data.isEmpty else {
            throw HeadUnitSyncError.badStatus(http.statusCode)
        }

        let newETag = http.value(forHTTPHeaderField: "ETag") ?? expectedHash
        store.saveWallpaperData(
            data,
            filename: SharedVehicleStore.defaultWallpaperFilename,
            etag: newETag,
            reloadWidgets: true
        )
        wallpaperData = data
        return SharedVehicleStore.defaultWallpaperFilename
    }

    @discardableResult
    public func fetchBody(host: String, authToken: String = "") async throws -> HeadUnitBodyState {
        guard let url = makeURL(host: host, path: "/api/body") else {
            throw HeadUnitSyncError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        applyAuth(to: &req, token: authToken)

        let (data, resp) = try await jsonSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HeadUnitSyncError.badStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw HeadUnitSyncError.badStatus(http.statusCode)
        }

        let decoded = try Self.decodeBody(from: data)
        bodyState = decoded
        lastBodySyncAt = Date()
        lastError = nil
        return decoded
    }

    // MARK: - Pure JSON Decoders (Unit-Testable)

    /// Flexibly decodes `/api/theme` JSON (supporting both snake_case and camelCase keys).
    public nonisolated static func decodeTheme(from data: Data) throws -> HeadUnitThemeInfo {
        guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HeadUnitSyncError.invalidJSON
        }
        // Support optional {"theme": {...}} wrapper
        let obj = (raw["theme"] as? [String: Any]) ?? raw

        let themeId = firstString(in: obj, keys: ["theme_id", "themeId", "id"]) ?? HeadUnitThemeInfo.defaultTheme.themeId
        let name = firstString(in: obj, keys: ["name", "theme_name", "themeName", "title"]) ?? HeadUnitThemeInfo.defaultTheme.name
        let accent = firstString(in: obj, keys: ["accent_hex", "accentHex", "accent", "primary_hex"]) ?? HeadUnitThemeInfo.defaultTheme.accentHex
        let bgHexes = firstStringArray(in: obj, keys: ["bg_hexes", "bgHexes", "background_hexes", "backgroundHexes", "gradient"])
            ?? HeadUnitThemeInfo.defaultTheme.bgHexes
        let hasWallpaper = firstBool(in: obj, keys: ["has_wallpaper", "hasWallpaper", "wallpaper"]) ?? false
        let wallpaperHash = firstString(in: obj, keys: ["wallpaper_hash", "wallpaperHash", "wallpaper_etag", "etag"])
        let cachedFilename = firstString(in: obj, keys: ["cached_wallpaper_filename", "cachedWallpaperFilename"])

        return HeadUnitThemeInfo(
            themeId: themeId,
            name: name,
            accentHex: accent,
            bgHexes: bgHexes.isEmpty ? HeadUnitThemeInfo.defaultTheme.bgHexes : bgHexes,
            hasWallpaper: hasWallpaper,
            wallpaperHash: wallpaperHash,
            cachedWallpaperFilename: cachedFilename
        )
    }

    /// Flexibly decodes `/api/body` JSON (supporting flat or nested `doors` / `climate` / `tpms` payloads
    /// and auto-converting Celsius fields to Fahrenheit if needed).
    public nonisolated static func decodeBody(from data: Data) throws -> HeadUnitBodyState {
        guard let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HeadUnitSyncError.invalidJSON
        }
        let obj = (raw["body"] as? [String: Any]) ?? raw
        let doors = obj["doors"] as? [String: Any]
        let climate = obj["climate"] as? [String: Any]
        let tpms = (obj["tpms"] as? [String: Any]) ?? (obj["tpms_psi"] as? [String: Any]) ?? (obj["tpmsPsi"] as? [String: Any])

        var state = HeadUnitBodyState()
        state.locked = firstBool(in: obj, keys: ["locked", "door_lock", "doorLock", "doors_locked"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["locked", "all_locked"]) }

        state.doorFL = firstBool(in: obj, keys: ["door_fl", "doorFL", "front_left", "frontLeft"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["fl", "front_left", "frontLeft", "driver"]) }
        state.doorFR = firstBool(in: obj, keys: ["door_fr", "doorFR", "front_right", "frontRight"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["fr", "front_right", "frontRight", "passenger"]) }
        state.doorRL = firstBool(in: obj, keys: ["door_rl", "doorRL", "rear_left", "rearLeft", "back_left"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["rl", "rear_left", "rearLeft", "back_left", "backLeft"]) }
        state.doorRR = firstBool(in: obj, keys: ["door_rr", "doorRR", "rear_right", "rearRight", "back_right"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["rr", "rear_right", "rearRight", "back_right", "backRight"]) }

        state.trunkOpen = firstBool(in: obj, keys: ["trunk_open", "trunkOpen", "trunk"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["trunk", "trunk_open", "trunkOpen"]) }
        state.hoodOpen = firstBool(in: obj, keys: ["hood_open", "hoodOpen", "hood", "frunk_open"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["hood", "hood_open", "hoodOpen", "frunk"]) }
        state.chargePortOpen = firstBool(in: obj, keys: ["charge_port_open", "chargePortOpen", "charge_door_open"])
            ?? doors.flatMap { firstBool(in: $0, keys: ["charge_port", "chargePort"]) }

        // Climate (supports Fahrenheit or Celsius auto-conversion)
        if let f = firstDouble(in: obj, keys: ["cabin_temp_f", "cabinTempF"])
            ?? climate.flatMap({ firstDouble(in: $0, keys: ["cabin_temp_f", "cabinTempF", "inside_f"]) }) {
            state.cabinTempF = round1(f)
        } else if let c = firstDouble(in: obj, keys: ["cabin_temp_c", "cabinTempC"])
            ?? climate.flatMap({ firstDouble(in: $0, keys: ["cabin_temp_c", "cabinTempC", "inside_c"]) }) {
            state.cabinTempF = round1(c * 9.0 / 5.0 + 32.0)
        }

        if let tf = firstDouble(in: obj, keys: ["target_temp_f", "targetTempF"])
            ?? climate.flatMap({ firstDouble(in: $0, keys: ["target_temp_f", "targetTempF", "set_f"]) }) {
            state.targetTempF = round1(tf)
        } else if let tc = firstDouble(in: obj, keys: ["target_temp_c", "targetTempC"])
            ?? climate.flatMap({ firstDouble(in: $0, keys: ["target_temp_c", "targetTempC", "set_c"]) }) {
            state.targetTempF = round1(tc * 9.0 / 5.0 + 32.0)
        }

        state.climateOn = firstBool(in: obj, keys: ["climate_on", "climateOn", "hvac_on"])
            ?? climate.flatMap { firstBool(in: $0, keys: ["on", "active", "climate_on", "climateOn"]) }
        state.defrostFront = firstBool(in: obj, keys: ["defrost_front", "defrostFront"])
            ?? climate.flatMap { firstBool(in: $0, keys: ["defrost_front", "defrostFront", "front_defrost"]) }
        state.defrostRear = firstBool(in: obj, keys: ["defrost_rear", "defrostRear"])
            ?? climate.flatMap { firstBool(in: $0, keys: ["defrost_rear", "defrostRear", "rear_defrost"]) }
        state.steeringWheelHeat = firstBool(in: obj, keys: ["steering_wheel_heat", "steeringWheelHeat", "wheel_heat"])
            ?? climate.flatMap { firstBool(in: $0, keys: ["steering_wheel_heat", "steeringWheelHeat", "wheel_heat"]) }

        if let dSeat = firstInt(in: obj, keys: ["driver_seat_heat", "driverSeatHeat"])
            ?? climate.flatMap({ firstInt(in: $0, keys: ["driver_seat_heat", "driverSeatHeat"]) }) {
            state.driverSeatHeat = VehicleSnapshot.clampSeatLevel(dSeat)
        }
        if let pSeat = firstInt(in: obj, keys: ["passenger_seat_heat", "passengerSeatHeat"])
            ?? climate.flatMap({ firstInt(in: $0, keys: ["passenger_seat_heat", "passengerSeatHeat"]) }) {
            state.passengerSeatHeat = VehicleSnapshot.clampSeatLevel(pSeat)
        }

        // TPMS
        let fl = tpms.flatMap { firstDouble(in: $0, keys: ["fl", "front_left", "frontLeft"]) }
            ?? firstDouble(in: obj, keys: ["tpms_fl", "tpmsFL"])
        let fr = tpms.flatMap { firstDouble(in: $0, keys: ["fr", "front_right", "frontRight"]) }
            ?? firstDouble(in: obj, keys: ["tpms_fr", "tpmsFR"])
        let rl = tpms.flatMap { firstDouble(in: $0, keys: ["rl", "rear_left", "rearLeft"]) }
            ?? firstDouble(in: obj, keys: ["tpms_rl", "tpmsRL"])
        let rr = tpms.flatMap { firstDouble(in: $0, keys: ["rr", "rear_right", "rearRight"]) }
            ?? firstDouble(in: obj, keys: ["tpms_rr", "tpmsRR"])
        let readings = TPMSReadings(fl: fl, fr: fr, rl: rl, rr: rr)
        if readings.hasAnyReading {
            state.tpmsPsi = readings
        }

        if let mi = firstDouble(in: obj, keys: ["range_miles", "rangeMiles", "ev_range_mi"]) {
            state.rangeMiles = round1(mi)
        } else if let km = firstDouble(in: obj, keys: ["range_km", "rangeKm", "ev_range_km"]) {
            state.rangeMiles = round1(km * 0.621371)
        }

        state.timestampMs = firstInt64(in: obj, keys: ["timestamp_ms", "timestampMs", "ts_ms"])
            ?? Int64(Date().timeIntervalSince1970 * 1000.0)

        return state
    }

    // MARK: - Private Helpers

    private func makeURL(host: String, path: String) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = trimmed
        comps.port = Int(httpPort)
        comps.path = path
        return comps.url
    }

    private func applyAuth(to req: inout URLRequest, token: String) {
        if !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-OBD-Token")
        }
    }

    private nonisolated static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let str = dict[key] as? String, !str.isEmpty {
                return str
            }
        }
        return nil
    }

    private nonisolated static func firstStringArray(in dict: [String: Any], keys: [String]) -> [String]? {
        for key in keys {
            if let arr = dict[key] as? [String] {
                return arr
            }
        }
        return nil
    }

    private nonisolated static func firstBool(in dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let b = val as? Bool { return b }
            if let n = val as? NSNumber { return n.intValue != 0 }
            if let s = val as? String {
                switch s.lowercased() {
                case "true", "1", "yes", "on", "open": return true
                case "false", "0", "no", "off", "closed": return false
                default: break
                }
            }
        }
        return nil
    }

    private nonisolated static func firstDouble(in dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let d = val as? Double { return d }
            if let n = val as? NSNumber { return n.doubleValue }
            if let s = val as? String, let d = Double(s) { return d }
        }
        return nil
    }

    private nonisolated static func firstInt(in dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let i = val as? Int { return i }
            if let n = val as? NSNumber { return n.intValue }
            if let s = val as? String, let i = Int(s) { return i }
        }
        return nil
    }

    private nonisolated static func firstInt64(in dict: [String: Any], keys: [String]) -> Int64? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let i = val as? Int64 { return i }
            if let i = val as? Int { return Int64(i) }
            if let n = val as? NSNumber { return n.int64Value }
            if let s = val as? String, let i = Int64(s) { return i }
        }
        return nil
    }

    private nonisolated static func round1(_ v: Double) -> Double { (v * 10.0).rounded() / 10.0 }
}
