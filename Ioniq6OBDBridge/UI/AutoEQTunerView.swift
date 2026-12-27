import SwiftUI
import UIKit

// MARK: - Full-Screen Live iPhone Duo Cabin Auto-EQ Tuner (Design #7 Liquid Glass)

@MainActor
struct AutoEQTunerView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    let onToast: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine: CabinAutoEQEngine

    @State private var localToastText: String? = nil
    @State private var localToastWarning: Bool = false
    @State private var localToastTask: Task<Void, Never>? = nil
    @State private var isRetryingConnection: Bool = false

    @MainActor
    init(coordinator: BridgeCoordinator, onToast: @escaping (String, Bool) -> Void) {
        self.coordinator = coordinator
        self.onToast = onToast
        self._engine = StateObject(
            wrappedValue: CabinAutoEQEngine(
                hostProvider: { [weak coordinator] in
                    guard let coordinator else { return "192.168.0.1" }
                    let manual = coordinator.hu.manualOverrideIP.trimmingCharacters(in: .whitespacesAndNewlines)
                    return manual.isEmpty ? coordinator.hu.endpointIP : manual
                },
                authTokenProvider: { [weak coordinator] in
                    coordinator?.hu.authToken ?? ""
                }
            )
        )
    }

    private var accentColor: Color {
        Color(hex: coordinator.themeSync.activeTheme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    var body: some View {
        ZStack {
            backgroundBackdrop

            GeometryReader { geo in
                let isLandscapeSplit = (geo.size.width >= 620 && geo.size.width > geo.size.height)

                VStack(spacing: 10) {
                    topHeaderBar(compact: geo.size.width < 430)

                    if isLandscapeSplit {
                        unfoldedLandscapeBody(size: geo.size)
                    } else {
                        portraitBody(size: geo.size)
                    }
                }
                .padding(.horizontal, isLandscapeSplit ? 16 : 14)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }

            // Floating inline confirmation toast inside the fullScreenCover
            VStack {
                Spacer()
                if let toastText = localToastText {
                    HStack(spacing: 8) {
                        Image(systemName: localToastWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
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
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: localToastText)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            Task { await engine.activate() }
        }
        .onDisappear {
            engine.shutdownAndRelease()
        }
    }

    // MARK: - Design #7 Obsidian Liquid Glass Backdrop

    private var backgroundBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: "#050912"), Color(hex: "#0B1325"), Color(hex: "#050811")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    accentColor.opacity(0.14),
                    DuoGlassPalette.velvetCrimson.opacity(0.10),
                    Color.clear
                ],
                center: UnitPoint(x: 0.25, y: 0.18),
                startRadius: 20,
                endRadius: 480
            )
            .blendMode(.screen)
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Bar

    private func topHeaderBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(accentColor.opacity(0.20))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.55), lineWidth: 0.8)
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: engine.isMicRunning ? "waveform.path.ecg" : "mic.slash.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(engine.isMicRunning ? accentColor : DuoGlassPalette.amber)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Cabin Auto-EQ Tuner")
                        .font(.system(size: compact ? 15.5 : 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("2023 IONIQ 6 SEL · 6-SPEAKER")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.54))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Live Head-Unit Connection Pill (tap to re-probe GET /api/eq)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                isRetryingConnection = true
                Task {
                    await engine.retryHeadUnitConnection()
                    isRetryingConnection = false
                    if engine.isHeadUnitConnected {
                        presentToast("Connected to IONIQ 6 CarPlay EQ Engine", isWarning: false)
                    } else {
                        presentToast("Offline Demo · Connect to CarPlay Wi-Fi for live HU EQ", isWarning: true)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if isRetryingConnection {
                        ProgressView().scaleEffect(0.65).tint(.white)
                    } else {
                        Circle()
                            .fill(engine.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                            .frame(width: 7, height: 7)
                            .shadow(color: (engine.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.8), radius: 4)
                    }
                    Text(engine.isHeadUnitConnected ? "Connected · CarPlay EQ" : "Offline Demo")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, compact ? 9 : 12)
                .padding(.vertical, 7)
                .background(
                    Capsule().fill((engine.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.14))
                )
                .overlay(
                    Capsule().strokeBorder((engine.isHeadUnitConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.45), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                engine.shutdownAndRelease()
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

    // MARK: - Responsive Layouts (iPhone Duo Unfolded Landscape vs Folded Cover Portrait)

    private func unfoldedLandscapeBody(size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Left acoustic cockpit column: Hero Spectrum + Interactive 10-Band EQ Faders
            VStack(spacing: 12) {
                spectrumHeroCard(canvasHeight: max(155, min(230, size.height * 0.36)))
                eqSliderStripCard(faderHeight: max(92, min(132, size.height * 0.21)))
            }
            .frame(maxWidth: .infinity)

            // Right control deck column: Targets, Source, Primary Tune CTA, A/B, Save Slots
            ScrollView(showsIndicators: false) {
                VStack(spacing: 11) {
                    transportControlCard
                    targetCurvePickerCard
                    saveSlotsCard
                }
            }
            .frame(width: min(max(size.width * 0.40, 300), 400))
        }
    }

    private func portraitBody(size: CGSize) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                spectrumHeroCard(canvasHeight: 195)
                transportControlCard
                targetCurvePickerCard
                eqSliderStripCard(faderHeight: 118)
                saveSlotsCard
            }
            .padding(.bottom, 12)
        }
    }

    // MARK: - 1. Hero 30 FPS Spectrum Visualizer Card

    private func spectrumHeroCard(canvasHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Telemetry Badges Row
            HStack(spacing: 7) {
                telemetryBadge(
                    label: "CONVERGENCE",
                    value: String(format: "%.0f%%", engine.convergencePct),
                    sub: String(format: "±%.1f dB", engine.rmsErrorDb),
                    color: convergenceColor
                )
                telemetryBadge(
                    label: "CABIN SPL",
                    value: engine.estimatedSplText,
                    sub: engine.isMicRunning ? "MEMS Flat" : "Mic Off",
                    color: accentColor
                )
                telemetryBadge(
                    label: "PEAK",
                    value: engine.peakLevelText,
                    sub: engine.isPinkNoisePlaying ? "Pink -14" : "Live Mic",
                    color: engine.cabinPeakDb > -3.0 ? DuoGlassPalette.velvetBright : .white
                )
                telemetryBadge(
                    label: "PREAMP",
                    value: engine.preampText,
                    sub: engine.isBypassed ? "Bypass" : "Auto Guard",
                    color: DuoGlassPalette.emerald
                )
            }

            // Live 30 FPS Spectrum Canvas
            ZStack(alignment: .topTrailing) {
                CabinSpectrumCanvas(
                    rta30: engine.rta30Normalized,
                    target10Db: engine.targetCurve.gainsDb,
                    eq10Db: engine.isBypassed ? Array(repeating: 0.0, count: 10) : engine.eqBandsDb,
                    isBypassed: engine.isBypassed,
                    accentColor: accentColor
                )
                .frame(height: canvasHeight)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.black.opacity(0.42))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.8)
                )

                // Compact live legend overlay
                HStack(spacing: 10) {
                    legendChip(color: accentColor.opacity(0.85), label: "RTA")
                    legendChip(color: DuoGlassPalette.amber, label: "Target", dashed: true)
                    legendChip(color: engine.isBypassed ? .white.opacity(0.4) : DuoGlassPalette.emerald, label: engine.isBypassed ? "Flat" : "EQ")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
                .padding(8)
            }

            // Frequency axis labels aligned with the 10 ISO octave bands
            HStack(spacing: 0) {
                ForEach(CabinAutoEQEngine.bandLabels, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.52))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 4)

            // Guard / Active Countdown Banner
            if let banner = engine.guardStatus.bannerText {
                HStack(spacing: 7) {
                    Image(systemName: engine.guardStatus.isWarning ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(engine.guardStatus.isWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald)
                    Text(banner)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    (engine.guardStatus.isWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald).opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder((engine.guardStatus.isWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald).opacity(0.42), lineWidth: 0.75)
                )
            } else if engine.isAutoTuning {
                HStack(spacing: 8) {
                    Circle()
                        .fill(DuoGlassPalette.emerald)
                        .frame(width: 7, height: 7)
                    if engine.sourceMode == .pinkNoise15s {
                        Text("Streaming band-limited Pink Noise (-14 dBFS) · \(engine.tuneRemainingSec)s remaining")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.88))
                    } else {
                        Text("Live Music RTA active · Solving IONIQ 6 SEL cabin curve every 450 ms")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.38), lineWidth: 0.75)
                )
            }
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.055)
    }

    private var convergenceColor: Color {
        if engine.convergencePct >= 82 { return DuoGlassPalette.emerald }
        if engine.convergencePct >= 55 { return accentColor }
        return DuoGlassPalette.amber
    }

    private func telemetryBadge(label: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.50))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
        )
    }

    private func legendChip(color: Color, label: String, dashed: Bool = false) -> some View {
        HStack(spacing: 4) {
            if dashed {
                HStack(spacing: 2) {
                    Capsule().fill(color).frame(width: 5, height: 2)
                    Capsule().fill(color).frame(width: 5, height: 2)
                }
            } else {
                Capsule().fill(color).frame(width: 10, height: 3)
            }
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
        }
    }

    // MARK: - 2. Primary Transport, Source Toggle & A/B Compare Card

    private var transportControlCard: some View {
        VStack(spacing: 10) {
            // Source Toggle: Pink Noise (15s) vs Live Music RTA
            HStack(spacing: 8) {
                ForEach(CabinEQSourceMode.allCases) { mode in
                    let selected = (engine.sourceMode == mode)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        engine.sourceMode = mode
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.icon)
                                .font(.system(size: 12, weight: .semibold))
                            Text(mode.title)
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(selected ? accentColor.opacity(0.24) : Color.white.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(selected ? accentColor.opacity(0.65) : Color.white.opacity(0.12), lineWidth: 0.85)
                        )
                        .foregroundStyle(selected ? .white : .white.opacity(0.66))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Big Primary Button: Start Live Auto-Tune / Stop & Lock
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                engine.toggleAutoTune()
            } label: {
                ZStack(alignment: .leading) {
                    // Live 15s progress sweep fill in Pink Noise mode
                    if engine.isAutoTuning && engine.sourceMode == .pinkNoise15s {
                        GeometryReader { g in
                            let frac = min(max(engine.tuneElapsedSec / CabinAutoEQEngine.pinkTuneDurationSec, 0.0), 1.0)
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(DuoGlassPalette.velvetBright.opacity(0.25))
                                .frame(width: g.size.width * CGFloat(frac))
                        }
                    }

                    HStack(spacing: 10) {
                        Image(systemName: engine.isAutoTuning ? "stop.circle.fill" : "waveform.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(engine.isAutoTuning ? "Stop & Lock Curve" : "Start Live Auto-Tune")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                            Text(
                                engine.isAutoTuning
                                    ? (engine.sourceMode == .pinkNoise15s
                                        ? "Auto-locking in \(engine.tuneRemainingSec)s or on convergence"
                                        : "Tap anytime to lock your tuned curve")
                                    : "Calibrates IONIQ 6 SEL 6-speaker cabin live"
                            )
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: engine.isAutoTuning ? "lock.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                }
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: engine.isAutoTuning
                                    ? [DuoGlassPalette.velvetCrimson.opacity(0.55), DuoGlassPalette.velvetBright.opacity(0.32)]
                                    : [accentColor.opacity(0.34), DuoGlassPalette.emerald.opacity(0.26)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(
                            (engine.isAutoTuning ? DuoGlassPalette.velvetBright : accentColor).opacity(0.75),
                            lineWidth: 1.0
                        )
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            // Instant A/B Compare Pill + Reset Flat
            HStack(spacing: 9) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    engine.toggleBypassAB()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: engine.isBypassed ? "speaker.slash.fill" : "speaker.wave.3.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(engine.isBypassed ? DuoGlassPalette.amber : DuoGlassPalette.emerald)
                        Text(engine.isBypassed ? "Hearing: Stock Flat" : "Hearing: Tuned")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 2)
                        Text("A/B")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill((engine.isBypassed ? DuoGlassPalette.amber : DuoGlassPalette.emerald).opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder((engine.isBypassed ? DuoGlassPalette.amber : DuoGlassPalette.emerald).opacity(0.55), lineWidth: 0.85)
                    )
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    engine.resetToFlat()
                    presentToast("Reset all 10 EQ bands to 0.0 dB Flat", isWarning: false)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Reset Flat")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    )
                    .foregroundStyle(.white.opacity(0.88))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 20, tint: .white, tintOpacity: 0.05)
    }

    // MARK: - 3. 2023 IONIQ 6 SEL Acoustic Target Curve Picker Card

    private var targetCurvePickerCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("TARGET ACOUSTIC CURVE")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.58))
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(DuoGlassPalette.emerald)
                    Text("31 Hz ≤ +3 dB Woofer Guard")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(DuoGlassPalette.emerald.opacity(0.92))
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(CabinEQTargetCurve.allCases) { curve in
                    let selected = (engine.targetCurve == curve)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        engine.targetCurve = curve
                    } label: {
                        HStack(spacing: 6) {
                            Text(curve.title)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(selected ? .white : .white.opacity(0.76))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 2)
                            if let badge = curve.badge {
                                Text(badge)
                                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(selected ? .black : DuoGlassPalette.emerald)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule().fill(selected ? DuoGlassPalette.emerald : DuoGlassPalette.emerald.opacity(0.20))
                                    )
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(selected ? accentColor.opacity(0.22) : Color.white.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(selected ? accentColor.opacity(0.68) : Color.white.opacity(0.11), lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(engine.targetCurve.subtitle)
                .font(.system(size: 10.5, weight: .regular, design: .rounded))
                .foregroundStyle(.white.opacity(0.64))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 20, tint: accentColor, tintOpacity: 0.045)
    }

    // MARK: - 4. Compact Interactive 10-Band EQ Slider Strip (31 .. 16k Hz)

    private func eqSliderStripCard(faderHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("10-BAND LIVE EQ FINE-TUNE (DRAG OR DOUBLE-TAP ZERO)", systemImage: "slider.vertical.3")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(0.9)
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer()
                if engine.isBypassed {
                    Text("BYPASSED")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(DuoGlassPalette.amber)
                }
            }

            HStack(spacing: 4) {
                ForEach(0..<10, id: \.self) { idx in
                    EQBandFaderColumn(
                        label: CabinAutoEQEngine.bandLabels[idx],
                        gainDb: engine.eqBandsDb[idx],
                        minDb: CabinAutoEQEngine.minGainDb,
                        maxDb: idx == 0 ? CabinAutoEQEngine.max31HzGainDb : CabinAutoEQEngine.maxGainDb,
                        isWooferCapped: idx == 0,
                        isBypassed: engine.isBypassed,
                        accentColor: accentColor,
                        faderHeight: faderHeight,
                        onChange: { newDb in
                            engine.setManualBandGain(index: idx, gainDb: newDb)
                        }
                    )
                }
            }
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 20, tint: .white, tintOpacity: 0.045)
    }

    // MARK: - 5. Save to EQ Engine Slot (User 1 / 2 / 3 / 4)

    private var saveSlotsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("SAVE TO EQ ENGINE SLOT")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.58))
                Spacer()
                if let saved = engine.lastSavedSlot {
                    Text("Saved → User \(saved)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(DuoGlassPalette.emerald)
                }
            }

            HStack(spacing: 8) {
                ForEach(1...4, id: \.self) { slot in
                    let isSaving = (engine.isSavingSlot == slot)
                    let isLastSaved = (engine.lastSavedSlot == slot)
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        Task {
                            let res = await engine.saveToPresetSlot(slot)
                            presentToast(res.message, isWarning: !res.ok)
                            onToast(res.message, !res.ok)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isSaving {
                                ProgressView().scaleEffect(0.68).tint(.white)
                            } else if isLastSaved {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(DuoGlassPalette.emerald)
                            }
                            Text("User \(slot)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isLastSaved ? DuoGlassPalette.emerald.opacity(0.22) : Color.white.opacity(0.065))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isLastSaved ? DuoGlassPalette.emerald.opacity(0.60) : Color.white.opacity(0.16), lineWidth: 0.85)
                        )
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(engine.isSavingSlot != nil)
                }
            }
        }
        .padding(13)
        .liquidGlassCard(cornerRadius: 20, tint: DuoGlassPalette.emerald, tintOpacity: 0.04)
    }

    // MARK: - Local Toast Helper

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

