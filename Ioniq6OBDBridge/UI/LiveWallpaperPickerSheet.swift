import Combine
import SwiftUI
import UIKit

// MARK: - ccNC Live Wallpapers Catalog (20 Modes + Static)

public enum LiveWallpaperCategory: String, CaseIterable, Identifiable, Sendable {
    case ambient = "ambient"
    case reactive = "reactive"
    case staticMode = "static"

    public var id: String { rawValue }

    public var segmentTitle: String {
        switch self {
        case .ambient: return "10 Ambient"
        case .reactive: return "10 Reactive"
        case .staticMode: return "Static"
        }
    }

    public var badgeLabel: String {
        switch self {
        case .ambient: return "AMBIENT VIDEO"
        case .reactive: return "AUDIO REACTIVE"
        case .staticMode: return "STATIC STILL"
        }
    }

    public var iconName: String {
        switch self {
        case .ambient: return "film.fill"
        case .reactive: return "waveform.path.ecg"
        case .staticMode: return "photo.fill"
        }
    }
}

public struct LiveWallpaperMode: Identifiable, Equatable, Hashable, Sendable {
    /// Exact canonical `modeId` sent over `GET/POST /api/wallpaper/live`.
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: LiveWallpaperCategory
    public let symbolName: String
    public let primaryHex: String
    public let secondaryHex: String
    public let indexBadge: String

    public var primaryColor: Color {
        Color(hex: primaryHex, fallback: DuoGlassPalette.iceCyan)
    }

    public var secondaryColor: Color {
        Color(hex: secondaryHex, fallback: DuoGlassPalette.velvetCrimson)
    }

    /// Bare `.mp4` filename when `id` has the `"video:"` prefix.
    public var ambientFilename: String? {
        guard id.hasPrefix("video:") else { return nil }
        return String(id.dropFirst("video:".count))
    }
}

public enum LiveWallpaperCatalog {
    public static let staticMode = LiveWallpaperMode(
        id: "static",
        title: "Static Wallpaper",
        subtitle: "1920×720 ccNC Hub still image",
        category: .staticMode,
        symbolName: "photo.fill",
        primaryHex: "#C81E2B",
        secondaryHex: "#38BDF8",
        indexBadge: "STILL"
    )

    public static let ambientModes: [LiveWallpaperMode] = [
        LiveWallpaperMode(
            id: "video:01_northern_aurora_drift.mp4",
            title: "Northern Aurora",
            subtitle: "Borealis ribbon drift",
            category: .ambient,
            symbolName: "sparkles",
            primaryHex: "#22D3EE",
            secondaryHex: "#10B981",
            indexBadge: "01"
        ),
        LiveWallpaperMode(
            id: "video:02_pacific_bioluminescence.mp4",
            title: "Pacific Bioluminescence",
            subtitle: "Luminous ocean tide",
            category: .ambient,
            symbolName: "water.waves",
            primaryHex: "#06B6D4",
            secondaryHex: "#1D4ED8",
            indexBadge: "02"
        ),
        LiveWallpaperMode(
            id: "video:03_tokyo_rain_bokeh.mp4",
            title: "Tokyo Rain Bokeh",
            subtitle: "Neon midnight glass",
            category: .ambient,
            symbolName: "cloud.rain.fill",
            primaryHex: "#EC4899",
            secondaryHex: "#6366F1",
            indexBadge: "03"
        ),
        LiveWallpaperMode(
            id: "video:04_deep_nebula_parallax.mp4",
            title: "Deep Nebula",
            subtitle: "Cosmic dust parallax",
            category: .ambient,
            symbolName: "moon.stars.fill",
            primaryHex: "#818CF8",
            secondaryHex: "#C026D3",
            indexBadge: "04"
        ),
        LiveWallpaperMode(
            id: "video:05_velvet_liquid_mercury.mp4",
            title: "Liquid Mercury",
            subtitle: "Chrome silk ripples",
            category: .ambient,
            symbolName: "drop.fill",
            primaryHex: "#E2E8F0",
            secondaryHex: "#64748B",
            indexBadge: "05"
        ),
        LiveWallpaperMode(
            id: "video:06_obsidian_ember_forge.mp4",
            title: "Obsidian Ember",
            subtitle: "Molten velvet sparks",
            category: .ambient,
            symbolName: "flame.fill",
            primaryHex: "#EF4444",
            secondaryHex: "#F59E0B",
            indexBadge: "06"
        ),
        LiveWallpaperMode(
            id: "video:07_topographic_contour_wave.mp4",
            title: "Topo Contour",
            subtitle: "Elevation wave lines",
            category: .ambient,
            symbolName: "map.fill",
            primaryHex: "#34D399",
            secondaryHex: "#0F766E",
            indexBadge: "07"
        ),
        LiveWallpaperMode(
            id: "video:08_sapphire_caustic_glass.mp4",
            title: "Sapphire Caustics",
            subtitle: "Refracted prism light",
            category: .ambient,
            symbolName: "diamond.fill",
            primaryHex: "#38BDF8",
            secondaryHex: "#2563EB",
            indexBadge: "08"
        ),
        LiveWallpaperMode(
            id: "video:09_desert_twilight_dunes.mp4",
            title: "Desert Dunes",
            subtitle: "Warm horizon dusk",
            category: .ambient,
            symbolName: "sun.horizon.fill",
            primaryHex: "#F59E0B",
            secondaryHex: "#E11D48",
            indexBadge: "09"
        ),
        LiveWallpaperMode(
            id: "video:10_alpine_midnight_snowfall.mp4",
            title: "Alpine Snowfall",
            subtitle: "Silent arctic drift",
            category: .ambient,
            symbolName: "snowflake",
            primaryHex: "#BAE6FD",
            secondaryHex: "#38BDF8",
            indexBadge: "10"
        )
    ]

