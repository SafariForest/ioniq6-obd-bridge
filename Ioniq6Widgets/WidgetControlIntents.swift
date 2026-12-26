import AppIntents
import Foundation
import WidgetKit

/// Self-contained interactive AppIntents compiled inside `Ioniq6Widgets`.
///
/// Communicates directly with `BlueLinkClient` and `SharedVehicleStore` without importing
/// `CoreBluetooth` or `BridgeCoordinator`, keeping the WidgetKit extension lightweight
/// and guaranteed to compile under `APPLICATION_EXTENSION_API_ONLY = YES`.

// MARK: - 1. Toggle Door Lock

@available(iOS 16.0, *)
public struct WidgetToggleLockIntent: AppIntent {
    public static var title: LocalizedStringResource = "Toggle IONIQ 6 Lock"
    public static var description = IntentDescription(
        "Locks or unlocks your IONIQ 6 directly from the Home Screen widget via Hyundai BlueLink US."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        let store = SharedVehicleStore.shared
        var snapshot = store.loadSnapshot() ?? .placeholder
        let client = BlueLinkClient()

        guard client.isSignedIn else {
            store.notifyWidgets(force: true)
            return .result()
        }

        let targetLocked = !snapshot.locked
        if targetLocked {
            try await client.lock(requireBiometrics: false)
        } else {
            try await client.unlock(requireBiometrics: true)
        }

        snapshot.locked = targetLocked
        snapshot.lastUpdatedMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        store.saveSnapshot(snapshot, reloadWidgets: true, forceWidgetReload: true)
        return .result()
    }
}

// MARK: - 2. Toggle Climate Control

@available(iOS 16.0, *)
public struct WidgetToggleClimateIntent: AppIntent {
    public static var title: LocalizedStringResource = "Toggle IONIQ 6 Climate"
    public static var description = IntentDescription(
        "Starts or stops remote cabin climate control from the Home Screen widget via Hyundai BlueLink US."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        let store = SharedVehicleStore.shared
        var snapshot = store.loadSnapshot() ?? .placeholder
        let client = BlueLinkClient()

        guard client.isSignedIn else {
            store.notifyWidgets(force: true)
            return .result()
        }

        let targetClimateOn = !snapshot.climateOn
        if targetClimateOn {
            let request = BlueLinkClimateRequest(
                targetTempF: snapshot.targetTempF,
                defrostFront: snapshot.defrostFront,
                defrostRear: snapshot.defrostRear,
                steeringWheelHeat: snapshot.steeringWheelHeat,
                driverSeatHeat: snapshot.driverSeatHeat,
                passengerSeatHeat: snapshot.passengerSeatHeat
            )
            try await client.startClimate(request, requireBiometrics: false)
        } else {
            try await client.stopClimate()
        }

        snapshot.climateOn = targetClimateOn
        snapshot.lastUpdatedMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        store.saveSnapshot(snapshot, reloadWidgets: true, forceWidgetReload: true)
        return .result()
    }
}

// MARK: - 3. Cycle Driver Seat Heat

@available(iOS 16.0, *)
public struct WidgetCycleSeatHeatIntent: AppIntent {
    public static var title: LocalizedStringResource = "Cycle Driver Seat Heat"
    public static var description = IntentDescription(
        "Cycles the IONIQ 6 driver seat heater level (Off -> High -> Med -> Low -> Off)."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        let store = SharedVehicleStore.shared
        var snapshot = store.loadSnapshot() ?? .placeholder
        let nextLevel = VehicleSnapshot.nextSeatHeatLevel(from: snapshot.driverSeatHeat)

        snapshot.driverSeatHeat = nextLevel
        snapshot.lastUpdatedMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        store.saveSnapshot(snapshot, reloadWidgets: true, forceWidgetReload: true)

        let client = BlueLinkClient()
        if snapshot.climateOn && client.isSignedIn {
            let request = BlueLinkClimateRequest(
                targetTempF: snapshot.targetTempF,
                defrostFront: snapshot.defrostFront,
                defrostRear: snapshot.defrostRear,
                steeringWheelHeat: snapshot.steeringWheelHeat,
                driverSeatHeat: nextLevel,
                passengerSeatHeat: snapshot.passengerSeatHeat
            )
            try? await client.startClimate(request, requireBiometrics: false)
        }

        return .result()
    }
}

// MARK: - 4. Cycle Battery Preconditioning Mode

@available(iOS 16.0, *)
public struct WidgetCyclePrecondIntent: AppIntent {
    public static var title: LocalizedStringResource = "Cycle Battery Preconditioning"
    public static var description = IntentDescription(
        "Cycles IONIQ 6 battery preconditioning mode between Smart, Always, and Off."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        let store = SharedVehicleStore.shared
        var snapshot = store.loadSnapshot() ?? .placeholder
        let currentMode = store.loadPreconditioningMode()
        let nextMode = currentMode.next

        store.savePreconditioningMode(nextMode)
        snapshot.preconditioningMode = nextMode
        snapshot.lastUpdatedMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        store.saveSnapshot(snapshot, reloadWidgets: true, forceWidgetReload: true)
        return .result()
    }
}
