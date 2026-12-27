import MapKit
import SwiftUI
import UIKit

// MARK: - 1. Charge Tab (800V Curve, Limits, Preconditioning, Temps, 192 Cells)

@MainActor
struct ChargeTabView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var vehicleState: VehicleStateFusion
    @ObservedObject var chargingRecorder: ChargingCurveRecorder
    @ObservedObject var blueLink: BlueLinkClient
    let onToast: (String, Bool) -> Void

    @State private var draftACLimit: Double = 80
    @State private var draftDCLimit: Double = 80
    @State private var limitsDirty: Bool = false
    @State private var isApplyingLimits: Bool = false

    private var snapshot: VehicleSnapshot { vehicleState.snapshot }
    private var accentColor: Color { Color(hex: snapshot.theme.accentHex, fallback: DuoGlassPalette.iceCyan) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                tabHeader(
                    eyebrow: "800V E-GMP ARCHITECTURE",
                    title: "Charging & Battery",
                    trailing: snapshot.effectiveSocPct.map { String(format: "%.1f%%", $0) } ?? "--%"
                )

                chargingCurveCard
                chargeLimitsCard
                preconditioningCard
                moduleTempsCard
                cellVoltageCard
                packHealthFooterCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .onAppear {
            draftACLimit = Double(snapshot.chargeLimitAC)
            draftDCLimit = Double(snapshot.chargeLimitDC)
        }
        .onChange(of: snapshot.chargeLimitAC) { val in
            if !limitsDirty { draftACLimit = Double(val) }
        }
        .onChange(of: snapshot.chargeLimitDC) { val in
            if !limitsDirty { draftDCLimit = Double(val) }
        }
    }

    private var chargingCurveCard: some View {
        let liveSamples = chargingRecorder.displayCurveSamples
        let isDemo = liveSamples.count < 2
        let points: [(soc: Double, kw: Double)] = isDemo
            ? Self.referenceEGMP800VCurve
            : liveSamples.map { ($0.socPct, $0.powerKw) }

        let peakKw = isDemo
            ? 234.0
            : (chargingRecorder.livePeakKw ?? points.map(\.kw).max() ?? 0.0)
        let energyKwh = isDemo
            ? nil
            : (chargingRecorder.liveEnergyAddedKwh ?? snapshot.energyAddedKwh)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isDemo ? "800V POWER CURVE · REFERENCE" : (chargingRecorder.activeSession != nil ? "LIVE 800V CHARGING CURVE" : "LAST CHARGING SESSION"))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(isDemo ? .white.opacity(0.60) : DuoGlassPalette.emerald)
                    Text(String(format: "Peak %.0f kW", peakKw) + (energyKwh.map { String(format: " · +%.1f kWh", $0) } ?? " · 10→80% in 18m"))
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                Spacer()
                if blueLink.isSignedIn {
                    Button {
                        toggleRemoteCharge()
                    } label: {
                        Label(snapshot.charging ? "Stop" : "Start", systemImage: snapshot.charging ? "stop.fill" : "bolt.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill((snapshot.charging ? DuoGlassPalette.velvetBright : DuoGlassPalette.emerald).opacity(0.22))
                            )
                            .overlay(
                                Capsule().strokeBorder((snapshot.charging ? DuoGlassPalette.velvetBright : DuoGlassPalette.emerald).opacity(0.55), lineWidth: 0.8)
                            )
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }

            ChargingCurveCanvas(
                points: points,
                currentSoc: snapshot.effectiveSocPct,
                accentColor: accentColor,
                isDemo: isDemo
            )
            .frame(height: 155)

            HStack {
                Text("10%").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Text("50%").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Text("80%").font(.caption2.monospacedDigit()).foregroundStyle(accentColor.opacity(0.8))
                Spacer()
                Text("100%").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.06)
    }

    private var chargeLimitsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CHARGE LIMITS")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                if limitsDirty {
                    Button {
                        applyChargeLimits()
                    } label: {
                        HStack(spacing: 5) {
                            if isApplyingLimits { ProgressView().scaleEffect(0.7).tint(.white) }
                            Text("Apply Limits")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(accentColor.opacity(0.25)))
                        .overlay(Capsule().strokeBorder(accentColor.opacity(0.65), lineWidth: 0.8))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(isApplyingLimits)
                }
            }

            VStack(spacing: 10) {
                limitSliderRow(title: "DC Fast Charge", value: $draftDCLimit, tint: accentColor)
                limitSliderRow(title: "AC Home / Level 2", value: $draftACLimit, tint: DuoGlassPalette.emerald)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    private func limitSliderRow(title: String, value: Binding<Double>, tint: Color) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Text("\(Int(value.wrappedValue))%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(tint)
            }
            Slider(value: value, in: 50...100, step: 10) { _ in
                limitsDirty = true
            }
            .tint(tint)
        }
    }

    private var preconditioningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("BATTERY PRECONDITIONING", systemImage: "thermometer.sun.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.62))
                Spacer()
                if snapshot.preconditioningActive {
                    Text("HEATING PACK")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(DuoGlassPalette.amber)
                }
            }

            Picker("Preconditioning", selection: Binding(
                get: { snapshot.preconditioningMode },
                set: { newMode in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    coordinator.setPreconditioningMode(newMode)
                    onToast("Preconditioning → \(newMode.title)", false)
                }
            )) {
                ForEach(PreconditioningMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: DuoGlassPalette.amber, tintOpacity: 0.045)
    }

    private var moduleTempsCard: some View {
        let temps = snapshot.moduleTempsC.isEmpty
            ? [snapshot.tempMinC, snapshot.tempMaxC, snapshot.tempInletC, snapshot.heaterTempC].compactMap { $0 }
            : snapshot.moduleTempsC

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("5-MODULE BATTERY TEMPS")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text("Inlet \(snapshot.tempInletC.map { String(format: "%.0f°C", $0) } ?? "--°C") · Heater \(snapshot.heaterTempC.map { String(format: "%.0f°C", $0) } ?? "--°C")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
            }

            HStack(spacing: 8) {
                ForEach(0..<5, id: \.self) { idx in
                    let val: Double? = idx < temps.count ? temps[idx] : nil
                    let normalized = val.map { min(max(($0 + 10.0) / 65.0, 0.08), 1.0) } ?? 0.35
                    let barColor: Color = {
                        guard let v = val else { return .white.opacity(0.25) }
                        if v >= 40 { return DuoGlassPalette.velvetBright }
                        if v >= 20 { return DuoGlassPalette.emerald }
                        return accentColor
                    }()

                    VStack(spacing: 6) {
                        Text(val.map { String(format: "%.0f°", $0) } ?? "--")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                        GeometryReader { g in
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08))
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(barColor.opacity(0.85))
                                    .frame(height: g.size.height * normalized)
                            }
                        }
                        .frame(height: 54)
                        Text("M\(idx + 1)")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    private var cellVoltageCard: some View {
        let minV = snapshot.cellMinV
        let maxV = snapshot.cellMaxV
        let delta = snapshot.cellDeltaMv
        let cells = snapshot.cellsV

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("192-CELL VOLTAGE BALANCE")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text(delta.map { "Δ \($0) mV" } ?? "Δ -- mV")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle((delta ?? 0) <= 30 ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
            }

            HStack(spacing: 12) {
                miniStat("Cell Min", minV.map { String(format: "%.3f V", $0) } ?? "--")
                miniStat("Cell Max", maxV.map { String(format: "%.3f V", $0) } ?? "--")
                miniStat("Sampled", cells.isEmpty ? "Standby" : "\(cells.count) cells")
            }

            CellDistributionCanvas(cellsV: cells, minV: minV ?? 3.90, maxV: maxV ?? 3.96, accentColor: accentColor)
                .frame(height: 68)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.045)
    }

    private var packHealthFooterCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("12V AUXILIARY")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.55))
                Text(snapshot.aux12vV.map { String(format: "%.2f V", $0) } ?? "-- V")
                    .font(.title3.monospacedDigit().weight(.light))
                    .foregroundStyle((snapshot.aux12vV ?? 13.0) < 12.1 ? DuoGlassPalette.amber : DuoGlassPalette.emerald)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .liquidGlassCard(cornerRadius: 18, tint: DuoGlassPalette.emerald, tintOpacity: 0.04)

            VStack(alignment: .leading, spacing: 4) {
                Text("BATTERY SOH")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.55))
                Text(snapshot.sohPct.map { String(format: "%.1f%%", $0) } ?? "--%")
                    .font(.title3.monospacedDigit().weight(.light))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .liquidGlassCard(cornerRadius: 18, tint: accentColor, tintOpacity: 0.04)
        }
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.55))
            Text(value).font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func applyChargeLimits() {
        let ac = Int(draftACLimit.rounded())
        let dc = Int(draftDCLimit.rounded())
        vehicleState.applyLocalMutation {
            $0.chargeLimitAC = ac
            $0.chargeLimitDC = dc
        }
        guard blueLink.isSignedIn else {
            limitsDirty = false
            onToast("Saved locally (AC \(ac)% / DC \(dc)%) · Sign in to BlueLink to push to car", false)
            return
        }
        isApplyingLimits = true
        Task {
            defer {
                isApplyingLimits = false
                limitsDirty = false
            }
            do {
                try await blueLink.setChargeLimits(ac: ac, dc: dc)
                onToast("Charge Limits Updated (AC \(ac)% / DC \(dc)%)", false)
            } catch {
                onToast(error.localizedDescription, true)
            }
        }
    }

    private func toggleRemoteCharge() {
        Task {
            do {
                if snapshot.charging {
                    try await blueLink.stopCharge()
                    onToast("Stop Charging Sent", false)
                } else {
                    try await blueLink.startCharge()
                    onToast("Start Charging Sent", false)
                }
            } catch {
                onToast(error.localizedDescription, true)
            }
        }
    }

    /// Typical IONIQ 6 77.4 kWh E-GMP 800V DC fast-charge curve shown cleanly until first session records.
    private static let referenceEGMP800VCurve: [(soc: Double, kw: Double)] = [
        (10, 224), (20, 232), (30, 234), (40, 230), (50, 226),
        (60, 195), (70, 168), (80, 128), (85, 58), (90, 42), (95, 24)
    ]
}

