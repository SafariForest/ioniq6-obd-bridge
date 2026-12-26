import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Shared persistence container bridging the main iPhone Duo app, AppIntents, and Clear-Glass Widgets.
///
/// Uses App Group `group.com.ioniq6.obdbridge` when signed with an App Group entitlement, and
/// gracefully falls back to `UserDefaults.standard` + `Application Support/Ioniq6OBDBridgeShared`
/// when sideloaded via SideStore / LiveContainer with a free personal Apple ID.
public final class SharedVehicleStore: @unchecked Sendable {
    public static let appGroupID = "group.com.ioniq6.obdbridge"
    public static let defaultWallpaperFilename = "ccnc_wallpaper.jpg"

    public static let shared = SharedVehicleStore()

    private enum Keys {
        static let snapshotData = "dev.ioniq6.shared.vehicleSnapshot.v1"
        static let wallpaperETag = "dev.ioniq6.shared.wallpaperETag.v1"
        static let preconditioningMode = "dev.ioniq6.shared.preconditioningMode.v1"
        static let chargingSessionsData = "dev.ioniq6.shared.chargingSessions.v1"
        static let activeChargingSessionData = "dev.ioniq6.shared.activeChargingSession.v1"
    }

    private enum Files {
        static let snapshot = "vehicle_snapshot.json"
        static let chargingSessions = "charging_sessions.json"
        static let activeChargingSession = "active_charging_session.json"
    }

    public let isUsingAppGroup: Bool
    public let baseDirectoryURL: URL

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var lastWidgetReloadDate: Date = .distantPast