    public static let reactiveModes: [LiveWallpaperMode] = [
        LiveWallpaperMode(
            id: "reactive_silk",
            title: "Fluid Silk",
            subtitle: "Synesthesia silk waves",
            category: .reactive,
            symbolName: "wind",
            primaryHex: "#38BDF8",
            secondaryHex: "#A855F7",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_horizon",
            title: "Horizon Pulse",
            subtitle: "Sub-bass horizon glow",
            category: .reactive,
            symbolName: "waveform.path.ecg",
            primaryHex: "#10B981",
            secondaryHex: "#06B6D4",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_rings",
            title: "Prism Rings",
            subtitle: "Harmonic spectral halos",
            category: .reactive,
            symbolName: "circle.circle.fill",
            primaryHex: "#E879F9",
            secondaryHex: "#38BDF8",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_aurora",
            title: "EQ Aurora",
            subtitle: "Multi-band sky curtains",
            category: .reactive,
            symbolName: "waveform",
            primaryHex: "#34D399",
            secondaryHex: "#6366F1",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_halo",
            title: "Obsidian Halo",
            subtitle: "Velvet eclipse pulse",
            category: .reactive,
            symbolName: "sun.max.fill",
            primaryHex: "#E11D48",
            secondaryHex: "#FB923C",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_ferrofluid",
            title: "Ferrofluid",
            subtitle: "Magnetic liquid spikes",
            category: .reactive,
            symbolName: "aqi.medium",
            primaryHex: "#CBD5E1",
            secondaryHex: "#3B82F6",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_warp",
            title: "Starburst Warp",
            subtitle: "Beat-synced hyperdrive",
            category: .reactive,
            symbolName: "rays",
            primaryHex: "#FACC15",
            secondaryHex: "#EC4899",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_beams",
            title: "Stage Beams",
            subtitle: "Volumetric concert rays",
            category: .reactive,
            symbolName: "bolt.fill",
            primaryHex: "#22D3EE",
            secondaryHex: "#6366F1",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_ribbons",
            title: "Wave Ribbons",
            subtitle: "Layered frequency trails",
            category: .reactive,
            symbolName: "waveform.path",
            primaryHex: "#FB7185",
            secondaryHex: "#8B5CF6",
            indexBadge: "LIVE"
        ),
        LiveWallpaperMode(
            id: "reactive_caustics",
            title: "Crystal Caustics",
            subtitle: "Shimmering audio lattice",
            category: .reactive,
            symbolName: "sparkle",
            primaryHex: "#7DD3FC",
            secondaryHex: "#14B8A6",
            indexBadge: "LIVE"
        )
    ]

    public static let allModes: [LiveWallpaperMode] = ambientModes + reactiveModes + [staticMode]

