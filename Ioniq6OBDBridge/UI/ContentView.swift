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
        case .obd: return "OBD"
        }
    }

    var icon: String {
        switch self {
        case .showcase: return "car.side.fill"
        case .charge: return "bolt.fill"
        case .climate: return "fanblades.fill"
        case .map: return "map.fill"
        case .obd: return "cpu.fill"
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
            HStack(spacing: 0) {
                activeTabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                floatingRightGlassRail
                    .padding(.trailing, 8)
                    .padding(.vertical, 10)
            }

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
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        case .map:
            MapSecurityTabView(
                coordinator: coordinator,
                vehicleState: vehicleState,
                blueLink: blueLink,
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
                onToast: { msg, warn in
                    showToast(msg, isWarning: warn)
                }
            )
        }
    }

    // MARK: - Floating Right-Edge Vertical 5-Tab Liquid Glass Rail

    private var floatingRightGlassRail: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 4)

            // 5-Tab Glass Pill
            VStack(spacing: 6) {
                ForEach(DuoRootTab.allCases) { tab in
                    let selected = (activeTab == tab)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            activeTab = tab
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 16, weight: selected ? .semibold : .light))
                                .foregroundStyle(selected ? .white : .white.opacity(0.55))
                            Text(tab.label)
                                .font(.system(size: 8.5, weight: selected ? .semibold : .medium, design: .rounded))
                                .foregroundStyle(selected ? .white : .white.opacity(0.45))
                                .lineLimit(1)
                        }
                        .frame(width: 44, height: 46)
                        .background(
                            ZStack {
                                if selected {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [accentColor.opacity(0.38), DuoGlassPalette.velvetCrimson.opacity(0.28)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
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
            .padding(.vertical, 7)
            .padding(.horizontal, 5)
            .liquidGlassCard(cornerRadius: 24, tint: .white, tintOpacity: 0.065)

            // Quick Sync / Yield Action Pill below the rail
            VStack(spacing: 6) {
                Button {
                    triggerQuickSync()
                } label: {
                    Group {
                        if isQuickSyncing {
                            ProgressView().scaleEffect(0.7).tint(.white)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                    }
                    .frame(width: 36, height: 34)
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
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(coordinator.mode == .passiveWait ? DuoGlassPalette.emerald : DuoGlassPalette.amber)
                        .frame(width: 36, height: 34)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 5)
            .liquidGlassCard(cornerRadius: 20, tint: .white, tintOpacity: 0.055)

            Spacer(minLength: 4)
        }
        .frame(width: 54)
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
