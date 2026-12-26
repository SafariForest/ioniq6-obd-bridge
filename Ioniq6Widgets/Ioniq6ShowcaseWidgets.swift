import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Full-Color Car Rendering in iOS 18+ Clear Liquid Glass Mode

/// Renders a bundled 1A Velvet Satin Red IONIQ 6 asset in 100% rich full color even when
/// iOS 18+ Clear / Tinted Liquid Glass Home Screen wallpaper mode is active.
public struct FullColorInClearMode: View {
    public let imageName: String
    public var contentMode: ContentMode = .fit

    public init(imageName: String, contentMode: ContentMode = .fit) {
        self.imageName = imageName
        self.contentMode = contentMode
    }

    public var body: some View {
        renderedImage
            .aspectRatio(contentMode: contentMode)
    }

    @ViewBuilder
    private var renderedImage: some View {
        Image(imageName).fullColorInClearMode()
    }
}

public extension Image {
    @ViewBuilder
    func fullColorInClearMode() -> some View {
        if #available(iOS 18.0, *) {
            self
                .resizable()
                .interpolation(.high)
                .widgetAccentedRenderingMode(.fullColor)
        } else {
            self
                .resizable()
                .interpolation(.high)
        }
    }
}

// MARK: - Theme Palette & Formatting Helpers

private enum WidgetPalette {
    static let satinRed = Color(hex: "#C81E2B") ?? Color.red
    static let defaultCyan = Color(hex: "#00D4FF") ?? Color.cyan
    static let emerald = Color(hex: "#22D37A") ?? Color.green
    static let amber = Color(hex: "#FF9F0A") ?? Color.orange
    static let seatCoral = Color(hex: "#FF5A36") ?? Color.orange
    static let deepNightTop = Color(hex: "#070B14") ?? Color.black
    static let deepNightMid = Color(hex: "#0D1526") ?? Color.black
    static let deepNightBottom = Color(hex: "#132238") ?? Color.black
}

private extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

private struct WidgetMetrics {
    let snapshot: VehicleSnapshot

    var accentColor: Color {
        Color(hex: snapshot.theme.accentHex) ?? WidgetPalette.defaultCyan
    }

    var bgGradientColors: [Color] {
        let parsed = snapshot.theme.bgHexes.compactMap { Color(hex: $0) }
        if parsed.count >= 2 { return parsed }
        return [WidgetPalette.deepNightTop, WidgetPalette.deepNightMid, WidgetPalette.deepNightBottom]
    }

    var socPct: Double {
        min(max(snapshot.effectiveSocPct ?? 78.0, 0.0), 100.0)
    }

    var socFraction: Double {
        socPct / 100.0
    }

    var socText: String {
        "\(Int(socPct.rounded()))%"
    }

    var rangeText: String {
        if let range = snapshot.rangeMiles {
            return "\(Int(range.rounded())) mi"
        }
        return "-- mi"
    }

    var voltageText: String {
        if let v = snapshot.packVoltageV, v > 100 {
            return "\(Int(v.rounded()))V"
        }
        return "800V"
    }

    var powerText: String {
        if let kw = snapshot.powerKw, abs(kw) >= 0.2 {
            let val = abs(kw)
            return val >= 100 ? "\(Int(val.rounded())) kW" : String(format: "%.1f kW", val)
        }
        return snapshot.charging ? "Charging" : "0.0 kW"
    }

    var aux12vText: String {
        if let v = snapshot.aux12vV {
            return String(format: "%.1fV", v)
        }
        return "12V --"
    }

    var targetTempText: String {
        "\(Int(snapshot.targetTempF.rounded()))°F"
    }

    var cabinTempText: String {
        if let cabin = snapshot.cabinTempF {
            return "\(Int(cabin.rounded()))°F"
        }
        return targetTempText
    }

    var seatHeatLabel: String {
        switch snapshot.driverSeatHeat {
        case 3: return "High"
        case 2: return "Med"
        case 1: return "Low"
        default: return "Off"
        }
    }

    var seatHeatShort: String {
        switch snapshot.driverSeatHeat {
        case 3: return "Hi"
        case 2: return "Md"
        case 1: return "Lo"
        default: return "Off"
        }
    }

