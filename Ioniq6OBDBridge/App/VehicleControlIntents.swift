import AppIntents
import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Interactive iOS 16+/17+ AppIntent suite powering Design #7 Clear-Glass Widgets and Apple Shortcuts.
///
/// All intents run in-process without opening the app (`openAppWhenRun = false`), coordinate with
/// `BlueLinkClient` + `BridgeCoordinator` + `SharedVehicleStore`, and refresh WidgetKit timelines.

// MARK: - 1. Toggle Door Lock

@available(iOS 16.0, *)
public struct ToggleLockIntent: AppIntent {
    public static var title: LocalizedStringResource = "Toggle IONIQ 6 Door Locks"
    public static var description = IntentDescription(
        "Locks or unlocks your IONIQ 6 remotely via Hyundai BlueLink US."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = BridgeCoordinator.shared
        let store = coordinator.sharedStore
        let current = store.loadSnapshot() ?? coordinator.vehicleState.snapshot
        let targetLocked = !current.locked

        guard coordinator.blueLink.isSignedIn else {
            return .result(dialog: "Sign in to Hyundai BlueLink in the app to lock or unlock remotely.")
        }

        if targetLocked {
            try await coordinator.blueLink.lock(requireBiometrics: false)
        } else {
            try await coordinator.blueLink.unlock(requireBiometrics: true)
        }

        coordinator.vehicleState.applyLocalMutation({ snap in
            snap.locked = targetLocked
        }, forceWidgetReload: true)

        let msg = targetLocked ? "IONIQ 6 lock command sent." : "IONIQ 6 unlock command sent."
        return .result(dialog: IntentDialog("\(msg)"))
    }
}

// MARK: - 2. Toggle Climate Control

@available(iOS 16.0, *)
public struct ToggleClimateIntent: AppIntent {
    public static var title: LocalizedStringResource = "Toggle IONIQ 6 Climate"
    public static var description = IntentDescription(
        "Starts or stops remote cabin climate control on your IONIQ 6 via Hyundai BlueLink US."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = BridgeCoordinator.shared
        let store = coordinator.sharedStore
        let current = store.loadSnapshot() ?? coordinator.vehicleState.snapshot
        let targetClimateOn = !current.climateOn

        guard coordinator.blueLink.isSignedIn else {
            return .result(dialog: "Sign in to Hyundai BlueLink in the app to control climate remotely.")
        }

        if targetClimateOn {
            let req = BlueLinkClimateRequest(
                targetTempF: current.targetTempF,
                defrostFront: current.defrostFront,
                defrostRear: current.defrostRear,
                steeringWheelHeat: current.steeringWheelHeat,
                driverSeatHeat: current.driverSeatHeat,
                passengerSeatHeat: current.passengerSeatHeat
            )
            try await coordinator.blueLink.startClimate(req, requireBiometrics: false)
        } else {
            try await coordinator.blueLink.stopClimate()
        }

        coordinator.vehicleState.applyLocalMutation({ snap in
            snap.climateOn = targetClimateOn
        }, forceWidgetReload: true)

        let msg = targetClimateOn
            ? "IONIQ 6 climate started (\(Int(current.targetTempF.rounded()))°F)."
            : "IONIQ 6 climate stopped."
        return .result(dialog: IntentDialog("\(msg)"))
    }
}

// MARK: - 3. Cycle Driver Seat Heat

@available(iOS 16.0, *)
public struct CycleDriverSeatHeatIntent: AppIntent {
    public static var title: LocalizedStringResource = "Cycle Driver Seat Heat"
    public static var description = IntentDescription(
        "Cycles the IONIQ 6 driver seat heater level (Off -> High -> Med -> Low -> Off)."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = BridgeCoordinator.shared
        let current = coordinator.sharedStore.loadSnapshot() ?? coordinator.vehicleState.snapshot
        let nextLevel = VehicleSnapshot.nextSeatHeatLevel(from: current.driverSeatHeat)

        coordinator.vehicleState.applyLocalMutation({ snap in
            snap.driverSeatHeat = nextLevel
        }, forceWidgetReload: true)

        // If climate is already running and BlueLink is signed in, push the updated seat level immediately.
        if current.climateOn && coordinator.blueLink.isSignedIn {
            let req = BlueLinkClimateRequest(
                targetTempF: current.targetTempF,
                defrostFront: current.defrostFront,
                defrostRear: current.defrostRear,
                steeringWheelHeat: current.steeringWheelHeat,
                driverSeatHeat: nextLevel,
                passengerSeatHeat: current.passengerSeatHeat
            )
            try? await coordinator.blueLink.startClimate(req, requireBiometrics: false)
        }

        let label: String
        switch nextLevel {
        case 3: label = "High (3)"
        case 2: label = "Medium (2)"
        case 1: label = "Low (1)"
        default: label = "Off"
        }
        return .result(dialog: IntentDialog("Driver seat heat set to \(label)."))
    }
}

// MARK: - 4. Cycle Battery Preconditioning Mode

@available(iOS 16.0, *)
public struct CyclePreconditioningIntent: AppIntent {
    public static var title: LocalizedStringResource = "Cycle Battery Preconditioning Mode"
    public static var description = IntentDescription(
        "Cycles IONIQ 6 battery preconditioning mode between Smart, Always, and Off."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = BridgeCoordinator.shared
        let next = coordinator.cyclePreconditioningMode()
        return .result(dialog: IntentDialog("Battery preconditioning set to \(next.title)."))
    }
}

// MARK: - 5. Yield BLE OBD Dongle to Numen

@available(iOS 16.0, *)
public struct YieldToNumenIntent: AppIntent {
    public static var title: LocalizedStringResource = "Yield OBD Dongle to Numen"
    public static var description = IntentDescription(
        "Pauses OBD polling and disconnects the BLE dongle so Numen can connect, or reclaims it if already yielded."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = BridgeCoordinator.shared
        coordinator.toggleYieldForNumen()
        let yielded = coordinator.mode == .passiveWait
        coordinator.sharedStore.notifyWidgets(force: true)
        let msg = yielded
            ? "Yielded BLE OBD dongle to Numen."
            : "Reclaimed BLE OBD dongle and resumed bridge."
        return .result(dialog: IntentDialog("\(msg)"))
    }
}
