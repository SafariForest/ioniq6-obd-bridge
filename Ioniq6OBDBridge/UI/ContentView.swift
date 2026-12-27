import SwiftUI
import UIKit

enum DuoRootTab: String, CaseIterable, Identifiable {
    case showcase
    case charge
    case climate
    case map
    case obd

    var id: String { rawValue }

    var label: String {
        switch self {
        case .showcase: return "Car"
        case .charge: return "Charge"
        case .climate: return "Climate"
        case .map: return "Map"
        case .obd: return "Hub"
        }
    }

    var icon: String {
        switch self {
        case .showcase: return "car.side.fill"
        case .charge: return "bolt.fill"
        case .climate: return "fanblades.fill"
        case .map: return "map.fill"
        case .obd: return "square.grid.2x2.fill"
        }
    }
}

private struct ToastMessage: Equatable {
    let id = UUID()
    let text: String
    let isWarning: Bool
}

/// Root Design #7 iPhone Duo container hosting the synced ccNC wallpaper backdrop,
/// the flagship interactive 360° Showcase + 4 Liquid Glass tabs, the floating right-edge
/// vertical 5-tab Liquid Glass rail, and a non-intrusive status toast banner.
@MainActor
struct ContentView: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var vehicleState: VehicleStateFusion
    @ObservedObject var themeSync: HeadUnitThemeSync
    @ObservedObject var elm: ELM327Session
    @ObservedObject var hu: HeadUnitClient
    @ObservedObject var blueLink: BlueLinkClient
    @ObservedObject var chargingRecorder: ChargingCurveRecorder

    @State private var activeTab: DuoRootTab = .showcase
    @State private var toast: ToastMessage? = nil
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var isQuickSyncing: Bool = false
    @State private var showBlueLinkSheet: Bool = false
    @State private var showWallpaperStudio: Bool = false
    @State private var showLiveWallpaperPicker: Bool = false
    @State private var showAutoEQTuner: Bool = false

    @Namespace private var railNS

    @MainActor
    init(coordinator: BridgeCoordinator) {
        self.coordinator = coordinator
        self.vehicleState = coordinator.vehicleState
        self.themeSync = coordinator.themeSync
        self.elm = coordinator.elm
        self.hu = coordinator.hu
        self.blueLink = coordinator.blueLink
        self.chargingRecorder = coordinator.chargingRecorder
    }

    private var accentColor: Color {
        Color(hex: vehicleState.snapshot.theme.accentHex, fallback: DuoGlassPalette.iceCyan)
    }

    var body: some View {
        ZStack {
            // 1. Live synced ccNC Wallpaper / Bundled Nebula & Starfield backdrop
            SyncedWallpaperView(
                theme: vehicleState.snapshot.theme,
                wallpaperData: themeSync.wallpaperData,
                sharedStore: coordinator.sharedStore
            )

            // 2. Active tab content + floating right-edge 5-tab Liquid Glass rail
            //    Extends cleanly into trailing Duo status column right underneath the top-right Wi-Fi/battery ring.
            HStack(spacing: 0) {
                activeTabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                floatingRightGlassRail
                    .padding(.trailing, 8)
                    .padding(.vertical, 8)
            }
            .ignoresSafeArea(.container, edges: .trailing)

            // 3. Non-intrusive top Liquid Glass toast banner
            VStack {
                if let toast {
                    toastBanner(toast)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .padding(.top, 8)
                        .padding(.horizontal, 18)
                }
                Spacer()
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.85), value: toast)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showBlueLinkSheet) {
            BlueLinkSignInSheet(
                coordinator: coordinator,
                blueLink: blueLink,
                accentColor: accentColor,
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showWallpaperStudio) {
            CCNCWallpaperStudioView(
                coordinator: coordinator,
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showLiveWallpaperPicker) {
            LiveWallpaperPickerSheet(
                coordinator: coordinator,
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
            .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $showAutoEQTuner) {
            AutoEQTunerView(
                coordinator: coordinator,
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
            .preferredColorScheme(.dark)
        }
        .onChange(of: blueLink.lastCommandResult) { result in
            if let result, !result.isEmpty {
                showToast(result, isWarning: false)
            }
        }
    }

    // MARK: - Active Tab Router

    @ViewBuilder
    private var activeTabContent: some View {
        switch activeTab {
        case .showcase:
            DuoShowcaseView(
                coordinator: coordinator,
                vehicleState: vehicleState,
                blueLink: blueLink,
                elm: elm,
                onSelectTab: { tab in
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.85)) {
                        activeTab = tab
                    }
                },
                onOpenBlueLinkSignIn: {
                    showBlueLinkSheet = true
                },
                onOpenWallpaperStudio: {
                    showWallpaperStudio = true
                },
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        case .charge:
            ChargeTabView(
                coordinator: coordinator,
                vehicleState: vehicleState,
                chargingRecorder: chargingRecorder,
                blueLink: blueLink,
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        case .climate:
            ClimateTabView(
                coordinator: coordinator,
                vehicleState: vehicleState,
                blueLink: blueLink,
                onOpenBlueLinkSignIn: {
                    showBlueLinkSheet = true
                },
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        case .map:
            MapSecurityTabView(
                coordinator: coordinator,
                vehicleState: vehicleState,
                blueLink: blueLink,
                onOpenBlueLinkSignIn: {
                    showBlueLinkSheet = true
                },
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        case .obd:
            OBDSettingsTabView(
                coordinator: coordinator,
                elm: elm,
                hu: hu,
                themeSync: themeSync,
                blueLink: blueLink,
                onOpenWallpaperStudio: {
                    showWallpaperStudio = true
                },
                onOpenLiveWallpapers: {
                    showLiveWallpaperPicker = true
                },
                onOpenAutoEQTuner: {
                    showAutoEQTuner = true
                },
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        }
    }

    // MARK: - Floating Right-Edge Vertical 5-Tab Liquid Glass Rail

    private var floatingRightGlassRail: some View {
        VStack(spacing: 8) {
            // Anchors the rail cleanly to the bottom-right so iPhone Duo's top-right
            // Live Activity pill + Time/Wi-Fi/Battery ring (~215pt) NEVER collide with the rail.
            Spacer(minLength: 0)

            // 5-Tab Glass Pill (compact height ~220pt)
            VStack(spacing: 4) {
                ForEach(DuoRootTab.allCases) { tab in
                    let selected = (activeTab == tab)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            activeTab = tab
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 15, weight: selected ? .semibold : .light))
                                .foregroundStyle(selected ? .white : .white.opacity(0.55))
                            Text(tab.label)
                                .font(.system(size: 8.5, weight: selected ? .semibold : .medium, design: .rounded))
                                .foregroundStyle(selected ? .white : .white.opacity(0.45))
                                .lineLimit(1)
                        }
                        .frame(width: 44, height: 40)
                        .background(
                            ZStack {
                                if selected {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [accentColor.opacity(0.38), DuoGlassPalette.velvetCrimson.opacity(0.28)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(accentColor.opacity(0.65), lineWidth: 0.9)
                                        )
                                        .matchedGeometryEffect(id: "rail_active_pill", in: railNS)
                                }
                            }
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .liquidGlassCard(cornerRadius: 22, tint: .white, tintOpacity: 0.065)

            // Quick Sync / Yield Action Pill below the rail (~66pt)
            VStack(spacing: 4) {
                Button {
                    triggerQuickSync()
                } label: {
                    Group {
                        if isQuickSyncing {
                            ProgressView().scaleEffect(0.68).tint(.white)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                    }
                    .frame(width: 36, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(isQuickSyncing)

                Divider()
                    .frame(width: 24)
                    .background(Color.white.opacity(0.14))

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    coordinator.toggleYieldForNumen()
                    let yielded = (coordinator.mode == .passiveWait)
                    showToast(yielded ? "Yielded OBD to Numen" : "OBD Bridge Active", isWarning: false)
                } label: {
                    Image(systemName: coordinator.mode == .passiveWait ? "play.fill" : "pause.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(coordinator.mode == .passiveWait ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                        .frame(width: 36, height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
            .liquidGlassCard(cornerRadius: 18, tint: .white, tintOpacity: 0.055)
        }
        .padding(.top, 215)
        .padding(.bottom, 6)
        .frame(width: 52)
    }

    // MARK: - Toast Banner & Quick Sync

    private func toastBanner(_ item: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.isWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(item.isWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald)
            Text(item.text)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlassCard(
            cornerRadius: 22,
            tint: item.isWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald,
            tintOpacity: 0.14,
            highlightBorder: item.isWarning ? DuoGlassPalette.amber : DuoGlassPalette.emerald
        )
        .onTapGesture {
            toastDismissTask?.cancel()
            toast = nil
        }
    }

    private func showToast(_ text: String, isWarning: Bool) {
        toastDismissTask?.cancel()
        toast = ToastMessage(text: text, isWarning: isWarning)
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    private func triggerQuickSync() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isQuickSyncing = true
        Task {
            defer { isQuickSyncing = false }
            await coordinator.syncHeadUnitNow()
            if blueLink.isSignedIn {
                await coordinator.refreshBlueLinkStatus(forceRemote: false)
            }
            showToast("Synced Head Unit & Telemetry", isWarning: false)
        }
    }
}

// MARK: - 1-Tap Hyundai BlueLink US Liquid Glass Sign-In Sheet

@MainActor
struct BlueLinkSignInSheet: View {
    @ObservedObject var coordinator: BridgeCoordinator
    @ObservedObject var blueLink: BlueLinkClient
    let accentColor: Color
    let onToast: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var pin: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: "#060A14"), Color(hex: "#0D1528"), Color(hex: "#070B14")],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        // Header Emblem
                        VStack(spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(accentColor.opacity(0.18))
                                    .frame(width: 64, height: 64)
                                Image(systemName: blueLink.isSignedIn ? "checkmark.icloud.fill" : "car.side.air.circulate.fill")
                                    .font(.system(size: 28, weight: .light))
                                    .foregroundStyle(blueLink.isSignedIn ? DuoGlassPalette.emerald : accentColor)
                            }
                            Text("Hyundai BlueLink US")
                                .font(.system(size: 24, weight: .light, design: .rounded))
                                .foregroundStyle(.white)
                            Text(blueLink.isSignedIn
                                 ? "Connected via iOS Keychain for remote controls & cloud status."
                                 : "Sign in to remotely Lock, Unlock, start Climate, set Charge Limits, and view GPS.")
                                .font(.caption)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white.opacity(0.66))
                                .padding(.horizontal, 12)
                        }
                        .padding(.top, 8)

                        if blueLink.isSignedIn {
                            signedInCard
                        } else {
                            signInFormCard
                        }
                    }
                    .padding(20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor)
                }
            }
        }
    }

    private var signedInCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ACCOUNT")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .tracking(1.3)
                        .foregroundStyle(DuoGlassPalette.emerald)
                    Text(blueLink.username ?? "BlueLink User")
                        .font(.headline.weight(.medium))
                        .foregroundStyle(.white)
                }
                Spacer()
                Image(systemName: "key.fill")
                    .foregroundStyle(DuoGlassPalette.emerald)
            }

            if let veh = blueLink.selectedVehicle {
                Text("\(veh.nickname) · VIN …\(veh.vin.suffix(6))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.76))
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
                        Text("\(v.nickname) (…\(v.vin.suffix(4)))").tag(v.regId)
                    }
                }
                .pickerStyle(.menu)
                .tint(accentColor)
            }

            Button {
                Task {
                    await coordinator.refreshBlueLinkStatus(forceRemote: true)
                    onToast("BlueLink Cloud Status Refreshed", false)
                    dismiss()
                }
            } label: {
                HStack(spacing: 8) {
                    if blueLink.isBusy { ProgressView().tint(.white) }
                    Image(systemName: "arrow.clockwise")
                    Text("Refresh Vehicle Status Now")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(accentColor.opacity(0.24), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accentColor.opacity(0.55), lineWidth: 0.9))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(blueLink.isBusy)

            Button {
                blueLink.signOut()
                onToast("Signed out of BlueLink (Keychain cleared)", false)
            } label: {
                Text("Sign Out & Clear Keychain")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(DuoGlassPalette.velvetBright.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(DuoGlassPalette.velvetBright)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 22, tint: DuoGlassPalette.emerald, tintOpacity: 0.06)
    }

    private var signInFormCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("MYHYUNDAI EMAIL / USERNAME")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.58))
                TextField("you@example.com", text: $username)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("PASSWORD")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.58))
                SecureField("MyHyundai Password", text: $password)
                    .textContentType(.password)
                    .font(.body)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("4-DIGIT BLUELINK PIN")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.58))
                SecureField("••••", text: $pin)
                    .keyboardType(.numberPad)
                    .font(.body.monospacedDigit())
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }

            if let err = blueLink.lastError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(DuoGlassPalette.amber)
                    .padding(.top, 2)
            }

            Button {
                performSignIn()
            } label: {
                HStack(spacing: 8) {
                    if blueLink.isBusy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "lock.shield.fill")
                    }
                    Text(blueLink.isBusy ? "Signing In..." : "Sign In to BlueLink US")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(accentColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accentColor.opacity(0.65), lineWidth: 0.9))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(blueLink.isBusy || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty || pin.isEmpty)
            .padding(.top, 4)

            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                Text("Stored exclusively in your iPhone's encrypted Keychain. Talks directly to api.telematics.hyundaiusa.com.")
                    .font(.caption2)
            }
            .foregroundStyle(.white.opacity(0.52))
            .padding(.top, 2)
        }
        .padding(18)
        .liquidGlassCard(cornerRadius: 22, tint: accentColor, tintOpacity: 0.055)
    }

    private func performSignIn() {
        Task {
            do {
                let vehicles = try await blueLink.signIn(
                    username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password,
                    pin: pin.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                password = ""
                pin = ""
                await coordinator.refreshBlueLinkStatus(forceRemote: false)
                onToast("BlueLink Connected (\(vehicles.count) vehicle\(vehicles.count == 1 ? "" : "s"))", false)
                dismiss()
            } catch {
                onToast(error.localizedDescription, true)
            }
        }
    }
}