    var tpmsCompactText: String {
        let vals = [snapshot.tpmsPsi.fl, snapshot.tpmsPsi.fr, snapshot.tpmsPsi.rl, snapshot.tpmsPsi.rr].compactMap { $0 }
        guard !vals.isEmpty else { return "TPMS OK" }
        if snapshot.tpmsPsi.hasLowPressure() {
            let minPsi = Int((vals.min() ?? 0).rounded())
            return "TPMS \(minPsi)!"
        }
        let avgPsi = Int((vals.reduce(0, +) / Double(vals.count)).rounded())
        return "TPMS \(avgPsi)"
    }

    var tpmsAllCornersText: String {
        let t = snapshot.tpmsPsi
        guard t.hasAnyReading else { return "36 / 36 / 35 / 36 PSI" }
        let fmt: (Double?) -> String = { val in
            guard let val else { return "--" }
            return "\(Int(val.rounded()))"
        }
        return "\(fmt(t.fl))/\(fmt(t.fr)) · \(fmt(t.rl))/\(fmt(t.rr)) PSI"
    }

    var isLiveOBD: Bool {
        snapshot.dongleConnected || snapshot.bridgeConnected || snapshot.dataSource == .obdLive
    }

    var liveBadgeText: String {
        if let hz = snapshot.pollingHz, hz >= 0.5 {
            return "\(Int(hz.rounded())) Hz"
        }
        if snapshot.dongleConnected || snapshot.bridgeConnected {
            return "33 Hz"
        }
        return snapshot.dataSource == .blueLink ? "Cloud" : "Sync"
    }

    var isDRLActive: Bool {
        snapshot.lamps.headlampsOn == true
            || snapshot.lamps.lowBeam == true
            || snapshot.lamps.highBeam == true
            || snapshot.lamps.position == true
            || snapshot.climateOn
            || snapshot.charging
    }

    var smallCarAsset: String {
        isDRLActive ? "widget_car_18_drl" : "widget_car_18"
    }

    var heroCarAsset: String {
        "widget_car_18_drl"
    }

    var socBarColor: Color {
        if snapshot.charging { return WidgetPalette.emerald }
        if socPct <= 15 { return WidgetPalette.satinRed }
        if socPct <= 25 { return WidgetPalette.amber }
        return accentColor
    }
}

// MARK: - Adaptive Clear-Glass / ccNC Wallpaper Background

private struct AdaptiveWidgetBackground: ViewModifier {
    let entry: Ioniq6WidgetEntry
    let metrics: WidgetMetrics
    @Environment(\.widgetRenderingMode) private var renderingMode

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content
                .containerBackground(for: .widget) {
                    backgroundLayer
                }
        } else {
            content
                .background(backgroundLayer)
        }
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if renderingMode != .fullColor {
            // iOS 18+ Clear / Tinted Liquid Glass mode: pure transparent refractive glass so
            // the Home Screen wallpaper shines straight through while the Velvet Satin Red car pops!
            Color.clear
        } else {
            ZStack {
                if let wallpaper = entry.wallpaperImage {
                    Image(uiImage: wallpaper)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .overlay(
                            LinearGradient(
                                colors: [
                                    Color.black.opacity(0.45),
                                    Color.black.opacity(0.32),
                                    Color.black.opacity(0.62)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    LinearGradient(
                        colors: metrics.bgGradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [
                            WidgetPalette.satinRed.opacity(0.22),
                            metrics.accentColor.opacity(0.08),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: 190
                    )
                }
            }
        }
    }
}

private extension View {
    func adaptiveShowcaseBackground(entry: Ioniq6WidgetEntry, metrics: WidgetMetrics) -> some View {
        modifier(AdaptiveWidgetBackground(entry: entry, metrics: metrics))
    }
}

private extension WidgetConfiguration {
    func contentMarginsDisabledIfAvailable() -> some WidgetConfiguration {
        if #available(iOS 17.0, *) {
            return self.contentMarginsDisabled()
        } else {
            return self
        }
    }
}

// MARK: - Interactive Liquid Glass Controls (iOS 17+ Button(intent:) with iOS 16 Fallback)

private struct InteractiveWidgetControl<Intent: AppIntent, Label: View>: View {
    let intent: Intent
    @ViewBuilder let label: () -> Label

    var body: some View {
        if #available(iOS 17.0, *) {
            Button(intent: intent) {
                label()
            }
            .buttonStyle(.plain)
        } else {
            label()
        }
    }
}