private struct ChargingCurveCanvas: View {
    let points: [(soc: Double, kw: Double)]
    let currentSoc: Double?
    let accentColor: Color
    let isDemo: Bool

    var body: some View {
        Canvas { ctx, size in
            guard points.count >= 2 else { return }
            let padTop: CGFloat = 14
            let padBottom: CGFloat = 10
            let w = size.width
            let h = max(size.height - padTop - padBottom, 20)
            let maxKw = max(250.0, (points.map(\.kw).max() ?? 240.0) * 1.1)

            // Horizontal hairline grid (50, 125, 200 kW)
            for kwGrid in [50.0, 125.0, 200.0] {
                let y = padTop + h * (1.0 - CGFloat(kwGrid / maxKw))
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: w, y: y))
                ctx.stroke(line, with: .color(.white.opacity(0.08)), style: StrokeStyle(lineWidth: 0.7, dash: [4, 4]))
            }

            let sorted = points.sorted { $0.soc < $1.soc }
            let coords: [CGPoint] = sorted.map { pt in
                let x = CGFloat(min(max(pt.soc, 0), 100) / 100.0) * w
                let y = padTop + h * (1.0 - CGFloat(min(max(pt.kw, 0), maxKw) / maxKw))
                return CGPoint(x: x, y: y)
            }