    public init(
        appGroupID: String = SharedVehicleStore.appGroupID,
        fileManager: FileManager = .default,
        customBaseDirectory: URL? = nil,
        customUserDefaults: UserDefaults? = nil
    ) {
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()

        if let customDir = customBaseDirectory {
            self.baseDirectoryURL = customDir
            self.defaults = customUserDefaults ?? .standard
            self.isUsingAppGroup = false
            try? fileManager.createDirectory(at: customDir, withIntermediateDirectories: true)
            return
        }

        if let groupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            let sharedDir = groupURL.appendingPathComponent("SharedVehicleData", isDirectory: true)
            do {
                try fileManager.createDirectory(at: sharedDir, withIntermediateDirectories: true)
                self.baseDirectoryURL = sharedDir
                self.defaults = customUserDefaults ?? UserDefaults(suiteName: appGroupID) ?? .standard
                self.isUsingAppGroup = true
                return
            } catch {
                // Fall through to sandbox fallback if group container is not writable (sideloading).
            }
        }

        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let fallbackDir = appSupport.appendingPathComponent("Ioniq6OBDBridgeShared", isDirectory: true)
        try? fileManager.createDirectory(at: fallbackDir, withIntermediateDirectories: true)
        self.baseDirectoryURL = fallbackDir
        self.defaults = customUserDefaults ?? .standard
        self.isUsingAppGroup = false
    }

    // MARK: - Vehicle Snapshot

    public func saveSnapshot(_ snapshot: VehicleSnapshot, reloadWidgets: Bool = true, forceWidgetReload: Bool = false) {
        lock.lock()
        let encoded = try? encoder.encode(snapshot)
        if let data = encoded {
            let fileURL = baseDirectoryURL.appendingPathComponent(Files.snapshot)
            try? data.write(to: fileURL, options: [.atomic])
            defaults.set(data, forKey: Keys.snapshotData)
        }
        lock.unlock()

        if reloadWidgets {
            notifyWidgets(force: forceWidgetReload)
        }
    }

    public func loadSnapshot() -> VehicleSnapshot? {
        lock.lock()
        defer { lock.unlock() }

        let fileURL = baseDirectoryURL.appendingPathComponent(Files.snapshot)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode(VehicleSnapshot.self, from: data) {
            return decoded
        }
        if let data = defaults.data(forKey: Keys.snapshotData),
           let decoded = try? decoder.decode(VehicleSnapshot.self, from: data) {
            return decoded
        }
        return nil
    }

    // MARK: - Preconditioning Preference

    public func loadPreconditioningMode() -> PreconditioningMode {
        lock.lock()
        defer { lock.unlock() }
        if let raw = defaults.string(forKey: Keys.preconditioningMode),
           let mode = PreconditioningMode(rawValue: raw) {
            return mode
        }
        return .smart
    }

    public func savePreconditioningMode(_ mode: PreconditioningMode) {
        lock.lock()
        defaults.set(mode.rawValue, forKey: Keys.preconditioningMode)
        lock.unlock()
    }

    // MARK: - Charging Curve Sessions

    public func saveChargingSessions(_ sessions: [ChargingSession]) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? encoder.encode(sessions) else { return }
        let fileURL = baseDirectoryURL.appendingPathComponent(Files.chargingSessions)
        try? data.write(to: fileURL, options: [.atomic])
        defaults.set(data, forKey: Keys.chargingSessionsData)
    }

    public func loadChargingSessions() -> [ChargingSession] {
        lock.lock()
        defer { lock.unlock() }
        let fileURL = baseDirectoryURL.appendingPathComponent(Files.chargingSessions)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode([ChargingSession].self, from: data) {
            return decoded
        }
        if let data = defaults.data(forKey: Keys.chargingSessionsData),
           let decoded = try? decoder.decode([ChargingSession].self, from: data) {
            return decoded
        }
        return []
    }

    public func saveActiveChargingSession(_ session: ChargingSession?) {
        lock.lock()
        defer { lock.unlock() }
        let fileURL = baseDirectoryURL.appendingPathComponent(Files.activeChargingSession)
        guard let session else {
            try? fileManager.removeItem(at: fileURL)
            defaults.removeObject(forKey: Keys.activeChargingSessionData)
            return
        }
        guard let data = try? encoder.encode(session) else { return }
        try? data.write(to: fileURL, options: [.atomic])
        defaults.set(data, forKey: Keys.activeChargingSessionData)
    }

    public func loadActiveChargingSession() -> ChargingSession? {
        lock.lock()
        defer { lock.unlock() }
        let fileURL = baseDirectoryURL.appendingPathComponent(Files.activeChargingSession)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode(ChargingSession.self, from: data) {
            return decoded
        }
        if let data = defaults.data(forKey: Keys.activeChargingSessionData),
           let decoded = try? decoder.decode(ChargingSession.self, from: data) {
            return decoded
        }
        return nil
    }

    // MARK: - Synced ccNC Wallpaper

    public func wallpaperURL(filename: String = SharedVehicleStore.defaultWallpaperFilename) -> URL {
        let safeName = (filename as NSString).lastPathComponent
        return baseDirectoryURL.appendingPathComponent(safeName.isEmpty ? Self.defaultWallpaperFilename : safeName)
    }

    @discardableResult
    public func saveWallpaperData(
        _ data: Data,
        filename: String = SharedVehicleStore.defaultWallpaperFilename,
        etag: String? = nil,
        reloadWidgets: Bool = true
    ) -> URL {
        lock.lock()
        let url = wallpaperURL(filename: filename)
        try? data.write(to: url, options: [.atomic])
        if let etag {
            defaults.set(etag, forKey: Keys.wallpaperETag)
        }
        lock.unlock()

        if reloadWidgets {
            notifyWidgets(force: true)
        }
        return url
    }

    public func loadWallpaperData(filename: String = SharedVehicleStore.defaultWallpaperFilename) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        let url = wallpaperURL(filename: filename)
        return try? Data(contentsOf: url)
    }

    public var cachedWallpaperETag: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return defaults.string(forKey: Keys.wallpaperETag)
        }
        set {
            lock.lock()
            if let newValue {
                defaults.set(newValue, forKey: Keys.wallpaperETag)
            } else {
                defaults.removeObject(forKey: Keys.wallpaperETag)
            }
            lock.unlock()
        }
    }

    public func clearWallpaperCache(filename: String = SharedVehicleStore.defaultWallpaperFilename) {
        lock.lock()
        let url = wallpaperURL(filename: filename)
        try? fileManager.removeItem(at: url)
        defaults.removeObject(forKey: Keys.wallpaperETag)
        lock.unlock()
    }

    // MARK: - WidgetKit Timeline Reload

    /// Throttles WidgetKit timeline reloads (minimum 5s spacing unless `force == true`)
    /// so high-frequency OBD updates never burn iOS's daily WidgetKit refresh budget.
    public func notifyWidgets(force: Bool = false, minIntervalSeconds: TimeInterval = 5.0) {
        lock.lock()
        let now = Date()
        if !force && now.timeIntervalSince(lastWidgetReloadDate) < minIntervalSeconds {
            lock.unlock()
            return
        }
        lastWidgetReloadDate = now
        lock.unlock()

        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