private struct LiquidGlassPill<Intent: AppIntent>: View {
    let icon: String
    let title: String
    let isActive: Bool
    let activeColor: Color
    let isClearMode: Bool
    let intent: Intent

    var body: some View {
        InteractiveWidgetControl(intent: intent) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isActive && !isClearMode ? activeColor : Color.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                Capsule(style: .continuous)
                    .fill(fillColor)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(strokeColor, lineWidth: 0.8)
                    )
            )
        }
    }

    private var fillColor: Color {
        if isClearMode {
            return Color.white.opacity(isActive ? 0.22 : 0.11)
        }
        return isActive ? activeColor.opacity(0.22) : Color.white.opacity(0.10)
    }

    private var strokeColor: Color {
        if isClearMode {
            return Color.white.opacity(isActive ? 0.55 : 0.28)
        }
        return isActive ? activeColor.opacity(0.65) : Color.white.opacity(0.18)
    }
}

private struct LiquidGlassOrb<Intent: AppIntent>: View {
    let icon: String
    let title: String
    let subtitle: String
    let isActive: Bool
    let activeColor: Color
    let isClearMode: Bool
    let compact: Bool
    let intent: Intent

    var body: some View {
        InteractiveWidgetControl(intent: intent) {
            VStack(spacing: compact ? 3 : 4) {
                ZStack {
                    Circle()
                        .fill(orbFill)
                        .overlay(
                            Circle()
                                .strokeBorder(orbStroke, lineWidth: 0.9)
                        )
                    Image(systemName: icon)
                        .font(.system(size: compact ? 14 : 15, weight: .semibold))
                        .foregroundStyle(isActive && !isClearMode ? activeColor : Color.white)
                }
                .frame(width: compact ? 36 : 42, height: compact ? 36 : 42)

                Text(title)
                    .font(.system(size: compact ? 10 : 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: compact ? 9 : 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(isActive && !isClearMode ? activeColor : Color.white.opacity(0.68))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var orbFill: Color {
        if isClearMode {
            return Color.white.opacity(isActive ? 0.24 : 0.12)
        }
        return isActive ? activeColor.opacity(0.22) : Color.white.opacity(0.10)
    }

    private var orbStroke: Color {
        if isClearMode {
            return Color.white.opacity(isActive ? 0.60 : 0.30)
        }
        return isActive ? activeColor.opacity(0.75) : Color.white.opacity(0.22)
    }
}

// MARK: - Shared Reusable Subviews

private struct LivePulseBadge: View {
    let text: String
    let isLive: Bool
    let isClearMode: Bool

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isLive ? WidgetPalette.emerald : Color.white.opacity(0.5))
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(isClearMode ? 0.14 : 0.10))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                )
        )
    }
}

private struct Battery800VBar: View {
    let fraction: Double
    let barColor: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let clamped = min(max(fraction, 0.04), 1.0)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.16))
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [barColor.opacity(0.85), barColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(height, geo.size.width * clamped))
            }
        }
        .frame(height: height)
    }
}

private struct EllipticalCarStage: View {
    let imageName: String
    let accentColor: Color
    let isClearMode: Bool

    var body: some View {
        ZStack {
            // Subtle 360° glass showcase turntable ring
            Ellipse()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isClearMode ? 0.25 : 0.14),
                            accentColor.opacity(isClearMode ? 0.45 : 0.55),
                            Color.white.opacity(isClearMode ? 0.25 : 0.14)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: 1.1
                )
                .background(
                    Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (isClearMode ? Color.white : WidgetPalette.satinRed).opacity(0.16),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: 90
                            )
                        )
                )
                .frame(height: 36)
                .offset(y: 26)
                .padding(.horizontal, 12)

            FullColorInClearMode(imageName: imageName)
                .shadow(color: Color.black.opacity(isClearMode ? 0.35 : 0.55), radius: 10, x: 0, y: 6)
        }
    }
}