    public static func mode(for id: String) -> LiveWallpaperMode {
        if let found = allModes.first(where: { $0.id == id }) {
            return found
        }
        return staticMode
    }

    public static func modes(for category: LiveWallpaperCategory) -> [LiveWallpaperMode] {
        switch category {
        case .ambient: return ambientModes
        case .reactive: return reactiveModes
        case .staticMode: return [staticMode]
        }
    }
}

// MARK: - Live Wallpaper Network & State Store (`GET/POST /api/wallpaper/live`)

@MainActor
public final class LiveWallpaperStore: ObservableObject {
    public static let shared = LiveWallpaperStore()

    private static let persistedModeKey = "dev.ioniq6.obdbridge.liveWallpaperMode"

    @Published public private(set) var activeModeId: String
    @Published public private(set) var isHeadUnitConnected: Bool = false
    @Published public private(set) var isRefreshing: Bool = false
    @Published public private(set) var pendingModeId: String? = nil
    @Published public private(set) var lastRTTMs: Int? = nil
    @Published public private(set) var lastSyncDate: Date? = nil
    @Published public private(set) var reportedAmbientFiles: Set<String> = []
    @Published public private(set) var reportedReactiveModes: Set<String> = []

    private let httpPort: UInt16
    private let session: URLSession

    public init(httpPort: UInt16 = 8765) {
        self.httpPort = httpPort
        let saved = UserDefaults.standard.string(forKey: Self.persistedModeKey) ?? LiveWallpaperCatalog.staticMode.id
        self.activeModeId = LiveWallpaperCatalog.mode(for: saved).id

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.8
        cfg.timeoutIntervalForResource = 3.0
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    public var activeMode: LiveWallpaperMode {
        LiveWallpaperCatalog.mode(for: activeModeId)
    }

    /// Queries `GET http://<host>:8765/api/wallpaper/live` to sync the active mode and available assets.
    @discardableResult
    public func refresh(from hu: HeadUnitClient) async -> Bool {
        guard !isRefreshing else { return isHeadUnitConnected }
        isRefreshing = true
        defer { isRefreshing = false }

        let host = resolvedHost(from: hu)
        guard let url = makeURL(host: host, path: "/api/wallpaper/live") else {
            isHeadUnitConnected = false
            return false
        }

        var req = URLRequest(url: url, timeoutInterval: 1.8)
        req.httpMethod = "GET"
        applyAuthHeaders(&req, token: hu.authToken)

        let started = Date()
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                isHeadUnitConnected = false
                return false
            }
            lastRTTMs = Int(Date().timeIntervalSince(started) * 1000.0)
            lastSyncDate = Date()
            isHeadUnitConnected = true
            parseServerResponse(data)
            return true
        } catch {
            isHeadUnitConnected = false
            return false
        }
    }

    /// Sends `POST http://<host>:8765/api/wallpaper/live` with `{ "mode": "<modeId>" }`.
    /// Gracefully falls back to local offline preview feedback when away from Wireless CarPlay Wi-Fi.
    public func selectMode(_ mode: LiveWallpaperMode, hu: HeadUnitClient) async -> (ok: Bool, isOfflineDemo: Bool, message: String) {
        pendingModeId = mode.id
        defer { pendingModeId = nil }

        let host = resolvedHost(from: hu)
        guard let url = makeURL(host: host, path: "/api/wallpaper/live") else {
            persistLocalMode(mode.id)
            isHeadUnitConnected = false
            return (false, true, "Invalid head-unit IP · Previewing \(mode.title) locally")
        }

        let payload: [String: Any] = ["mode": mode.id]
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            return (false, false, "Failed to encode live wallpaper request")
        }

        var req = URLRequest(url: url, timeoutInterval: 2.2)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyAuthHeaders(&req, token: hu.authToken)
        req.httpBody = body

        let started = Date()
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                isHeadUnitConnected = false
                persistLocalMode(mode.id)
                return (false, true, "Offline Demo: \(mode.title) · Connect to CarPlay Wi-Fi to switch on ccNC")
            }
            if (200...299).contains(http.statusCode) {
                lastRTTMs = Int(Date().timeIntervalSince(started) * 1000.0)
                lastSyncDate = Date()
                isHeadUnitConnected = true
                persistLocalMode(mode.id)
                parseServerResponse(data)
                return (true, false, "ccNC Live Wallpaper → \(mode.title)")
            } else {
                isHeadUnitConnected = false
                return (false, false, "Head unit returned HTTP \(http.statusCode) switching to \(mode.title)")
            }
        } catch {
            isHeadUnitConnected = false
            persistLocalMode(mode.id)
            return (false, true, "Offline Demo: \(mode.title) · Connect to CarPlay Wi-Fi to switch on ccNC")
        }
    }

    // MARK: - Private Helpers

    private func resolvedHost(from hu: HeadUnitClient) -> String {
        let manual = hu.manualOverrideIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = manual.isEmpty ? hu.endpointIP.trimmingCharacters(in: .whitespacesAndNewlines) : manual
        return candidate.isEmpty ? "192.168.0.1" : candidate
    }

    private func makeURL(host: String, path: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = host
        comps.port = Int(httpPort)
        comps.path = path
        return comps.url
    }

    private func applyAuthHeaders(_ req: inout URLRequest, token rawToken: String) {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "X-OBD-Token")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    private func persistLocalMode(_ modeId: String) {
        activeModeId = modeId
        UserDefaults.standard.set(modeId, forKey: Self.persistedModeKey)
    }

    private func parseServerResponse(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let rawMode = obj["mode"] as? String {
            let trimmed = rawMode.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                persistLocalMode(trimmed)
            }
        }
        if let files = (obj["ambientFiles"] as? [String]) ?? (obj["ambient_files"] as? [String]) {
            reportedAmbientFiles = Set(files.map { file in
                file.hasPrefix("video:") ? String(file.dropFirst("video:".count)) : file
            })
        }
        if let modes = (obj["reactiveModes"] as? [String]) ?? (obj["reactive_modes"] as? [String]) {
            reportedReactiveModes = Set(modes)
        }
    }
}