            var strokePath = Path()
            strokePath.move(to: coords[0])
            for idx in 1..<coords.count {
                let prev = coords[idx - 1]
                let curr = coords[idx]
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                strokePath.addQuadCurve(to: mid, control: prev)
            }
            if let last = coords.last {
                strokePath.addLine(to: last)
            }

            // Fill gradient under curve
            var fillPath = strokePath
            if let last = coords.last, let first = coords.first {
                fillPath.addLine(to: CGPoint(x: last.x, y: size.height))
                fillPath.addLine(to: CGPoint(x: first.x, y: size.height))
                fillPath.closeSubpath()
            }

            let grad = Gradient(colors: [
                accentColor.opacity(isDemo ? 0.28 : 0.42),
                DuoGlassPalette.velvetCrimson.opacity(0.14),
                Color.clear
            ])
            ctx.fill(fillPath, with: .linearGradient(grad, startPoint: CGPoint(x: 0, y: padTop), endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(
                strokePath,
                with: .linearGradient(
                    Gradient(colors: [accentColor, DuoGlassPalette.emerald]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: w, y: 0)
                ),
                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
            )

            // Current SoC vertical marker
            if let soc = currentSoc {
                let x = CGFloat(min(max(soc, 0), 100) / 100.0) * w
                var marker = Path()
                marker.move(to: CGPoint(x: x, y: padTop))
                marker.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(marker, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
    }
}

private struct CellDistributionCanvas: View {
    let cellsV: [Double]
    let minV: Double
    let maxV: Double
    let accentColor: Color

    var body: some View {
        Canvas { ctx, size in
            // Downsample 192 cells cleanly to 48 razor-sharp glass bars (or flat balanced baseline when awaiting sweep)
            let barCount = 48
            let step = max(1, cellsV.count / barCount)
            let lo = min(minV, 3.85) - 0.02
            let hi = max(maxV, lo + 0.08) + 0.02
            let barW = max(2.0, (size.width / CGFloat(barCount)) - 2.0)

            for i in 0..<barCount {
                let v: Double
                if !cellsV.isEmpty {
                    let start = min(i * step, cellsV.count - 1)
                    let end = min(start + step, cellsV.count)
                    let slice = cellsV[start..<end]
                    v = slice.reduce(0, +) / Double(max(slice.count, 1))
                } else {
                    // Subtle flat balanced placeholder at ~72% height
                    v = lo + (hi - lo) * 0.72
                }
                let norm = CGFloat(min(max((v - lo) / max(hi - lo, 0.01), 0.12), 1.0))
                let barH = size.height * norm
                let rect = CGRect(
                    x: CGFloat(i) * (size.width / CGFloat(barCount)),
                    y: size.height - barH,
                    width: barW,
                    height: barH
                )
                let color = cellsV.isEmpty ? Color.white.opacity(0.18) : accentColor.opacity(0.82)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
            }
        }
    }
}

// MARK: - 2. Climate Tab

@MainActor
struct ClimateTabView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var vehicleState: VehicleStateFusion
    @ObservedObject var blueLink: BlueLinkClient
    let onOpenBlueLinkSignIn: () -> Void
    let onToast: (String, Bool) -> Void

    @State private var targetTempF: Double = 70
    @State private var defrostFront: Bool = false
    @State private var defrostRear: Bool = false
    @State private var steeringHeat: Bool = false
    @State private var driverSeat: Int = 0
    @State private var passengerSeat: Int = 0
    @State private var isSending: Bool = false

    private var snapshot: VehicleSnapshot { vehicleState.snapshot }
    private var accentColor: Color { Color(hex: snapshot.theme.accentHex, fallback: DuoGlassPalette.iceCyan) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                tabHeader(
                    eyebrow: "REMOTE CABIN COMFORT",
                    title: "Climate Control",
                    trailing: snapshot.climateOn ? "ACTIVE" : "OFF"
                )

                tempStepperCard
                heatedSeatsCard
                defrostTogglesCard
                primaryClimateButton
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .onAppear {
            syncDraftFromSnapshot()
        }
    }

    private var tempStepperCard: some View {
        let warm = targetTempF >= 72
        let glowColor = warm ? DuoGlassPalette.amber : accentColor
        let headerText: String = {
            if let cabin = snapshot.cabinTempF {
                return "CABIN \(Int(cabin.rounded()))°F · TARGET TEMPERATURE"
            }
            return "TARGET CABIN TEMPERATURE"
        }()

        return VStack(spacing: 14) {
            Text(headerText)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(1.3)
                .foregroundStyle(.white.opacity(0.58))
                .lineLimit(1)
                .minimumScaleFactor(0.80)

            HStack(spacing: 22) {
                stepperOrb(icon: "minus", enabled: targetTempF > 62) {
                    targetTempF = max(62, targetTempF - 1)
                    vehicleState.applyLocalMutation { $0.targetTempF = targetTempF }
                }

                VStack(spacing: 2) {
                    Text("\(Int(targetTempF.rounded()))°")
                        .font(.system(size: 58, weight: .ultraLight, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .numericContentTransitionIfAvailable()
                    Text("FAHRENHEIT")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .tracking(1.6)
                        .foregroundStyle(glowColor)
                        .lineLimit(1)
                }
                .frame(minWidth: 96)

                stepperOrb(icon: "plus", enabled: targetTempF < 82) {
                    targetTempF = min(82, targetTempF + 1)
                    vehicleState.applyLocalMutation { $0.targetTempF = targetTempF }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 14)
        .liquidGlassCard(cornerRadius: 24, tint: glowColor, tintOpacity: 0.07)
    }

    private func stepperOrb(icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.white.opacity(enabled ? 0.92 : 0.3))
                .frame(width: 52, height: 52)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var heatedSeatsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("FRONT HEATED SEATS")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(1.3)
                .foregroundStyle(.white.opacity(0.6))

            HStack(spacing: 12) {
                seatHeatTile(title: "Driver", level: driverSeat) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    driverSeat = VehicleSnapshot.nextSeatHeatLevel(from: driverSeat)
                    vehicleState.applyLocalMutation { $0.driverSeatHeat = driverSeat }
                }
                seatHeatTile(title: "Passenger", level: passengerSeat) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    passengerSeat = VehicleSnapshot.nextSeatHeatLevel(from: passengerSeat)
                    vehicleState.applyLocalMutation { $0.passengerSeatHeat = passengerSeat }
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: DuoGlassPalette.velvetCrimson, tintOpacity: 0.05)
    }

    private func seatHeatTile(title: String, level: Int, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(level > 0 ? DuoGlassPalette.amber : .white.opacity(0.35))
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(level == 0 ? "Off" : "L\(level)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(level > 0 ? DuoGlassPalette.amber : .white.opacity(0.5))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                HStack(spacing: 5) {
                    ForEach(1...3, id: \.self) { bar in
                        Capsule()
                            .fill(bar <= level ? DuoGlassPalette.amber : Color.white.opacity(0.12))
                            .frame(height: 5)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder((level > 0 ? DuoGlassPalette.amber : Color.white).opacity(level > 0 ? 0.45 : 0.12), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private var defrostTogglesCard: some View {
        VStack(spacing: 10) {
            glassToggleRow(icon: "windshield.front.and.heat.waves", title: "Front Windshield Defrost", isOn: $defrostFront)
            Divider().background(Color.white.opacity(0.10))
            glassToggleRow(icon: "windshield.rear.and.heat.waves", title: "Rear Window & Mirrors", isOn: $defrostRear)
            Divider().background(Color.white.opacity(0.10))
            glassToggleRow(icon: "steeringwheel", title: "Heated Steering Wheel", isOn: $steeringHeat)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    private func glassToggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
        }
        .tint(accentColor)
    }

    private var primaryClimateButton: some View {
        let isRunning = snapshot.climateOn
        return Button {
            sendClimateCommand(start: !isRunning)
        } label: {
            HStack(spacing: 10) {
                if isSending {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: isRunning ? "stop.circle.fill" : "fanblades.fill")
                        .font(.system(size: 18, weight: .medium))
                }
                Text(isRunning ? "Stop Remote Climate" : "Start Remote Climate (\(Int(targetTempF.rounded()))°F)")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .liquidGlassCard(
                cornerRadius: 20,
                tint: isRunning ? DuoGlassPalette.velvetBright : accentColor,
                tintOpacity: 0.22,
                highlightBorder: isRunning ? DuoGlassPalette.velvetBright : accentColor
            )
        }
        .buttonStyle(.plain)
        .disabled(isSending)
    }

    private func syncDraftFromSnapshot() {
        targetTempF = snapshot.targetTempF
        defrostFront = snapshot.defrostFront
        defrostRear = snapshot.defrostRear
        steeringHeat = snapshot.steeringWheelHeat
        driverSeat = snapshot.driverSeatHeat
        passengerSeat = snapshot.passengerSeatHeat
    }

    private func sendClimateCommand(start: Bool) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        guard blueLink.isSignedIn else {
            onOpenBlueLinkSignIn()
            return
        }
        isSending = true
        Task {
            defer { isSending = false }
            do {
                if start {
                    let req = BlueLinkClimateRequest(
                        targetTempF: targetTempF,
                        defrostFront: defrostFront,
                        defrostRear: defrostRear,
                        steeringWheelHeat: steeringHeat,
                        driverSeatHeat: driverSeat,
                        passengerSeatHeat: passengerSeat
                    )
                    try await blueLink.startClimate(req, requireBiometrics: false)
                    vehicleState.applyLocalMutation {
                        $0.climateOn = true
                        $0.targetTempF = targetTempF
                        $0.defrostFront = defrostFront
                        $0.defrostRear = defrostRear
                        $0.steeringWheelHeat = steeringHeat
                        $0.driverSeatHeat = driverSeat
                        $0.passengerSeatHeat = passengerSeat
                    }
                    onToast("Remote Climate Started (\(Int(targetTempF.rounded()))°F)", false)
                } else {
                    try await blueLink.stopClimate()
                    vehicleState.applyLocalMutation { $0.climateOn = false }
                    onToast("Remote Climate Stopped", false)
                }
            } catch {
                onToast(error.localizedDescription, true)
            }
        }
    }
}

// MARK: - 3. Map & Security Tab

@MainActor
struct MapSecurityTabView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var vehicleState: VehicleStateFusion
    @ObservedObject var blueLink: BlueLinkClient
    let onOpenBlueLinkSignIn: () -> Void
    let onToast: (String, Bool) -> Void

    private var snapshot: VehicleSnapshot { vehicleState.snapshot }
    private var accentColor: Color { Color(hex: snapshot.theme.accentHex, fallback: DuoGlassPalette.iceCyan) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                tabHeader(
                    eyebrow: "LOCATION & PERIMETER",
                    title: "Map & Security",
                    trailing: snapshot.locked ? "LOCKED" : "UNLOCKED"
                )

                mapCard
                openingsStatusCard
                tpmsDiagramCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var mapCard: some View {
        let hasGPS = (snapshot.latitude != nil && snapshot.longitude != nil)
        let lat = snapshot.latitude ?? 37.3346
        let lon = snapshot.longitude ?? -122.0090

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(hasGPS ? "LIVE VEHICLE GPS" : "GPS STANDBY", systemImage: "location.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(hasGPS ? DuoGlassPalette.emerald : .white.opacity(0.6))
                Spacer()
                if hasGPS {
                    Button("Apple Maps") {
                        let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                        item.name = "IONIQ 6"
                        item.openInMaps()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                }
            }

            CarLocationMapView(latitude: lat, longitude: lon, hasLiveFix: hasGPS)
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                )

            HStack {
                Text(hasGPS ? String(format: "%.5f, %.5f", lat, lon) : "Refresh BlueLink status to sync vehicle GPS")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
                if blueLink.isSignedIn {
                    Button("Refresh") {
                        Task {
                            await coordinator.refreshBlueLinkStatus(forceRemote: true)
                            onToast("Vehicle GPS & Status Refreshed", false)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.05)
    }

    private struct OpeningStatusItem: Identifiable {
        let id: String
        let label: String
        let statusText: String
        let dotColor: Color
        let highlightText: Bool
    }

    private var openingsStatusCard: some View {
        let portText: String = {
            if snapshot.charging { return "Charging" }
            if snapshot.chargePortOpen { return "Plugged / Open" }
            return "Closed"
        }()
        let portColor: Color = snapshot.charging ? DuoGlassPalette.emerald : (snapshot.chargePortOpen ? accentColor : DuoGlassPalette.emerald)

        let items: [OpeningStatusItem] = [
            OpeningStatusItem(id: "locks", label: "Locks", statusText: snapshot.locked ? "Locked" : "Unlocked", dotColor: snapshot.locked ? DuoGlassPalette.emerald : DuoGlassPalette.amber, highlightText: !snapshot.locked),
            OpeningStatusItem(id: "fl", label: "Front Left", statusText: snapshot.doorFL ? "Open" : "Closed", dotColor: snapshot.doorFL ? DuoGlassPalette.amber : DuoGlassPalette.emerald, highlightText: snapshot.doorFL),
            OpeningStatusItem(id: "fr", label: "Front Right", statusText: snapshot.doorFR ? "Open" : "Closed", dotColor: snapshot.doorFR ? DuoGlassPalette.amber : DuoGlassPalette.emerald, highlightText: snapshot.doorFR),
            OpeningStatusItem(id: "rl", label: "Rear Left", statusText: snapshot.doorRL ? "Open" : "Closed", dotColor: snapshot.doorRL ? DuoGlassPalette.amber : DuoGlassPalette.emerald, highlightText: snapshot.doorRL),
            OpeningStatusItem(id: "rr", label: "Rear Right", statusText: snapshot.doorRR ? "Open" : "Closed", dotColor: snapshot.doorRR ? DuoGlassPalette.amber : DuoGlassPalette.emerald, highlightText: snapshot.doorRR),
            OpeningStatusItem(id: "trunk", label: "Trunk", statusText: snapshot.trunkOpen ? "Open" : "Closed", dotColor: snapshot.trunkOpen ? DuoGlassPalette.amber : DuoGlassPalette.emerald, highlightText: snapshot.trunkOpen),
            OpeningStatusItem(id: "hood", label: "Hood", statusText: snapshot.hoodOpen ? "Open" : "Closed", dotColor: snapshot.hoodOpen ? DuoGlassPalette.amber : DuoGlassPalette.emerald, highlightText: snapshot.hoodOpen),
            OpeningStatusItem(id: "port", label: "Charge Port", statusText: portText, dotColor: portColor, highlightText: snapshot.chargePortOpen || snapshot.charging)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("DOORS, TRUNK & LOCKS")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(1.3)
                .foregroundStyle(.white.opacity(0.6))

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(item.dotColor)
                                .frame(width: 7, height: 7)
                            Text(item.label)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .minimumScaleFactor(0.80)
                        }
                        Text(item.statusText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(item.highlightText ? item.dotColor : .white.opacity(0.58))
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                            .padding(.leading, 13)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    private var tpmsDiagramCard: some View {
        let hasAny = snapshot.tpmsPsi.hasAnyReading
        let statusLabel = !hasAny ? "AWAITING TELEMETRY" : (snapshot.tpmsPsi.hasLowPressure() ? "LOW TIRE ALERT" : "NOMINAL")
        let statusColor: Color = !hasAny ? .white.opacity(0.45) : (snapshot.tpmsPsi.hasLowPressure() ? DuoGlassPalette.amber : DuoGlassPalette.emerald)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("4-CORNER TPMS PRESSURE")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
                Spacer()
                Text(statusLabel)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }

            HStack(spacing: 14) {
                VStack(spacing: 14) {
                    tpmsCorner("FL", psi: snapshot.tpmsPsi.fl)
                    tpmsCorner("RL", psi: snapshot.tpmsPsi.rl)
                }

                // Minimalist top-down silhouette
                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [DuoGlassPalette.velvetBright.opacity(0.7), accentColor.opacity(0.5)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.5
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .fill(DuoGlassPalette.velvetCrimson.opacity(0.18))
                        )
                        .frame(width: 74, height: 126)

                    Image(systemName: "car.top.door.front.left.and.front.right.open")
                        .font(.system(size: 22, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.28))
                }

                VStack(spacing: 14) {
                    tpmsCorner("FR", psi: snapshot.tpmsPsi.fr)
                    tpmsCorner("RR", psi: snapshot.tpmsPsi.rr)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    private func tpmsCorner(_ code: String, psi: Double?) -> some View {
        let low = (psi ?? 36.0) < 31.0
        return VStack(spacing: 2) {
            Text(code)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
            Text(psi.map { "\(Int($0.rounded())) PSI" } ?? "-- PSI")
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(low ? DuoGlassPalette.amber : .white)
        }
        .frame(width: 82, height: 48)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder((low ? DuoGlassPalette.amber : Color.white).opacity(low ? 0.65 : 0.12), lineWidth: 0.8)
        )
    }
}

/// Dark-mode luxury MKMapView wrapper compatible cleanly with iOS 16, 17, and 18 (zero deprecation warnings).
private struct CarLocationMapView: UIViewRepresentable {
    let latitude: Double
    let longitude: Double
    let hasLiveFix: Bool

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.overrideUserInterfaceStyle = .dark
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        map.delegate = context.coordinator
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let key = String(format: "%.5f,%.5f,%@", latitude, longitude, hasLiveFix ? "1" : "0")
        guard context.coordinator.lastKey != key else { return }
        context.coordinator.lastKey = key

        let coord = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let region = MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)
        )
        map.setRegion(region, animated: true)

        map.removeAnnotations(map.annotations)
        let pin = MKPointAnnotation()
        pin.coordinate = coord
        pin.title = hasLiveFix ? "IONIQ 6" : "IONIQ 6 (Awaiting GPS)"
        map.addAnnotation(pin)
    }

    func makeCoordinator() -> MapCoordinator { MapCoordinator() }

    final class MapCoordinator: NSObject, MKMapViewDelegate {
        var lastKey: String = ""

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let id = "ioniq6Pin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
            view.annotation = annotation
            view.markerTintColor = UIColor(red: 0.84, green: 0.16, blue: 0.28, alpha: 1.0)
            view.glyphImage = UIImage(systemName: "car.fill")
            view.displayPriority = .required
            return view
        }
    }
}

// MARK: - 4. OBD & BlueLink Settings Tab

@MainActor
struct OBDSettingsTabView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var elm: ELM327Session
    @ObservedObject var hu: HeadUnitClient
    @ObservedObject var themeSync: HeadUnitThemeSync
    @ObservedObject var blueLink: BlueLinkClient
    @ObservedObject var liveWallpapers: LiveWallpaperStore
    let onOpenWallpaperStudio: () -> Void
    let onOpenLiveWallpapers: () -> Void
    let onOpenAutoEQTuner: () -> Void
    let onToast: (String, Bool) -> Void

    @State private var blUsername: String = ""
    @State private var blPassword: String = ""
    @State private var blPin: String = ""
    @State private var isSyncingWallpaper: Bool = false

    @MainActor
    init(
        coordinator: BridgeCoordinator,
        elm: ELM327Session,
        hu: HeadUnitClient,
        themeSync: HeadUnitThemeSync,
        blueLink: BlueLinkClient,
        liveWallpapers: LiveWallpaperStore? = nil,
        onOpenWallpaperStudio: @escaping () -> Void,
        onOpenLiveWallpapers: @escaping () -> Void,
        onOpenAutoEQTuner: @escaping () -> Void,
        onToast: @escaping (String, Bool) -> Void
    ) {
        self.coordinator = coordinator
        self.elm = elm
        self.hu = hu
        self.themeSync = themeSync
        self.blueLink = blueLink
        self.liveWallpapers = liveWallpapers ?? .shared
        self.onOpenWallpaperStudio = onOpenWallpaperStudio
        self.onOpenLiveWallpapers = onOpenLiveWallpapers
        self.onOpenAutoEQTuner = onOpenAutoEQTuner
        self.onToast = onToast
    }

    private var accentColor: Color {
        Color(hex: themeSync.activeTheme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                tabHeader(
                    eyebrow: "CCNC · BRIDGE · CLOUD",
                    title: "Hub",
                    trailing: coordinator.currentPollingHz.map { String(format: "%.1f Hz", $0) } ?? elm.state.rawValue
                )

                headUnitWallpaperCard
                liveWallpapersCard
                cabinAutoEQCard
                blueLinkCard
                bleDongleCard
                liveLampsCard
                rawHexLoggerCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .onAppear {
            if hu.linkState == .connectedWS || hu.linkState == .connectedHTTP {
                Task {
                    _ = await liveWallpapers.refresh(from: hu)
                }
            }
        }
    }

    // MARK: - BLE Dongle & Mode Card

    private var bleDongleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                glassStatusBadge(label: "OBD BLE", value: elm.state.rawValue, good: elm.state == .ready)
                glassStatusBadge(
                    label: "GEN5W HU",
                    value: hu.linkState.rawValue,
                    good: hu.linkState == .connectedWS || hu.linkState == .connectedHTTP
                )
            }

            if !elm.activeLayout.isEmpty || elm.rssiDbm != nil {
                let parts = [
                    elm.dongleName.isEmpty ? nil : elm.dongleName,
                    elm.activeLayout.isEmpty ? nil : elm.activeLayout,
                    elm.rssiDbm.map { "\($0) dBm" },
                    coordinator.currentPollingHz.map { String(format: "%.1f Hz", $0) }
                ].compactMap { $0 }
                Text(parts.joined(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }

            if !EGMPBMSDecoder.verifiedOnCar {
                Label("BMS byte offsets pending on-car Raw Hex Logger verification (BCM lamps verified).", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(DuoGlassPalette.amber)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Operating Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.62))
                Picker("Mode", selection: $coordinator.mode) {
                    ForEach(OperatingMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.menu)
                .tint(accentColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    coordinator.toggleYieldForNumen()
                    onToast(coordinator.mode == .passiveWait ? "Yielded BLE to Numen" : "Reclaimed BLE Dongle", false)
                } label: {
                    Label(
                        coordinator.mode == .passiveWait ? "Reclaim Dongle" : "Yield to Numen",
                        systemImage: coordinator.mode == .passiveWait ? "bolt.horizontal.fill" : "pause.circle.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill((coordinator.mode == .passiveWait ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.22))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder((coordinator.mode == .passiveWait ? DuoGlassPalette.emerald : DuoGlassPalette.amber).opacity(0.55), lineWidth: 0.8)
                    )
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    coordinator.reconnectBLE()
                    onToast("Reconnecting BLE OBD Dongle...", false)
                } label: {
                    Text("Reconnect")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            Toggle("Keep Screen Awake (OLED Dash Mode)", isOn: $coordinator.keepScreenAwake)
                .font(.subheadline)
                .tint(accentColor)
            Toggle("Poll Brake Pedal Switch (7A0 22B008)", isOn: $coordinator.includeBrakeSwitch)
                .font(.subheadline)
                .tint(accentColor)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.05)
    }

    // MARK: - Head Unit & ccNC Wallpaper Sync Card

    private var headUnitWallpaperCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("GEN5W HEAD UNIT & CCNC THEME")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                HStack(spacing: 4) {
                    Circle().fill(accentColor).frame(width: 8, height: 8)
                    Text(themeSync.activeTheme.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }
            }

            HStack(spacing: 8) {
                TextField("Override HU IP (e.g. 192.168.0.1)", text: $hu.manualOverrideIP)
                    .textFieldStyle(.plain)
                    .keyboardType(.decimalPad)
                    .font(.subheadline.monospacedDigit())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundStyle(.white)

                Button("Ping") {
                    coordinator.pingHeadUnit()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            }

            Text("Active: \(hu.endpointIP):8765 · TX \(hu.txCount) · Fail \(hu.txFailures)" + (hu.lastRTTMs.map { " · \($0) ms" } ?? ""))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.65))

            if !coordinator.pingResult.isEmpty {
                Text(coordinator.pingResult)
                    .font(.caption)
                    .foregroundStyle(DuoGlassPalette.emerald)
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onOpenWallpaperStudio()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                    Text("ccNC Hub Wallpaper Studio (1920×720)")
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(DuoGlassPalette.velvetCrimson.opacity(0.24), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DuoGlassPalette.velvetBright.opacity(0.55), lineWidth: 0.8))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                isSyncingWallpaper = true
                Task {
                    defer { isSyncingWallpaper = false }
                    await coordinator.syncHeadUnitNow()
                    onToast("Synced ccNC Theme: \(themeSync.activeTheme.name)", false)
                }
            } label: {
                HStack(spacing: 8) {
                    if isSyncingWallpaper {
                        ProgressView().scaleEffect(0.8).tint(.white)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text("Sync ccNC Wallpaper Now")
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accentColor.opacity(0.45), lineWidth: 0.8))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(isSyncingWallpaper)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    // MARK: - ccNC Live Wallpapers · 20 Modes Card

    private var liveWallpapersCard: some View {
        let active = liveWallpapers.activeMode
        let huConnected = liveWallpapers.isHeadUnitConnected || hu.linkState == .connectedWS || hu.linkState == .connectedHTTP

        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("CCNC LIVE WALLPAPERS · 20 MODES", systemImage: "sparkles")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(active.primaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    Circle()
                        .fill(huConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                        .frame(width: 7, height: 7)
                    Text(huConnected ? "LIVE READY" : "OFFLINE DEMO")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(huConnected ? DuoGlassPalette.emerald : .white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [active.primaryColor, active.secondaryColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: active.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(active.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("10 Ambient Videos · 10 Audio-Reactive Shaders · Static")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                Spacer(minLength: 0)
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onOpenLiveWallpapers()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "film.fill")
                    Text("Choose Live Wallpaper (20 Modes)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(
                    LinearGradient(
                        colors: [active.primaryColor.opacity(0.28), active.secondaryColor.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(active.primaryColor.opacity(0.60), lineWidth: 0.85)
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: active.primaryColor, tintOpacity: 0.055)
    }

    // MARK: - Live Cabin Auto-EQ Tuner Card (iPhone Mic)

    private var cabinAutoEQCard: some View {
        let huConnected = (hu.linkState == .connectedWS || hu.linkState == .connectedHTTP)

        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("2023 IONIQ 6 SEL · 6-SPEAKER DSP", systemImage: "waveform.path.ecg")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(accentColor)
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(huConnected ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                        .frame(width: 7, height: 7)
                    Text(huConnected ? "CARPLAY EQ READY" : "OFFLINE DEMO")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(huConnected ? DuoGlassPalette.emerald : .white.opacity(0.55))
                }
            }

            Text("Uses your iPhone's uncolored measurement mic and 4096-pt vDSP FFT to auto-tune the stock SEL cabin speakers live over CarPlay Wi-Fi — with instant A/B compare and User 1–4 preset save.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onOpenAutoEQTuner()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill")
                    Text("Live Cabin Auto-EQ Tuner (iPhone Mic)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    LinearGradient(
                        colors: [accentColor.opacity(0.28), DuoGlassPalette.emerald.opacity(0.22)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.60), lineWidth: 0.85)
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.055)
    }

    // MARK: - Hyundai BlueLink US Sign-In Card

    private var blueLinkCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("HYUNDAI BLUELINK US", systemImage: "cloud.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(blueLink.isSignedIn ? DuoGlassPalette.emerald : .white.opacity(0.62))
                Spacer()
                Text(blueLink.isSignedIn ? "KEYCHAIN CONNECTED" : "OPTIONAL")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(blueLink.isSignedIn ? DuoGlassPalette.emerald : .white.opacity(0.45))
            }

            if blueLink.isSignedIn {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Signed in as \(blueLink.username ?? "BlueLink User")")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)

                    if let veh = blueLink.selectedVehicle {
                        Text("\(veh.nickname) · VIN …\(veh.vin.suffix(6))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.68))
                    }

                    if blueLink.vehicles.count > 1 {
                        Picker("Vehicle", selection: Binding(
                            get: { blueLink.selectedVehicle?.regId ?? "" },
                            set: { newId in
                                if let found = blueLink.vehicles.first(where: { $0.regId == newId }) {
                                    blueLink.selectVehicle(found)
                                }
                            }
                        )) {
                            ForEach(blueLink.vehicles) { v in
                                Text("\(v.nickname) (\(v.vin.suffix(4)))").tag(v.regId)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(accentColor)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task {
                                await coordinator.refreshBlueLinkStatus(forceRemote: true)
                                onToast("BlueLink Cloud Status Refreshed", false)
                            }
                        } label: {
                            Label("Refresh Status", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(accentColor.opacity(0.20), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .disabled(blueLink.isBusy)

                        Button {
                            blueLink.signOut()
                            onToast("Signed out of BlueLink (Keychain Cleared)", false)
                        } label: {
                            Text("Sign Out")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(DuoGlassPalette.velvetBright.opacity(0.20), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(DuoGlassPalette.velvetBright)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text("Credentials are stored solely in your iOS Keychain for remote Lock, Unlock, Climate, Charge Limits, and GPS.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))

                VStack(spacing: 8) {
                    TextField("BlueLink Email / Username", text: $blUsername)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)

                    SecureField("Password", text: $blPassword)
                        .textContentType(.password)
                        .font(.subheadline)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)

                    SecureField("4-Digit BlueLink PIN", text: $blPin)
                        .keyboardType(.numberPad)
                        .font(.subheadline.monospacedDigit())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)
                }

                if let err = blueLink.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(DuoGlassPalette.amber)
                }

                Button {
                    signInBlueLink()
                } label: {
                    HStack(spacing: 8) {
                        if blueLink.isBusy { ProgressView().scaleEffect(0.8).tint(.white) }
                        Text("Sign In to Hyundai BlueLink US")
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(accentColor.opacity(0.24), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accentColor.opacity(0.55), lineWidth: 0.8))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(blueLink.isBusy || blUsername.trimmingCharacters(in: .whitespaces).isEmpty || blPassword.isEmpty || blPin.isEmpty)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.05)
    }

    // MARK: - Live Lamps Monitor & Raw Hex Logger

    private var liveLampsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LIVE EXTERIOR LAMPS (770/778 VERIFIED)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.6))

            HStack(spacing: 6) {
                lampChip("BRAKE", on: coordinator.lamps.brake == true, color: DuoGlassPalette.velvetBright)
                lampChip("LEFT", on: coordinator.lamps.turnL == true, color: DuoGlassPalette.amber)
                lampChip("RIGHT", on: coordinator.lamps.turnR == true, color: DuoGlassPalette.amber)
                lampChip("LOW", on: coordinator.lamps.lowBeam == true, color: accentColor)
                lampChip("HIGH", on: coordinator.lamps.highBeam == true, color: .blue)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.05)
    }

    private func lampChip(_ title: String, on: Bool, color: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(on ? color.opacity(0.85) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(on ? .white : .white.opacity(0.48))
    }

    private var rawHexLoggerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("Raw Hex Logger", isOn: $coordinator.rawHexLogging)
                    .font(.subheadline.weight(.semibold))
                    .tint(accentColor)
                if !coordinator.hexLog.isEmpty {
                    ShareLink(item: coordinator.exportedLogText()) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(accentColor)
                    }
                    Button("Clear") { coordinator.clearLog() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            if coordinator.rawHexLogging || !coordinator.hexLog.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(coordinator.hexLog.suffix(60).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(DuoGlassPalette.emerald)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 150)
                .padding(10)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.045)
    }

    private func glassStatusBadge(label: String, value: String, good: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .tracking(1.0)
                .foregroundStyle(.white.opacity(0.55))
            HStack(spacing: 6) {
                Circle()
                    .fill(good ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                    .frame(width: 7, height: 7)
                Text(value)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func signInBlueLink() {
        Task {
            do {
                let vehicles = try await blueLink.signIn(
                    username: blUsername,
                    password: blPassword,
                    pin: blPin
                )
                blPassword = ""
                blPin = ""
                onToast("BlueLink Connected (\(vehicles.count) vehicle\(vehicles.count == 1 ? "" : "s"))", false)
            } catch {
                onToast(error.localizedDescription, true)
            }
        }
    }
}

// MARK: - Shared Tab Header

@ViewBuilder
private func tabHeader(eyebrow: String, title: String, trailing: String) -> some View {
    HStack(alignment: .bottom) {
        VStack(alignment: .leading, spacing: 3) {
            Text(eyebrow)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(1.6)
                .foregroundStyle(.white.opacity(0.55))
            Text(title)
                .font(.system(size: 26, weight: .light, design: .rounded))
                .foregroundStyle(.white)
        }
        Spacer()
        Text(trailing)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .liquidGlassCard(cornerRadius: 16, tint: .white, tintOpacity: 0.06)
    }
    .padding(.top, 2)
}