// MARK: - Home Screen Showcase Widget Entry View (Small / Medium / Large / ExtraLarge)

private struct Ioniq6ShowcaseWidgetView: View {
    let entry: Ioniq6WidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var metrics: WidgetMetrics {
        WidgetMetrics(snapshot: entry.snapshot)
    }

    private var isClearMode: Bool {
        renderingMode != .fullColor
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallView
            case .systemMedium:
                mediumView
            case .systemLarge:
                largeView
            case .systemExtraLarge:
                extraLargeView
            default:
                mediumView
            }
        }
        .adaptiveShowcaseBackground(entry: entry, metrics: metrics)
    }

    // MARK: 1. systemSmall (2×2)

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                HStack(spacing: 3) {
                    Image(systemName: entry.snapshot.locked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(entry.snapshot.locked ? "Locked" : "Open")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(entry.snapshot.locked ? Color.white.opacity(0.9) : WidgetPalette.amber)

                Spacer(minLength: 2)

                LivePulseBadge(text: metrics.liveBadgeText, isLive: metrics.isLiveOBD, isClearMode: isClearMode)
            }

            Spacer(minLength: 0)

            FullColorInClearMode(imageName: metrics.smallCarAsset)
                .frame(maxWidth: .infinity, maxHeight: 72)
                .shadow(color: Color.black.opacity(0.45), radius: 6, x: 0, y: 4)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(metrics.rangeText)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    Spacer(minLength: 2)
                    Text(metrics.socText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(isClearMode ? Color.white.opacity(0.92) : metrics.socBarColor)
                        .monospacedDigit()
                }
                Battery800VBar(fraction: metrics.socFraction, barColor: metrics.socBarColor, height: 4.5)
            }
        }
        .padding(13)
    }

    // MARK: 2. systemMedium (4×2)

    private var mediumView: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text("IONIQ 6")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(Color.white.opacity(0.85))
                    LivePulseBadge(text: metrics.liveBadgeText, isLive: metrics.isLiveOBD, isClearMode: isClearMode)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(metrics.rangeText)
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Text(metrics.socText)
                            .foregroundStyle(isClearMode ? .white : metrics.socBarColor)
                        Text("·")
                            .foregroundStyle(Color.white.opacity(0.45))
                        Text(metrics.voltageText)
                            .foregroundStyle(Color.white.opacity(0.85))
                        if entry.snapshot.charging {
                            Text("⚡")
                        }
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                }

                Battery800VBar(fraction: metrics.socFraction, barColor: metrics.socBarColor, height: 4.5)

                Spacer(minLength: 2)

                HStack(spacing: 6) {
                    LiquidGlassPill(
                        icon: entry.snapshot.locked ? "lock.fill" : "lock.open.fill",
                        title: entry.snapshot.locked ? "Locked" : "Unlock",
                        isActive: !entry.snapshot.locked,
                        activeColor: WidgetPalette.amber,
                        isClearMode: isClearMode,
                        intent: WidgetToggleLockIntent()
                    )
                    LiquidGlassPill(
                        icon: "fanblades.fill",
                        title: metrics.targetTempText,
                        isActive: entry.snapshot.climateOn,
                        activeColor: WidgetPalette.amber,
                        isClearMode: isClearMode,
                        intent: WidgetToggleClimateIntent()
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 4) {
                Spacer(minLength: 0)
                FullColorInClearMode(imageName: metrics.heroCarAsset)
                    .frame(maxWidth: 162, maxHeight: 118)
                    .shadow(color: Color.black.opacity(0.5), radius: 8, x: 0, y: 5)
                Spacer(minLength: 0)
            }
            .frame(width: 152)
        }
        .padding(14)
    }

    // MARK: 3. systemLarge (4×4) — Mini Design #7 Showcase

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 6) {
                Text("IONIQ 6")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.white)

                Text("·")
                    .foregroundStyle(Color.white.opacity(0.45))

                HStack(spacing: 3) {
                    Image(systemName: entry.snapshot.locked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(entry.snapshot.locked ? "Locked" : "Unlocked")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(entry.snapshot.locked ? Color.white.opacity(0.85) : WidgetPalette.amber)

                Spacer()

                LivePulseBadge(text: metrics.liveBadgeText, isLive: metrics.isLiveOBD, isClearMode: isClearMode)
            }

            // Range + 800V SoC Row
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(metrics.rangeText)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()

                    Spacer()

                    HStack(spacing: 5) {
                        Text(metrics.socText)
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(isClearMode ? .white : metrics.socBarColor)
                            .monospacedDigit()
                        Text(metrics.voltageText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.12))
                            )
                    }
                }
                Battery800VBar(fraction: metrics.socFraction, barColor: metrics.socBarColor, height: 5)
            }

            // Full-Color 1A Velvet Satin IONIQ 6 Stage
            EllipticalCarStage(
                imageName: metrics.heroCarAsset,
                accentColor: metrics.accentColor,
                isClearMode: isClearMode
            )
            .frame(maxWidth: .infinity, maxHeight: 126)

            // 4 Interactive Liquid Glass Orbs
            HStack(spacing: 8) {
                LiquidGlassOrb(
                    icon: entry.snapshot.locked ? "lock.fill" : "lock.open.fill",
                    title: "Lock",
                    subtitle: entry.snapshot.locked ? "Locked" : "Open",
                    isActive: !entry.snapshot.locked,
                    activeColor: WidgetPalette.amber,
                    isClearMode: isClearMode,
                    compact: true,
                    intent: WidgetToggleLockIntent()
                )
                LiquidGlassOrb(
                    icon: "fanblades.fill",
                    title: "Climate",
                    subtitle: entry.snapshot.climateOn ? metrics.targetTempText : "Off",
                    isActive: entry.snapshot.climateOn,
                    activeColor: WidgetPalette.amber,
                    isClearMode: isClearMode,
                    compact: true,
                    intent: WidgetToggleClimateIntent()
                )
                LiquidGlassOrb(
                    icon: "flame.fill",
                    title: "Seats",
                    subtitle: metrics.seatHeatShort,
                    isActive: entry.snapshot.driverSeatHeat > 0,
                    activeColor: WidgetPalette.seatCoral,
                    isClearMode: isClearMode,
                    compact: true,
                    intent: WidgetCycleSeatHeatIntent()
                )
                LiquidGlassOrb(
                    icon: "battery.100.bolt",
                    title: "Precond",
                    subtitle: entry.snapshot.preconditioningMode.title,
                    isActive: entry.snapshot.preconditioningActive || entry.snapshot.preconditioningMode == .always,
                    activeColor: metrics.accentColor,
                    isClearMode: isClearMode,
                    compact: true,
                    intent: WidgetCyclePrecondIntent()
                )
            }

            // Slim Bottom Telemetry Strip
            HStack(spacing: 0) {
                telemetryChip(icon: "bolt.fill", text: metrics.powerText, tint: metrics.socBarColor)
                Spacer()
                telemetryChip(icon: "minus.plus.batteryblock.fill", text: metrics.aux12vText, tint: Color.white.opacity(0.88))
                Spacer()
                telemetryChip(
                    icon: "tirepressure",
                    text: metrics.tpmsCompactText,
                    tint: entry.snapshot.tpmsPsi.hasLowPressure() ? WidgetPalette.amber : Color.white.opacity(0.88)
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(isClearMode ? 0.12 : 0.08))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6)
                    )
            )
        }
        .padding(16)
    }

    // MARK: 4. systemExtraLarge (8×4) — Unfolded iPhone Duo Wide Showcase

    private var extraLargeView: some View {
        HStack(spacing: 16) {
            // LEFT: Panoramic Velvet Satin IONIQ 6 Stage
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("IONIQ 6")
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .tracking(1.3)
                            .foregroundStyle(.white)
                        Text("1A VELVET SATIN · E-GMP 800V")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .tracking(0.9)
                            .foregroundStyle(Color.white.opacity(0.68))
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: entry.snapshot.locked ? "lock.fill" : "lock.open.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(entry.snapshot.locked ? "Locked" : "Unlocked")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(entry.snapshot.locked ? .white : WidgetPalette.amber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.12)))

                    LivePulseBadge(text: metrics.liveBadgeText, isLive: metrics.isLiveOBD, isClearMode: isClearMode)
                }

                Spacer(minLength: 0)

                EllipticalCarStage(
                    imageName: metrics.heroCarAsset,
                    accentColor: metrics.accentColor,
                    isClearMode: isClearMode
                )
                .frame(maxWidth: .infinity, maxHeight: 195)

                Spacer(minLength: 0)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ESTIMATED RANGE")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(Color.white.opacity(0.62))
                        Text(metrics.rangeText)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("Cabin \(metrics.cabinTempText) · Set \(metrics.targetTempText)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.88))
                        Text(entry.snapshot.theme.name)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.62))
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // RIGHT: 800V SoC Ring, Power Readout, 4 Interactive Orbs & Live Strip
            VStack(spacing: 12) {
                // 800V SoC Ring + Power Card
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.16), lineWidth: 8)
                        Circle()
                            .trim(from: 0, to: metrics.socFraction)
                            .stroke(
                                AngularGradient(
                                    colors: [metrics.socBarColor.opacity(0.65), metrics.socBarColor],
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 8, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))

                        VStack(spacing: 1) {
                            Text(metrics.socText)
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                            Text(metrics.voltageText)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.white.opacity(0.72))
                        }
                    }
                    .frame(width: 82, height: 82)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            Image(systemName: entry.snapshot.charging ? "bolt.fill" : "bolt.circle.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(isClearMode ? .white : metrics.socBarColor)
                            Text(entry.snapshot.dcCharging ? "800V DC FAST" : (entry.snapshot.acCharging ? "AC CHARGING" : "PACK POWER"))
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .tracking(0.6)
                                .foregroundStyle(Color.white.opacity(0.7))
                        }

                        Text(metrics.powerText)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .monospacedDigit()

                        Text("AC \(entry.snapshot.chargeLimitAC)% · DC \(entry.snapshot.chargeLimitDC)%")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.75))
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white.opacity(isClearMode ? 0.12 : 0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
                        )
                )

                // 4 Interactive Liquid Glass Orbs
                HStack(spacing: 10) {
                    LiquidGlassOrb(
                        icon: entry.snapshot.locked ? "lock.fill" : "lock.open.fill",
                        title: "Lock",
                        subtitle: entry.snapshot.locked ? "Locked" : "Open",
                        isActive: !entry.snapshot.locked,
                        activeColor: WidgetPalette.amber,
                        isClearMode: isClearMode,
                        compact: false,
                        intent: WidgetToggleLockIntent()
                    )
                    LiquidGlassOrb(
                        icon: "fanblades.fill",
                        title: "Climate",
                        subtitle: entry.snapshot.climateOn ? metrics.targetTempText : "Off",
                        isActive: entry.snapshot.climateOn,
                        activeColor: WidgetPalette.amber,
                        isClearMode: isClearMode,
                        compact: false,
                        intent: WidgetToggleClimateIntent()
                    )
                    LiquidGlassOrb(
                        icon: "flame.fill",
                        title: "Seats",
                        subtitle: metrics.seatHeatLabel,
                        isActive: entry.snapshot.driverSeatHeat > 0,
                        activeColor: WidgetPalette.seatCoral,
                        isClearMode: isClearMode,
                        compact: false,
                        intent: WidgetCycleSeatHeatIntent()
                    )
                    LiquidGlassOrb(
                        icon: "battery.100.bolt",
                        title: "Precond",
                        subtitle: entry.snapshot.preconditioningMode.title,
                        isActive: entry.snapshot.preconditioningActive || entry.snapshot.preconditioningMode == .always,
                        activeColor: metrics.accentColor,
                        isClearMode: isClearMode,
                        compact: false,
                        intent: WidgetCyclePrecondIntent()
                    )
                }

                Spacer(minLength: 0)

                // Bottom TPMS / 12V / Bridge Status Strip
                VStack(spacing: 6) {
                    HStack {
                        telemetryChip(
                            icon: "tirepressure",
                            text: metrics.tpmsAllCornersText,
                            tint: entry.snapshot.tpmsPsi.hasLowPressure() ? WidgetPalette.amber : Color.white.opacity(0.9)
                        )
                        Spacer()
                        telemetryChip(icon: "minus.plus.batteryblock.fill", text: "12V \(metrics.aux12vText)", tint: Color.white.opacity(0.9))
                    }
                    HStack {
                        telemetryChip(
                            icon: entry.snapshot.bridgeConnected ? "antenna.radiowaves.left.and.right" : "cloud.fill",
                            text: "Bridge: \(entry.snapshot.dataSource.displayLabel)",
                            tint: metrics.isLiveOBD ? WidgetPalette.emerald : Color.white.opacity(0.78)
                        )
                        Spacer()
                        Text(entry.snapshot.anyOpeningAjar ? "Door/Trunk Open" : "All Closures Shut")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(entry.snapshot.anyOpeningAjar ? WidgetPalette.amber : Color.white.opacity(0.72))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(isClearMode ? 0.12 : 0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
                        )
                )
            }
            .frame(width: 280)
        }
        .padding(18)
    }

    private func telemetryChip(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isClearMode ? Color.white.opacity(0.9) : tint)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.92))
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

