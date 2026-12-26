import AppIntents
import SwiftUI
import UIKit

/// AppDelegate ensures CoreBluetooth State Restoration (`bluetooth-central`) initializes
/// immediately even when iOS silently wakes or relaunches the app in the background
/// with the screen locked and without SwiftUI's WindowGroup ever coming to foreground.
@MainActor
final class BridgeAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        _ = BridgeCoordinator.shared
        return true
    }
}

/// Zero-UI background action exposed to Apple Shortcuts (iOS 16+):
/// Create a 10-second Personal Automation in iPhone Shortcuts:
///   "When CarPlay Connects" -> Run Immediately -> "Start IONIQ 6 OBD Bridge"
/// Runs silently while your iPhone is locked in your pocket without opening the app!
@available(iOS 16.0, *)
struct StartOBDBridgeIntent: AppIntent {
    static var title: LocalizedStringResource = "Start IONIQ 6 OBD Bridge"
    static var description = IntentDescription(
        "Connects to the BLE OBD dongle and streams live lights & BMS telemetry to the head unit in the background."
    )
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        BridgeCoordinator.shared.ensureRunningInBackground()
        return .result()
    }
}

@available(iOS 16.0, *)
struct OBDBridgeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartOBDBridgeIntent(),
            phrases: [
                "Start \(.applicationName)",
                "Connect \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: YieldToNumenIntent(),
            phrases: [
                "Yield \(.applicationName) to Numen",
                "Pause \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: ToggleLockIntent(),
            phrases: [
                "Toggle IONIQ 6 locks in \(.applicationName)"
            ]
        )
        AppShortcut(
            intent: ToggleClimateIntent(),
            phrases: [
                "Toggle IONIQ 6 climate in \(.applicationName)"
            ]
        )
    }
}

@main
@MainActor
struct Ioniq6OBDBridgeApp: App {
    @UIApplicationDelegateAdaptor(BridgeAppDelegate.self) private var appDelegate
    @StateObject private var coordinator = BridgeCoordinator.shared

    var body: some Scene {
        WindowGroup {
            ContentView(coordinator: coordinator)
        }
    }
}
