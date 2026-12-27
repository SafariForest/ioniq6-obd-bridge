import SwiftUI
import UIKit

enum DuoLayoutMode: Equatable {
    case foldedCover
    case unfoldedPortrait
    case unfoldedLandscape

    static func from(size: CGSize) -> DuoLayoutMode {
        if size.width < 540 {
            return .foldedCover
        }
        return size.height > size.width ? .unfoldedPortrait : .unfoldedLandscape
    }
}

/// Flagship Design #7 — Minimalist Lucid / Porsche Liquid Glass Showcase.
/// Adapts fluidly across Folded Cover (`w < 540`), Unfolded Portrait (`w >= 540 && h > w`),
/// and Unfolded Landscape (`w >= 540 && w >= h`) with `@Namespace` `matchedGeometryEffect` morphing
/// and a real 48-frame 360° 1A Velvet Satin Red IONIQ 6 turntable.
@MainActor
struct DuoShowcaseView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var vehicleState: VehicleStateFusion
    @ObservedObject var blueLink: BlueLinkClient
    @ObservedObject var elm: ELM327Session

    let onSelectTab: (DuoRootTab) -> Void
    let onOpenBlueLinkSignIn: () -> Void
    let onOpenWallpaperStudio: () -> Void
    let onToast: (String, Bool) -> Void

    @Namespace private var glassNS
    @State private var lastLayoutMode: DuoLayoutMode? = nil
    @State private var unfoldSpinToken: Int = 0
    @State private var lampPulseToken: Int = 0
    @State private var pendingActionID: String? = nil

    private var snapshot: VehicleSnapshot { vehicleState.snapshot }

    private var accentColor: Color {
        Color(hex: snapshot.theme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    var body: some View {
        GeometryReader { geo in
            let layout = DuoLayoutMode.from(size: geo.size)

            Group {
                switch layout {
                case .foldedCover:
                    foldedCoverLayout(size: geo.size)
                case .unfoldedPortrait:
                    unfoldedPortraitLayout(size: geo.size)
                case .unfoldedLandscape:
                    unfoldedLandscapeLayout(size: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.spring(response: 0.58, dampingFraction: 0.84), value: layout)
            .onAppear {
                lastLayoutMode = layout
            }
            .onChange(of: layout) { newLayout in
                if lastLayoutMode == .foldedCover && newLayout != .foldedCover {
                    unfoldSpinToken += 1
                }
                lastLayoutMode = newLayout
            }
        }
    }

    // MARK: - Folded Cover Layout (w < 540)

    private func foldedCoverLayout(size: CGSize) -> some View {
        VStack(spacing: 12) {
            if !blueLink.isSignedIn {
                signInPromptPill
            }

            heroTelemetry(compact: true)
                .padding(.top, blueLink.isSignedIn ? 10 : 2)

            Spacer(minLength: 4)

            CarTurntableView(
                snapshot: snapshot,
                unfoldSpinToken: unfoldSpinToken,
                lampPulseToken: lampPulseToken,
                accentColor: accentColor,
                onHint: { msg in onToast(msg, false) }
            )
            .frame(height: min(max(size.height * 0.30, 195), 265))
            .padding(.horizontal, 2)

            // 4-orb horizontal row below the car (morphs outward to 6 flanking orbs on Unfold!)
            HStack(spacing: 14) {
                remoteOrb(
                    id: "orb_lock",
                    title: "Lock",
                    subtitle: snapshot.locked ? "Armed" : nil,
                    icon: "lock.fill",
                    isActive: snapshot.locked,
                    activeTint: DuoGlassPalette.emerald,
                    size: 58
                ) { performLock() }

                remoteOrb(
                    id: "orb_unlock",
                    title: "Unlock",
                    subtitle: !snapshot.locked ? "Open" : nil,
                    icon: "lock.open.fill",
                    isActive: !snapshot.locked,
                    activeTint: DuoGlassPalette.amber,
                    size: 58
                ) { performUnlock() }

                remoteOrb(
                    id: "orb_climate",
                    title: "\(Int(snapshot.targetTempF.rounded()))°F",
                    subtitle: snapshot.climateOn ? "Active" : "Climate",
                    icon: "fanblades.fill",
                    isActive: snapshot.climateOn,
                    activeTint: accentColor,
                    size: 58
                ) { performClimateToggle() }

                remoteOrb(
                    id: "orb_lights",
                    title: "Lights",
                    subtitle: nil,
                    icon: "light.beacon.max.fill",
                    isActive: false,
                    activeTint: DuoGlassPalette.amber,
                    size: 58
                ) { performHonkLights() }
            }
            .padding(.top, 4)

            Spacer(minLength: 6)

            // 2 stacked bottom strips (morph into 5 strips or 2 mid cards + 3 strips on Unfold!)
            VStack(spacing: 10) {
                packStrip(compact: false)
                    .matchedGeometryEffect(id: "strip_pack", in: glassNS)
                    .onTapGesture { onSelectTab(.charge) }

                climateSecurityStrip(compact: false)
                    .matchedGeometryEffect(id: "strip_climate", in: glassNS)
                    .onTapGesture { onSelectTab(.climate) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Unfolded Portrait Layout (w >= 540 && h > w)

    private func unfoldedPortraitLayout(size: CGSize) -> some View {
        VStack(spacing: 14) {
            if !blueLink.isSignedIn {
                signInPromptPill
            }

            heroTelemetry(compact: false)
                .padding(.top, blueLink.isSignedIn ? 12 : 4)

            // Centerpiece with 6 flanking circular orbs (3 left, 3 right)
            HStack(spacing: 14) {
                leftFlankingOrbs(orbSize: 64)

                CarTurntableView(
                    snapshot: snapshot,
                    unfoldSpinToken: unfoldSpinToken,
                    lampPulseToken: lampPulseToken,
                    accentColor: accentColor,
                    onHint: { msg in onToast(msg, false) }
                )
                .frame(maxWidth: .infinity)
                .frame(height: min(max(size.height * 0.33, 230), 320))

                rightFlankingOrbs(orbSize: 64)
            }
            .padding(.vertical, 4)

            // 2 rich mid glass cards
            HStack(spacing: 12) {
                richBatteryCard()
                    .matchedGeometryEffect(id: "strip_pack", in: glassNS)
                    .onTapGesture { onSelectTab(.charge) }

                richClimateCard()
                    .matchedGeometryEffect(id: "strip_climate", in: glassNS)
                    .onTapGesture { onSelectTab(.climate) }
            }

            // 3 slim bottom strips
            HStack(spacing: 10) {
                slimChargeLimitStrip()
                    .matchedGeometryEffect(id: "strip_charge", in: glassNS)
                    .onTapGesture { onSelectTab(.charge) }

                slimSecurityStrip()
                    .matchedGeometryEffect(id: "strip_security", in: glassNS)
                    .onTapGesture { onSelectTab(.map) }

                slimTPMSLinkStrip()
                    .matchedGeometryEffect(id: "strip_tpms", in: glassNS)
                    .onTapGesture { onSelectTab(.map) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Unfolded Landscape Layout (w >= 540 && w >= h)

    private func unfoldedLandscapeLayout(size: CGSize) -> some View {
        let tightH = size.height < 640
        let orbSize: CGFloat = min(max(size.height * 0.088, 44), 60)
        let orbSpacing: CGFloat = tightH ? 8 : 13

        return VStack(spacing: tightH ? 6 : 10) {
            if !blueLink.isSignedIn {
                signInPromptPill
            }

            heroTelemetry(compact: tightH)
                .padding(.top, blueLink.isSignedIn ? (tightH ? 4 : 8) : 0)

            // Centerpiece: Left 3 orbs · 360° 1A Velvet Satin IONIQ 6 · Right 3 orbs
            HStack(spacing: tightH ? 12 : 18) {
                leftFlankingOrbs(orbSize: orbSize, spacing: orbSpacing)

                CarTurntableView(
                    snapshot: snapshot,
                    unfoldSpinToken: unfoldSpinToken,
                    lampPulseToken: lampPulseToken,
                    accentColor: accentColor,
                    onHint: { msg in onToast(msg, false) }
                )
                .frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity)

                rightFlankingOrbs(orbSize: orbSize, spacing: orbSpacing)
            }
            .frame(maxHeight: .infinity)

            // 5 slim minimalist bottom strips
            HStack(spacing: 8) {
                slimPackStrip()
                    .matchedGeometryEffect(id: "strip_pack", in: glassNS)
                    .onTapGesture { onSelectTab(.charge) }

                slimChargeLimitStrip()
                    .matchedGeometryEffect(id: "strip_charge", in: glassNS)
                    .onTapGesture { onSelectTab(.charge) }

                slimClimateStrip()
                    .matchedGeometryEffect(id: "strip_climate", in: glassNS)
                    .onTapGesture { onSelectTab(.climate) }

                slimSecurityStrip()
                    .matchedGeometryEffect(id: "strip_security", in: glassNS)
                    .onTapGesture { onSelectTab(.map) }

                slimTPMSLinkStrip()
                    .matchedGeometryEffect(id: "strip_tpms", in: glassNS)
                    .onTapGesture { onSelectTab(.obd) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, tightH ? 6 : 10)
    }

    // MARK: - Minimal Sign-In Prompt (only shown when signed out) & Hero Telemetry

    private var signInPromptPill: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onOpenBlueLinkSignIn()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                Text("Sign in to Hyundai BlueLink")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(accentColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .liquidGlassCard(cornerRadius: 20, tint: accentColor, tintOpacity: 0.08, highlightBorder: accentColor)
        }
        .buttonStyle(.plain)
    }

    private func heroTelemetry(compact: Bool) -> some View {
        let rangeStr = snapshot.rangeMiles.map { "\(Int($0.rounded()))" } ?? "--"
        let socStr = snapshot.effectiveSocPct.map { "\(Int($0.rounded()))%" } ?? "--%"
        let chargingDetail: String? = {
            guard snapshot.charging else { return nil }
            var parts: [String] = [socStr]
            if let kw = snapshot.powerKw, abs(kw) >= 0.05 {
                parts.append(String(format: "%.1f kW", abs(kw)))
            }
            if let mins = snapshot.timeToTargetMin, mins > 0 {
                let h = mins / 60
                let m = mins % 60
                parts.append(h > 0 ? "\(h)h \(m)m" : "\(m)m")
            }
            return parts.joined(separator: " · ")
        }()

        return VStack(spacing: compact ? 2 : 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(rangeStr)
                    .font(.system(size: compact ? 54 : 66, weight: .ultraLight, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .numericContentTransitionIfAvailable()

                Text("mi")
                    .font(.system(size: compact ? 20 : 24, weight: .light, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .shadow(color: Color.black.opacity(0.45), radius: 10, y: 4)

            HStack(spacing: 6) {
                if snapshot.charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: compact ? 11 : 12, weight: .bold))
                        .foregroundStyle(DuoGlassPalette.emerald)
                }
                Text(chargingDetail ?? socStr)
                    .font(.system(size: compact ? 14 : 16, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .tracking(0.6)
                    .foregroundStyle(snapshot.charging ? DuoGlassPalette.emerald : .white.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .numericContentTransitionIfAvailable()
            }
        }
    }

    // MARK: - Flanking 6 Circular Liquid Glass Orbs (Unfolded)

    private func leftFlankingOrbs(orbSize: CGFloat, spacing: CGFloat = 14) -> some View {
        VStack(spacing: spacing) {
            remoteOrb(
                id: "orb_lock",
                title: "Lock",
                subtitle: snapshot.locked ? "Armed" : nil,
                icon: "lock.fill",
                isActive: snapshot.locked,
                activeTint: DuoGlassPalette.emerald,
                size: orbSize
            ) { performLock() }

            remoteOrb(
                id: "orb_unlock",
                title: "Unlock",
                subtitle: !snapshot.locked ? "Open" : "Face ID",
                icon: "lock.open.fill",
                isActive: !snapshot.locked,
                activeTint: DuoGlassPalette.amber,
                size: orbSize
            ) { performUnlock() }

            remoteOrb(
                id: "orb_lights",
                title: "Lights",
                subtitle: "Flash",
                icon: "light.beacon.max.fill",
                isActive: false,
                activeTint: DuoGlassPalette.amber,
                size: orbSize
            ) { performHonkLights() }
        }
    }

    private func rightFlankingOrbs(orbSize: CGFloat, spacing: CGFloat = 14) -> some View {
        let seatLabel: String = {
            let d = snapshot.driverSeatHeat
            let p = snapshot.passengerSeatHeat
            if d == 0 && p == 0 { return "Off" }
            return "L\(d)/L\(p)"
        }()

        return VStack(spacing: spacing) {
            remoteOrb(
                id: "orb_climate",
                title: "\(Int(snapshot.targetTempF.rounded()))°F",
                subtitle: snapshot.climateOn ? "Running" : "Climate",
                icon: "fanblades.fill",
                isActive: snapshot.climateOn,
                activeTint: accentColor,
                size: orbSize
            ) { performClimateToggle() }

            remoteOrb(
                id: "orb_seats",
                title: "Seats",
                subtitle: seatLabel,
                icon: "flame.fill",
                isActive: snapshot.driverSeatHeat > 0 || snapshot.passengerSeatHeat > 0,
                activeTint: DuoGlassPalette.velvetBright,
                size: orbSize
            ) { performCycleDriverSeat() }

            remoteOrb(
                id: "orb_charge",
                title: snapshot.charging ? "Stop Chg" : "Charge",
                subtitle: snapshot.charging ? "Active" : "Start",
                icon: snapshot.charging ? "bolt.slash.fill" : "bolt.fill",
                isActive: snapshot.charging,
                activeTint: DuoGlassPalette.emerald,
                size: orbSize
            ) { performToggleCharge() }
        }
    }

    private func remoteOrb(
        id: String,
        title: String,
        subtitle: String?,
        icon: String,
        isActive: Bool,
        activeTint: Color,
        size: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        let busy = pendingActionID == id
        return Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (isActive ? activeTint : Color.white).opacity(isActive ? 0.28 : 0.09),
                                    Color.black.opacity(0.38)
                                ],
                                center: .topLeading,
                                startRadius: 4,
                                endRadius: size * 0.7
                            )
                        )
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    (isActive ? activeTint : Color.white).opacity(isActive ? 0.85 : 0.34),
                                    Color.white.opacity(0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: isActive ? 1.25 : 0.9
                        )

                    if busy {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: size * 0.33, weight: .light))
                            .foregroundStyle(isActive ? activeTint : .white.opacity(0.92))
                    }
                }
                .frame(width: size, height: size)
                .shadow(color: (isActive ? activeTint : Color.black).opacity(isActive ? 0.35 : 0.42), radius: 12, y: 6)

                VStack(spacing: 0) {
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(isActive ? activeTint.opacity(0.95) : .white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(pendingActionID != nil)
        .matchedGeometryEffect(id: id, in: glassNS)
    }

    // MARK: - Bottom Glass Strips & Rich Mid Cards

    private func packStrip(compact: Bool) -> some View {
        let soc = snapshot.effectiveSocPct.map { "\(Int($0.rounded()))%" } ?? "--%"
        let volt = snapshot.packVoltageV.map { String(format: "%.0fV", $0) }
        let kw: String? = snapshot.powerKw.map { abs($0) < 0.05 ? "0.0 kW" : String(format: "%+.1f kW", $0) }
        let primaryParts = [soc, volt, kw].compactMap { $0 }
        let temp = snapshot.tempMaxC.map { String(format: "%.0f°C", $0) } ?? "Pack"

        return HStack(spacing: 11) {
            Image(systemName: snapshot.charging ? "bolt.batteryblock.fill" : "battery.75")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(snapshot.charging ? DuoGlassPalette.emerald : accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("800V E-GMP PACK")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
                Text(primaryParts.joined(separator: " · "))
                    .font(.system(size: compact ? 13 : 14, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text("LIMIT \(snapshot.chargeLimitDC)%")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                Text("\(temp) · \(snapshot.preconditioningMode.title)")
                    .font(.system(size: 10.5, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .liquidGlassCard(cornerRadius: 18, tint: accentColor, tintOpacity: 0.05)
    }

    private func climateSecurityStrip(compact: Bool) -> some View {
        let target = "\(Int(snapshot.targetTempF.rounded()))°F"
        let tempLabel: String = {
            if let c = snapshot.cabinTempF {
                return "\(Int(c.rounded()))° → \(target)"
            }
            return snapshot.climateOn ? "Active \(target)" : "Target \(target)"
        }()
        let aux = snapshot.aux12vV.map { String(format: "12V %.1fV", $0) }
        let doorStatus = snapshot.anyOpeningAjar ? "Ajar" : (snapshot.locked ? "Secured" : "Unlocked")

        return HStack(spacing: 11) {
            Image(systemName: snapshot.anyOpeningAjar ? "exclamationmark.triangle.fill" : "thermometer.medium")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(snapshot.anyOpeningAjar ? DuoGlassPalette.amber : DuoGlassPalette.velvetBright)

            VStack(alignment: .leading, spacing: 2) {
                Text("CABIN & SECURITY")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
                Text("\(tempLabel) · \(doorStatus)")
                    .font(.system(size: compact ? 12.5 : 14, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            Spacer(minLength: 6)
            if let aux {
                Text(aux)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.70))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .liquidGlassCard(cornerRadius: 18, tint: DuoGlassPalette.velvetCrimson, tintOpacity: 0.05)
    }

    private func richBatteryCard() -> some View {
        let socVal = (snapshot.effectiveSocPct ?? 0) / 100.0
        let volt = snapshot.packVoltageV.map { String(format: "%.1f V", $0) } ?? "-- V"
        let kw = snapshot.powerKw.map { String(format: "%+.1f kW", $0) } ?? "0.0 kW"
        let delta = snapshot.cellDeltaMv.map { "\($0) mV" } ?? "-- mV"

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("800V BATTERY", systemImage: "bolt.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(accentColor)
                Spacer()
                Text(kw)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(snapshot.charging ? DuoGlassPalette.emerald : .white.opacity(0.85))
            }

            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(LinearGradient(colors: [accentColor, DuoGlassPalette.emerald], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, barGeo.size.width * min(max(socVal, 0), 1)))
                }
            }
            .frame(height: 6)

            HStack {
                Text(volt).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.82))
                Spacer()
                Text("Δ \(delta)").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.65))
                Spacer()
                Text("Precond: \(snapshot.preconditioningMode.title)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .liquidGlassCard(cornerRadius: 20, tint: accentColor, tintOpacity: 0.055)
    }

    private func richClimateCard() -> some View {
        let cabin = snapshot.cabinTempF.map { "\(Int($0.rounded()))°F" } ?? "--°F"
        let target = "\(Int(snapshot.targetTempF.rounded()))°F"

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("CLIMATE & SEATS", systemImage: "wind")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(DuoGlassPalette.velvetBright)
                Spacer()
                Text(snapshot.climateOn ? "ACTIVE" : "STANDBY")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(snapshot.climateOn ? DuoGlassPalette.emerald : .white.opacity(0.5))
            }

            HStack(alignment: .firstTextBaseline) {
                Text(cabin)
                    .font(.system(size: 24, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
                Text(target)
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                Spacer()
            }

            HStack(spacing: 10) {
                Label("Drv L\(snapshot.driverSeatHeat)", systemImage: "flame.fill")
                    .font(.caption2)
                    .foregroundStyle(snapshot.driverSeatHeat > 0 ? DuoGlassPalette.amber : .white.opacity(0.55))
                Label("Pas L\(snapshot.passengerSeatHeat)", systemImage: "flame")
                    .font(.caption2)
                    .foregroundStyle(snapshot.passengerSeatHeat > 0 ? DuoGlassPalette.amber : .white.opacity(0.55))
                Spacer()
                if snapshot.steeringWheelHeat {
                    Image(systemName: "steeringwheel")
                        .font(.caption2)
                        .foregroundStyle(DuoGlassPalette.amber)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .liquidGlassCard(cornerRadius: 20, tint: DuoGlassPalette.velvetCrimson, tintOpacity: 0.055)
    }

    private func slimPackStrip() -> some View {
        let volt = snapshot.packVoltageV.map { String(format: "%.0fV", $0) } ?? "--V"
        let kw = snapshot.powerKw.map { String(format: "%+.1f kW", $0) } ?? "0.0 kW"
        return slimGlassStrip(
            eyebrow: "800V PACK",
            value: volt,
            detail: kw,
            accent: accentColor
        )
    }

    private func slimChargeLimitStrip() -> some View {
        slimGlassStrip(
            eyebrow: "CHARGE LIMIT",
            value: "DC \(snapshot.chargeLimitDC)%",
            detail: "AC \(snapshot.chargeLimitAC)% · \(snapshot.preconditioningMode.title)",
            accent: DuoGlassPalette.emerald
        )
    }

    private func slimClimateStrip() -> some View {
        let target = "\(Int(snapshot.targetTempF.rounded()))°F"
        let valueText: String = {
            if snapshot.climateOn { return "\(target) On" }
            if let cabin = snapshot.cabinTempF { return "\(Int(cabin.rounded()))°F" }
            return "\(target) Set"
        }()
        return slimGlassStrip(
            eyebrow: "CLIMATE",
            value: valueText,
            detail: "Drv L\(snapshot.driverSeatHeat) · Pas L\(snapshot.passengerSeatHeat)",
            accent: DuoGlassPalette.velvetBright
        )
    }

    private func slimSecurityStrip() -> some View {
        let state = snapshot.anyOpeningAjar ? "Ajar" : (snapshot.locked ? "Locked" : "Unlocked")
        return slimGlassStrip(
            eyebrow: "SECURITY",
            value: state,
            detail: snapshot.trunkOpen ? "Trunk Open" : (snapshot.anyDoorOpen ? "Door Open" : "All Closed"),
            accent: snapshot.anyOpeningAjar ? DuoGlassPalette.amber : DuoGlassPalette.emerald
        )
    }

    private func slimTPMSLinkStrip() -> some View {
        let tpmsText: String = {
            if let fl = snapshot.tpmsPsi.fl, let fr = snapshot.tpmsPsi.fr {
                return "\(Int(fl.rounded()))/\(Int(fr.rounded())) PSI"
            }
            return snapshot.aux12vV.map { String(format: "12V %.1fV", $0) } ?? "--"
        }()
        let linkText = snapshot.bridgeConnected ? "HU Synced" : (snapshot.dongleConnected ? "OBD Live" : "Standby")
        return slimGlassStrip(
            eyebrow: "TPMS · LINK",
            value: tpmsText,
            detail: linkText,
            accent: snapshot.tpmsPsi.hasLowPressure() ? DuoGlassPalette.amber : accentColor
        )
    }

    private func slimGlassStrip(eyebrow: String, value: String, detail: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle().fill(accent).frame(width: 5, height: 5)
                Text(eyebrow)
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.54))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.80)
            Text(detail)
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .liquidGlassCard(cornerRadius: 14, tint: accent, tintOpacity: 0.045)
    }

    // MARK: - Remote Command Handlers

    private func performLock() {
        runRemoteAction(id: "orb_lock", sendingLabel: "Sending Lock to IONIQ 6...") {
            try await blueLink.lock(requireBiometrics: false)
            vehicleState.applyLocalMutation { $0.locked = true }
            return "IONIQ 6 Locked"
        }
    }

    private func performUnlock() {
        runRemoteAction(id: "orb_unlock", sendingLabel: "Sending Unlock to IONIQ 6...") {
            try await blueLink.unlock(requireBiometrics: true)
            vehicleState.applyLocalMutation { $0.locked = false }
            return "IONIQ 6 Unlocked (Handles Extended)"
        }
    }

    private func performHonkLights() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        lampPulseToken += 1
        guard blueLink.isSignedIn else {
            onToast("Lamp Wake Preview · Sign in to BlueLink for remote Horn & Lights", false)
            return
        }
        runRemoteAction(id: "orb_lights", sendingLabel: "Flashing Lights & Horn...") {
            try await blueLink.honkAndLights()
            return "Honk & Lights Sent"
        }
    }

    private func performClimateToggle() {
        let turnOn = !snapshot.climateOn
        runRemoteAction(id: "orb_climate", sendingLabel: turnOn ? "Starting Remote Climate..." : "Stopping Remote Climate...") {
            if turnOn {
                let req = BlueLinkClimateRequest(
                    targetTempF: snapshot.targetTempF,
                    defrostFront: snapshot.defrostFront,
                    defrostRear: snapshot.defrostRear,
                    steeringWheelHeat: snapshot.steeringWheelHeat,
                    driverSeatHeat: snapshot.driverSeatHeat,
                    passengerSeatHeat: snapshot.passengerSeatHeat
                )
                try await blueLink.startClimate(req, requireBiometrics: false)
                vehicleState.applyLocalMutation { $0.climateOn = true }
                return "Climate Started (\(Int(snapshot.targetTempF.rounded()))°F)"
            } else {
                try await blueLink.stopClimate()
                vehicleState.applyLocalMutation { $0.climateOn = false }
                return "Climate Stopped"
            }
        }
    }

    private func performCycleDriverSeat() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let nextLevel = VehicleSnapshot.nextSeatHeatLevel(from: snapshot.driverSeatHeat)
        vehicleState.applyLocalMutation { $0.driverSeatHeat = nextLevel }
        let label = nextLevel == 0 ? "Off" : "Level \(nextLevel)"
        if blueLink.isSignedIn && snapshot.climateOn {
            runRemoteAction(id: "orb_seats", sendingLabel: "Updating Heated Seat...") {
                let req = BlueLinkClimateRequest(
                    targetTempF: snapshot.targetTempF,
                    defrostFront: snapshot.defrostFront,
                    defrostRear: snapshot.defrostRear,
                    steeringWheelHeat: snapshot.steeringWheelHeat,
                    driverSeatHeat: nextLevel,
                    passengerSeatHeat: snapshot.passengerSeatHeat
                )
                try await blueLink.startClimate(req, requireBiometrics: false)
                return "Driver Heated Seat → \(label)"
            }
        } else {
            onToast("Driver Heated Seat Preset → \(label)", false)
        }
    }

    private func performToggleCharge() {
        let shouldStop = snapshot.charging
        runRemoteAction(id: "orb_charge", sendingLabel: shouldStop ? "Stopping Remote Charging..." : "Starting Remote Charging...") {
            if shouldStop {
                try await blueLink.stopCharge()
                vehicleState.applyLocalMutation { $0.charging = false }
                return "Remote Charging Stopped"
            } else {
                try await blueLink.startCharge()
                vehicleState.applyLocalMutation { $0.charging = true }
                return "Remote Charging Started"
            }
        }
    }

    private func runRemoteAction(
        id: String,
        sendingLabel: String,
        operation: @escaping @MainActor () async throws -> String
    ) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard blueLink.isSignedIn else {
            onOpenBlueLinkSignIn()
            return
        }
        guard pendingActionID == nil else {
            onToast("Waiting for previous command to finish...", true)
            return
        }
        pendingActionID = id
        if !sendingLabel.isEmpty {
            onToast(sendingLabel, false)
        }
        Task {
            defer { pendingActionID = nil }
            do {
                let msg = try await operation()
                onToast(msg, false)
            } catch {
                onToast(error.localizedDescription, true)
            }
        }
    }
}
