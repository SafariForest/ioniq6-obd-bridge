import SwiftUI

@MainActor
struct ContentView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var elm: ELM327Session
    @ObservedObject var hu: HeadUnitClient

    @MainActor
    init(coordinator: BridgeCoordinator) {
        self.coordinator = coordinator
        self.elm = coordinator.elm
        self.hu = coordinator.hu
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusHeader
                    numenYieldCard
                    bmsCard
                    lampsCard
                    endpointCard
                    rawHexCard
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("IONIQ 6 OBD Bridge v0.3")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StatusPill(label: "OBD BLE", value: elm.state.rawValue, good: elm.state == .ready)
                StatusPill(label: "Gen5W HU", value: hu.linkState.rawValue, good: hu.linkState == .connectedWS || hu.linkState == .connectedHTTP)
            }
            if !elm.activeLayout.isEmpty {
                Text("\(elm.dongleName) · \(elm.activeLayout)" + (elm.rssiDbm.map { " · \($0) dBm" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !EGMPBMSDecoder.verifiedOnCar {
                Label("BMS byte offsets pending on-car Raw Hex Logger verification (BCM lamps verified).", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var numenYieldCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Coexistence & Mode").font(.headline)
            Picker("Mode", selection: $coordinator.mode) {
                ForEach(OperatingMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.menu)

            HStack(spacing: 10) {
                Button {
                    coordinator.toggleYieldForNumen()
                } label: {
                    Label(
                        coordinator.mode == .passiveWait ? "Reclaim Dongle" : "Yield to Numen",
                        systemImage: coordinator.mode == .passiveWait ? "bolt.horizontal.fill" : "pause.circle.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(coordinator.mode == .passiveWait ? .green : .orange)

                Button("Reconnect") {
                    coordinator.reconnectBLE()
                }
                .buttonStyle(.bordered)
            }

            Toggle("Keep Screen Awake (OLED Dash Mode)", isOn: $coordinator.keepScreenAwake)
                .font(.subheadline)
            Toggle("Poll Brake Pedal Switch (7A0 22B008)", isOn: $coordinator.includeBrakeSwitch)
                .font(.subheadline)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var bmsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("E-GMP BMS (7E4/7EC)").font(.headline)
                Spacer()
                Text(coordinator.bms.socDisplayPct.map { String(format: "%.1f%%", $0) } ?? "--%")
                    .font(.title3.monospacedDigit().bold())
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                MetricTile("Power", coordinator.bms.powerKw.map { String(format: "%.1f kW", $0) } ?? "--")
                MetricTile("Pack V", coordinator.bms.packVoltageV.map { String(format: "%.1f V", $0) } ?? "--")
                MetricTile("12V Aux", coordinator.aux12v.voltageV.map { String(format: "%.1f V", $0) } ?? "--")
                MetricTile("BMS SOC", coordinator.bms.socBmsPct.map { String(format: "%.1f%%", $0) } ?? "--")
                MetricTile("SOH", coordinator.bms.sohPct.map { String(format: "%.1f%%", $0) } ?? "--")
                MetricTile("Cell Δ", coordinator.bms.cellVDeltaMv.map { "\($0) mV" } ?? "--")
                MetricTile("Temp Min", coordinator.bms.tempMinC.map { String(format: "%.0f°C", $0) } ?? "--")
                MetricTile("Temp Max", coordinator.bms.tempMaxC.map { String(format: "%.0f°C", $0) } ?? "--")
                MetricTile("Inlet", coordinator.bms.tempInletC.map { String(format: "%.0f°C", $0) } ?? "--")
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var lampsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Exterior Lamps (770/778 Verified)").font(.headline)
            HStack(spacing: 8) {
                LampBadge("BRAKE", on: coordinator.lamps.brake == true, color: .red)
                LampBadge("LEFT", on: coordinator.lamps.turnL == true, color: .orange)
                LampBadge("RIGHT", on: coordinator.lamps.turnR == true, color: .orange)
                LampBadge("LOW", on: coordinator.lamps.lowBeam == true, color: .cyan)
                LampBadge("HIGH", on: coordinator.lamps.highBeam == true, color: .blue)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var endpointCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gen5W Wireless CarPlay Link").font(.headline)
            HStack {
                TextField("Override HU IP (optional)", text: $hu.manualOverrideIP)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.decimalPad)
                Button("Ping") {
                    coordinator.pingHeadUnit()
                }
                .buttonStyle(.bordered)
            }
            Text("Active: \(hu.endpointIP):8765 · TX \(hu.txCount) · Fail \(hu.txFailures)" + (hu.lastRTTMs.map { " · \($0) ms" } ?? ""))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if !coordinator.pingResult.isEmpty {
                Text(coordinator.pingResult).font(.caption).foregroundStyle(.mint)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var rawHexCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Raw Hex Logger", isOn: $coordinator.rawHexLogging)
                    .font(.headline)
                if !coordinator.hexLog.isEmpty {
                    ShareLink(item: coordinator.exportedLogText()) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button("Clear") { coordinator.clearLog() }
                        .font(.caption)
                }
            }
            if coordinator.rawHexLogging || !coordinator.hexLog.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(coordinator.hexLog.suffix(60).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.green)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 150)
                .padding(8)
                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct StatusPill: View {
    let label: String
    let value: String
    let good: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Circle().fill(good ? Color.green : Color.orange).frame(width: 8, height: 8)
                Text(value).font(.caption.bold()).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct MetricTile: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct LampBadge: View {
    let title: String
    let on: Bool
    let color: Color

    init(_ title: String, on: Bool, color: Color) {
        self.title = title
        self.on = on
        self.color = color
    }

    var body: some View {
        Text(title)
            .font(.caption2.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(on ? color.opacity(0.85) : Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(on ? Color.white : Color.secondary)
    }
}