// MARK: - 30 FPS Spectrum Visualizer Canvas (30-Band RTA + Dashed Target + 10-Band EQ Spline)

private struct CabinSpectrumCanvas: View {
    let rta30: [Double]
    let target10Db: [Double]
    let eq10Db: [Double]
    let isBypassed: Bool
    let accentColor: Color

    var body: some View {
        Canvas { ctx, size in
            let padH: CGFloat = 8
            let padTop: CGFloat = 14
            let padBottom: CGFloat = 10
            let plotW = max(size.width - padH * 2, 20)
            let plotH = max(size.height - padTop - padBottom, 20)

            func yForDb(_ db: Double) -> CGFloat {
                let clamped = min(max(db, -10.0), 10.0)
                let norm = (clamped + 10.0) / 20.0
                return padTop + plotH * (1.0 - CGFloat(norm))
            }

            func xForBand(_ idx: Int, count: Int) -> CGFloat {
                guard count > 1 else { return padH + plotW * 0.5 }
                let colW = plotW / CGFloat(count)
                return padH + colW * (CGFloat(idx) + 0.5)
            }

            // 1. Reference horizontal dB grid (+6, +3, 0, -3, -6 dB)
            for db in [-6.0, -3.0, 0.0, 3.0, 6.0] {
                let y = yForDb(db)
                var line = Path()
                line.move(to: CGPoint(x: padH, y: y))
                line.addLine(to: CGPoint(x: padH + plotW, y: y))
                let isZero = (db == 0.0)
                ctx.stroke(
                    line,
                    with: .color(.white.opacity(isZero ? 0.22 : 0.08)),
                    style: StrokeStyle(lineWidth: isZero ? 0.9 : 0.6, dash: isZero ? [] : [3, 4])
                )
            }

            // 2. 30-band glowing 1/3-octave RTA bars from iPhone MEMS mic
            if !rta30.isEmpty {
                let n = rta30.count
                let slotW = plotW / CGFloat(n)
                let barW = max(2.2, slotW - 2.4)
                let baseY = padTop + plotH

                for i in 0..<n {
                    let level = CGFloat(min(max(rta30[i], 0.03), 1.0))
                    let barH = max(3.0, plotH * level * 0.92)
                    let x = padH + CGFloat(i) * slotW + (slotW - barW) * 0.5
                    let y = baseY - barH
                    let barRect = CGRect(x: x, y: y, width: barW, height: barH)
                    let barPath = Path(roundedRect: barRect, cornerRadius: min(barW * 0.45, 3.0))

                    let barGrad = Gradient(colors: [
                        accentColor.opacity(0.62),
                        DuoGlassPalette.iceCyan.opacity(0.28),
                        DuoGlassPalette.velvetCrimson.opacity(0.10)
                    ])
                    ctx.fill(
                        barPath,
                        with: .linearGradient(barGrad, startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x, y: baseY))
                    )

                    // Specular luminous bar cap
                    let capRect = CGRect(x: x, y: y, width: barW, height: min(2.4, barH))
                    ctx.fill(Path(roundedRect: capRect, cornerRadius: 1.2), with: .color(.white.opacity(0.68)))
                }
            }

            // 3. Dashed Target Curve overlay (10 ISO octave points)
            if target10Db.count == 10 {
                let targetPts = (0..<10).map { CGPoint(x: xForBand($0, count: 10), y: yForDb(target10Db[$0])) }
                let targetPath = smoothSplinePath(points: targetPts)
                ctx.stroke(
                    targetPath,
                    with: .color(DuoGlassPalette.amber.opacity(0.88)),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: [5, 4])
                )
            }