// MARK: - Design #7 Liquid Glass ccNC Live Wallpapers Picker Sheet

@MainActor
struct LiveWallpaperPickerSheet: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var store: LiveWallpaperStore
    let onToast: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Namespace private var filterNS

    @State private var selectedCategory: LiveWallpaperCategory = .ambient
    @State private var localToastText: String? = nil
    @State private var localToastWarning: Bool = false
    @State private var localToastTask: Task<Void, Never>? = nil

    @MainActor
    init(
        coordinator: BridgeCoordinator,
        store: LiveWallpaperStore? = nil,
        onToast: @escaping (String, Bool) -> Void
    ) {
        self.coordinator = coordinator
        self.store = store ?? .shared
        self.onToast = onToast
    }

    private var activeMode: LiveWallpaperMode {
        store.activeMode
    }

    private var accentColor: Color {
        Color(hex: coordinator.themeSync.activeTheme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    var body: some View {
        ZStack {
            backgroundBackdrop

            VStack(spacing: 12) {
                topHeaderBar
                nowActiveHeroStrip
                categorySegmentBar

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        if selectedCategory == .staticMode {
                            staticModeFeatureCard
                        } else {
                            modeGrid(for: selectedCategory)
                        }
                    }
                    .padding(.bottom, 22)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            // Floating inline confirmation toast inside the sheet
            VStack {
                Spacer()
                if let toastText = localToastText {
                    HStack(spacing: 8) {
                        Image(systemName: localToastWarning ? "wifi.slash" : "checkmark.circle.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(localToastWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald)
                        Text(toastText)
                            .font(.system(size: 12.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .liquidGlassCard(
                        cornerRadius: 20,
                        tint: localToastWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald,
                        tintOpacity: 0.16,
                        highlightBorder: localToastWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald
                    )
                    .padding(.horizontal, 18)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: localToastText)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            selectedCategory = activeMode.category
            Task {
                let connected = await store.refresh(from: coordinator.hu)
                if connected {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.84)) {
                        selectedCategory = store.activeMode.category
                    }
                }
            }
        }
    }

    // MARK: - Obsidian Liquid Glass Backdrop

    private var backgroundBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "#050912"), Color(hex: "#0B1325"), Color(hex: "#050811")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    activeMode.primaryColor.opacity(0.18),
                    activeMode.secondaryColor.opacity(0.10),
                    Color.clear
                ],
                center: UnitPoint(x: 0.25, y: 0.14),
                startRadius: 20,
                endRadius: 460
            )
            .blendMode(.screen)
            .animation(.easeInOut(duration: 0.45), value: activeMode.id)
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [activeMode.primaryColor.opacity(0.32), activeMode.secondaryColor.opacity(0.22)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(activeMode.primaryColor.opacity(0.60), lineWidth: 0.85)
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(activeMode.primaryColor)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("ccNC Live Wallpapers")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("20 MODES · 1920×720 GEN5W")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Live Sync Indicator Pill (tap to re-probe GET /api/wallpaper/live)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task {
                    let ok = await store.refresh(from: coordinator.hu)
                    if ok {
                        let rtt = store.lastRTTMs.map { " (\($0) ms)" } ?? ""
                        presentToast("Synced ccNC Live Wallpaper · \(store.activeMode.title)\(rtt)", isWarning: false)
                    } else {
                        presentToast("Offline Demo · Connect to CarPlay Wi-Fi for live sync", isWarning: true)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if store.isRefreshing {
                        ProgressView().scaleEffect(0.65).tint(.white)
                    } else {
                        Circle()
                            .fill(store.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                            .frame(width: 7, height: 7)
                            .shadow(
                                color: (store.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.8),
                                radius: 4
                            )
                    }
                    Text(syncBadgeText)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    Capsule().fill((store.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.14))
                )
                .overlay(
                    Capsule().strokeBorder((store.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.45), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dismiss()
            } label: {
                Text("Done")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
        }
    }

    private var syncBadgeText: String {
        if store.isRefreshing { return "Syncing" }
        if store.isHeadUnitConnected {
            if let rtt = store.lastRTTMs {
                return "Live · \(rtt)ms"
            }
            return "Live Synced"
        }
        return "Offline Demo"
    }

    // MARK: - Active Mode Hero Preview Strip

    private var nowActiveHeroStrip: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [activeMode.primaryColor, activeMode.secondaryColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 42, height: 42)
                    .shadow(color: activeMode.primaryColor.opacity(0.45), radius: 8, y: 2)
                Image(systemName: activeMode.symbolName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(store.isHeadUnitConnected ? "ACTIVE ON CCNC" : "DEMO SELECTION")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(1.1)
                        .foregroundStyle(activeMode.primaryColor)
                    Text("·")
                        .foregroundStyle(.white.opacity(0.35))
                    Text(activeMode.category.badgeLabel)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Text(activeMode.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(activeMode.subtitle)
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if activeMode.id != LiveWallpaperCatalog.staticMode.id {
                Button {
                    triggerModeSelection(LiveWallpaperCatalog.staticMode)
                } label: {
                    Text("Static")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .disabled(store.pendingModeId != nil)
            }
        }
        .padding(13)
        .liquidGlassCard(
            cornerRadius: 20,
            tint: activeMode.primaryColor,
            tintOpacity: 0.085,
            highlightBorder: activeMode.primaryColor
        )
    }

    // MARK: - Segmented Filter: 10 Ambient · 10 Reactive · Static

    private var categorySegmentBar: some View {
        HStack(spacing: 6) {
            ForEach(LiveWallpaperCategory.allCases) { category in
                let isSelected = (selectedCategory == category)
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        selectedCategory = category
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: category.iconName)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(category.segmentTitle)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                    }
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        ZStack {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [accentColor.opacity(0.32), DuoGlassPalette.velvetCrimson.opacity(0.24)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(accentColor.opacity(0.62), lineWidth: 0.85)
                                    )
                                    .matchedGeometryEffect(id: "live_wp_segment", in: filterNS)
                            }
                        }
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
        )
    }

    // MARK: - 2-Column Liquid Glass Mode Pills Grid

    private func modeGrid(for category: LiveWallpaperCategory) -> some View {
        let modes = LiveWallpaperCatalog.modes(for: category)
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(category == .ambient ? "CINEMATIC AMBIENT LOOPS (1920×720)" : "REAL-TIME SYNESTHESIA SHADERS")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(0.54))
                Spacer()
                Text("\(modes.count) Modes")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(accentColor.opacity(0.88))
            }
            .padding(.horizontal, 2)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(modes) { mode in
                    modePillCard(mode)
                }
            }
        }
    }

    private func modePillCard(_ mode: LiveWallpaperMode) -> some View {
        let isActive = (store.activeModeId == mode.id)
        let isPending = (store.pendingModeId == mode.id)
        let isMissingOnHU: Bool = {
            guard store.isHeadUnitConnected,
                  mode.category == .ambient,
                  !store.reportedAmbientFiles.isEmpty,
                  let fname = mode.ambientFilename else {
                return false
            }
            return !store.reportedAmbientFiles.contains(fname)
        }()

        return Button {
            triggerModeSelection(mode)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    // Custom dual-tone accent swatch + SF Symbol
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [mode.primaryColor, mode.secondaryColor],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 34, height: 34)
                            .shadow(color: mode.primaryColor.opacity(isActive ? 0.55 : 0.25), radius: 6, y: 2)
                        Image(systemName: mode.symbolName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    Spacer(minLength: 4)

                    // Status indicator: Spinner / Active Checkmark / Index Badge
                    if isPending {
                        ProgressView()
                            .scaleEffect(0.72)
                            .tint(.white)
                    } else if isActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(mode.primaryColor)
                            .shadow(color: mode.primaryColor.opacity(0.6), radius: 4)
                    } else {
                        Text(mode.indexBadge)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(mode.primaryColor.opacity(0.92))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(mode.primaryColor.opacity(0.14), in: Capsule())
                            .overlay(Capsule().strokeBorder(mode.primaryColor.opacity(0.32), lineWidth: 0.6))
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.80)

                    Text(isMissingOnHU ? "Not on HU storage" : mode.subtitle)
                        .font(.system(size: 10.5, weight: .regular, design: .rounded))
                        .foregroundStyle(isMissingOnHU ? DuoGlassPalette.amber : .white.opacity(0.58))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }

                // Subtle dual-color swatch bar along the bottom edge of each pill
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                mode.primaryColor.opacity(isActive ? 0.95 : 0.45),
                                mode.secondaryColor.opacity(isActive ? 0.85 : 0.25)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: isActive ? 3.5 : 2.5)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(
                cornerRadius: 18,
                tint: isActive ? mode.primaryColor : .white,
                tintOpacity: isActive ? 0.14 : 0.045,
                highlightBorder: isActive ? mode.primaryColor : nil
            )
        }
        .buttonStyle(.plain)
        .disabled(store.pendingModeId != nil)
    }

    // MARK: - Static Wallpaper Feature Card

    private var staticModeFeatureCard: some View {
        let mode = LiveWallpaperCatalog.staticMode
        let isActive = (store.activeModeId == mode.id)
        let isPending = (store.pendingModeId == mode.id)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [mode.primaryColor, mode.secondaryColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                    Image(systemName: mode.symbolName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Displays your still 1920×720 ccNC Hub wallpaper with zero GPU animation overhead.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                if isPending {
                    ProgressView().tint(.white)
                } else if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(DuoGlassPalette.emerald)
                }
            }

            Button {
                triggerModeSelection(mode)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "photo.on.rectangle.angled")
                        .font(.system(size: 14, weight: .semibold))
                    Text(isActive ? "Static Wallpaper Active" : "Switch ccNC Back to Static Wallpaper")
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isActive ? DuoGlassPalette.emerald.opacity(0.20) : DuoGlassPalette.velvetCrimson.opacity(0.28))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isActive ? DuoGlassPalette.emerald.opacity(0.60) : DuoGlassPalette.velvetBright.opacity(0.65),
                            lineWidth: 0.9
                        )
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(store.pendingModeId != nil)

            Text("Tip: Use ccNC Hub Wallpaper Studio in the Hub tab to frame any iPhone photo into a crisp 1920×720 still wallpaper.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.52))
        }
        .padding(16)
        .liquidGlassCard(
            cornerRadius: 22,
            tint: isActive ? DuoGlassPalette.emerald : mode.primaryColor,
            tintOpacity: 0.08,
            highlightBorder: isActive ? DuoGlassPalette.emerald : mode.primaryColor
        )
    }

    // MARK: - Selection & Toast Helpers

    private func triggerModeSelection(_ mode: LiveWallpaperMode) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task {
            let result = await store.selectMode(mode, hu: coordinator.hu)
            presentToast(result.message, isWarning: !result.ok)
            onToast(result.message, !result.ok)
        }
    }

    private func presentToast(_ text: String, isWarning: Bool) {
        localToastTask?.cancel()
        localToastWarning = isWarning
        localToastText = text
        localToastTask = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            localToastText = nil
        }
    }
}