// MARK: - Lock Screen & StandBy Widget Entry View

private struct Ioniq6LockScreenWidgetView: View {
    let entry: Ioniq6WidgetEntry
    @Environment(\.widgetFamily) private var family

    private var metrics: WidgetMetrics {
        WidgetMetrics(snapshot: entry.snapshot)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                inlineView
            case .accessoryCircular:
                circularView
            case .accessoryRectangular:
                rectangularView
            default:
                rectangularView
            }
        }
        .lockScreenContainerBackground()
    }

    private var inlineView: some View {
        HStack(spacing: 4) {
            Image(systemName: entry.snapshot.charging ? "bolt.car.fill" : (entry.snapshot.locked ? "lock.fill" : "lock.open.fill"))
            Text("IONIQ 6 · \(metrics.socText) · \(metrics.rangeText)")
        }
    }

    private var circularView: some View {
        Gauge(value: metrics.socPct, in: 0...100) {
            Image(systemName: entry.snapshot.charging ? "bolt.fill" : "car.fill")
        } currentValueLabel: {
            Text("\(Int(metrics.socPct.rounded()))")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
    }

    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: entry.snapshot.locked ? "lock.fill" : "lock.open.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("IONIQ 6")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                Spacer()
                Text(metrics.voltageText)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .opacity(0.8)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(metrics.rangeText)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Spacer()
                Text(metrics.socText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }

            Gauge(value: metrics.socPct, in: 0...100) {
                EmptyView()
            }
            .gaugeStyle(.accessoryLinear)
            .labelsHidden()
        }
    }
}

private extension View {
    @ViewBuilder
    func lockScreenContainerBackground() -> some View {
        if #available(iOS 17.0, *) {
            self.containerBackground(.clear, for: .widget)
        } else {
            self
        }
    }
}

// MARK: - Widget Definitions

public struct Ioniq6ShowcaseWidget: Widget {
    public let kind: String = "dev.ioniq6.obdbridge.widgets.showcase"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Ioniq6WidgetProvider()) { entry in
            Ioniq6ShowcaseWidgetView(entry: entry)
        }
        .configurationDisplayName("IONIQ 6 Showcase")
        .description("Full-color 1A Velvet Satin IONIQ 6 telemetry, 800V status, and interactive Liquid Glass controls.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabledIfAvailable()
    }
}

public struct Ioniq6LockScreenWidget: Widget {
    public let kind: String = "dev.ioniq6.obdbridge.widgets.lockscreen"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Ioniq6WidgetProvider()) { entry in
            Ioniq6LockScreenWidgetView(entry: entry)
        }
        .configurationDisplayName("IONIQ 6 Battery & Range")
        .description("Live IONIQ 6 range, 800V state of charge, and lock state on your Lock Screen or StandBy.")
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