            // 4. Live 10-band EQ curve spline + translucent fill from 0 dB center line
            if eq10Db.count == 10 {
                let eqPts = (0..<10).map { CGPoint(x: xForBand($0, count: 10), y: yForDb(eq10Db[$0])) }
                let eqPath = smoothSplinePath(points: eqPts)

                // Fill between EQ spline and 0 dB centerline
                let zeroY = yForDb(0.0)
                var fillPath = eqPath
                if let last = eqPts.last, let first = eqPts.first {
                    fillPath.addLine(to: CGPoint(x: last.x, y: zeroY))
                    fillPath.addLine(to: CGPoint(x: first.x, y: zeroY))
                    fillPath.closeSubpath()
                }
                let fillTint = isBypassed ? Color.white.opacity(0.06) : DuoGlassPalette.emerald.opacity(0.20)
                ctx.fill(fillPath, with: .color(fillTint))

                // Outer glow stroke
                if !isBypassed {
                    ctx.stroke(
                        eqPath,
                        with: .color(DuoGlassPalette.emerald.opacity(0.32)),
                        style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round)
                    )
                }

                // Crisp core spline stroke
                let lineGrad = Gradient(colors: isBypassed
                    ? [Color.white.opacity(0.40), Color.white.opacity(0.40)]
                    : [accentColor, DuoGlassPalette.emerald]
                )
                ctx.stroke(
                    eqPath,
                    with: .linearGradient(lineGrad, startPoint: CGPoint(x: padH, y: 0), endPoint: CGPoint(x: padH + plotW, y: 0)),
                    style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
                )

                // Node dots at each of the 10 octave centers
                for pt in eqPts {
                    let dotRect = CGRect(x: pt.x - 3.0, y: pt.y - 3.0, width: 6.0, height: 6.0)
                    ctx.fill(Path(ellipseIn: dotRect), with: .color(isBypassed ? .white.opacity(0.55) : .white))
                    let ringRect = CGRect(x: pt.x - 4.8, y: pt.y - 4.8, width: 9.6, height: 9.6)
                    ctx.stroke(
                        Path(ellipseIn: ringRect),
                        with: .color((isBypassed ? Color.white : DuoGlassPalette.emerald).opacity(0.55)),
                        style: StrokeStyle(lineWidth: 1.0)
                    )
                }
            }

            // 5. Subtle +3.0 dB Woofer Guard cap tick on 31 Hz band
            let wx = xForBand(0, count: 10)
            let wy = yForDb(CabinAutoEQEngine.max31HzGainDb)
            var capTick = Path()
            capTick.move(to: CGPoint(x: wx - 7, y: wy))
            capTick.addLine(to: CGPoint(x: wx + 7, y: wy))
            ctx.stroke(capTick, with: .color(DuoGlassPalette.velvetBright.opacity(0.8)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
    }

    private func smoothSplinePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
            path.addQuadCurve(to: mid, control: prev)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}

// MARK: - Interactive Vertical Liquid-Glass EQ Fader Column

private struct EQBandFaderColumn: View {
    let label: String
    let gainDb: Double
    let minDb: Double
    let maxDb: Double
    let isWooferCapped: Bool
    let isBypassed: Bool
    let accentColor: Color
    let faderHeight: CGFloat
    let onChange: (Double) -> Void

    /// Full visual scale shared across all 10 bands so 0 dB aligns horizontally across the entire strip.
    private let visualMinDb: Double = -9.0
    private let visualMaxDb: Double = 7.5

    var body: some View {
        VStack(spacing: 4) {
            Text(formattedGain)
                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(gainTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.70)

            GeometryReader { geo in
                let h = max(geo.size.height, 40)
                let trackW: CGFloat = 5.0
                let thumbSize: CGFloat = 13.0
                let usableH = max(h - thumbSize, 20)

                let yFor: (Double) -> CGFloat = { db in
                    let norm = (db - visualMinDb) / (visualMaxDb - visualMinDb)
                    return thumbSize * 0.5 + usableH * (1.0 - CGFloat(min(max(norm, 0.0), 1.0)))
                }

                let zeroY = yFor(0.0)
                let curY = yFor(gainDb)
                let fillTop = min(zeroY, curY)
                let fillH = max(2.0, abs(curY - zeroY))

                ZStack {
                    // Track groove
                    Capsule()
                        .fill(Color.white.opacity(0.09))
                        .frame(width: trackW, height: usableH)
                        .position(x: geo.size.width * 0.5, y: h * 0.5)

                    // 0 dB center hairline
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 11, height: 1)
                        .position(x: geo.size.width * 0.5, y: zeroY)

                    // Woofer guard ceiling indicator (+3 dB on 31 Hz)
                    if isWooferCapped {
                        let capY = yFor(maxDb)
                        Capsule()
                            .fill(DuoGlassPalette.velvetBright.opacity(0.75))
                            .frame(width: 11, height: 1.5)
                            .position(x: geo.size.width * 0.5, y: capY)
                    }

                    // Active fill segment between 0 dB and current band gain
                    Capsule()
                        .fill(barFillColor)
                        .frame(width: trackW, height: fillH)
                        .position(x: geo.size.width * 0.5, y: fillTop + fillH * 0.5)

                    // Specular draggable glass thumb
                    Circle()
                        .fill(isBypassed ? Color.white.opacity(0.45) : Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .overlay(
                            Circle().strokeBorder(barFillColor, lineWidth: 2.0)
                        )
                        .shadow(color: barFillColor.opacity(0.65), radius: 4)
                        .position(x: geo.size.width * 0.5, y: curY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let y = min(max(value.location.y, thumbSize * 0.5), h - thumbSize * 0.5)
                            let norm = 1.0 - Double((y - thumbSize * 0.5) / usableH)
                            let rawDb = visualMinDb + norm * (visualMaxDb - visualMinDb)
                            let clamped = min(max(rawDb, minDb), maxDb)
                            onChange(clamped)
                        }
                )
                .onTapGesture(count: 2) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onChange(0.0)
                }
            }
            .frame(height: faderHeight)

            Text(label)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isWooferCapped ? DuoGlassPalette.velvetBright.opacity(0.9) : .white.opacity(0.64))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    private var formattedGain: String {
        if abs(gainDb) < 0.05 { return "0.0" }
        return String(format: "%+.1f", gainDb)
    }

    private var gainTextColor: Color {
        if isBypassed { return .white.opacity(0.40) }
        if gainDb > 0.05 { return DuoGlassPalette.emerald }
        if gainDb < -0.05 { return accentColor }
        return .white.opacity(0.62)
    }

    private var barFillColor: Color {
        if isBypassed { return Color.white.opacity(0.32) }
        return gainDb >= 0 ? DuoGlassPalette.emerald : accentColor
    }
}
