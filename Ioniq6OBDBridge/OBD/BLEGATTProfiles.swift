import CoreBluetooth
import Foundation

/// Known BLE ELM327 transparent UART GATT profiles.
/// Order matches verified adapter layouts from ObdDongle.java.
public struct BLEGATTProfile: Equatable {
    public let name: String
    public let serviceUUID: CBUUID
    public let notifyUUID: CBUUID
    public let writeUUID: CBUUID
    public let isHeuristic: Bool

    public static let known: [BLEGATTProfile] = [
        BLEGATTProfile(
            name: "FFF0 (Veepeak OBDCheck BLE / OBDLink CX)",
            serviceUUID: CBUUID(string: "FFF0"),
            notifyUUID: CBUUID(string: "FFF1"),
            writeUUID: CBUUID(string: "FFF2"),
            isHeuristic: false
        ),
        BLEGATTProfile(
            name: "FFE0 (HM-10 BLE ELM327 clones)",
            serviceUUID: CBUUID(string: "FFE0"),
            notifyUUID: CBUUID(string: "FFE1"),
            writeUUID: CBUUID(string: "FFE1"),
            isHeuristic: false
        ),
        BLEGATTProfile(
            name: "Nordic UART (NUS)",
            serviceUUID: CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"),
            notifyUUID: CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"),
            writeUUID: CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"),
            isHeuristic: false
        ),
        BLEGATTProfile(
            name: "18F0 (Vgate vLinker MC+ BLE)",
            serviceUUID: CBUUID(string: "18F0"),
            notifyUUID: CBUUID(string: "2AF0"),
            writeUUID: CBUUID(string: "2AF1"),
            isHeuristic: false
        ),
        BLEGATTProfile(
            name: "Vgate iCar Pro BLE",
            serviceUUID: CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"),
            notifyUUID: CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"),
            writeUUID: CBUUID(string: "BEF8D6C9-9C21-4C9E-B632-BD58C1009F9F"),
            isHeuristic: false
        )
    ]

    /// Explicit service UUID list required for iOS background BLE scanning (`bluetooth-central`).
    public static let scanServiceUUIDs: [CBUUID] = known.map(\.serviceUUID)

    /// Name tokens commonly advertised by ELM327 BLE dongles.
    public static let nameTokens: [String] = [
        "VEEPEAK", "OBDCHECK", "OBDLINK", "VLINK", "VGATE", "ICAR",
        "OBD", "ELM", "CARISTA", "IOS-VLINK", "SCANTOOL", "KONNWEI"
    ]

    public static func looksLikeOBDDongle(name: String?) -> Bool {
        guard let u = name?.uppercased(), !u.isEmpty else { return false }
        return nameTokens.contains { u.contains($0) }
    }

    public static func match(services: [CBService]) -> (profile: BLEGATTProfile, notify: CBCharacteristic, write: CBCharacteristic)? {
        for profile in known {
            guard let svc = services.first(where: { $0.uuid == profile.serviceUUID }),
                  let chars = svc.characteristics,
                  let notify = chars.first(where: { $0.uuid == profile.notifyUUID && ($0.properties.contains(.notify) || $0.properties.contains(.indicate)) }),
                  let write = chars.first(where: { $0.uuid == profile.writeUUID && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)) })
            else { continue }
            return (profile, notify, write)
        }
        // Heuristic fallback (skip standard GAP/GATT/Device Info services)
        let skip: Set<CBUUID> = [CBUUID(string: "1800"), CBUUID(string: "1801"), CBUUID(string: "180A")]
        for svc in services where !skip.contains(svc.uuid) {
            guard let chars = svc.characteristics else { continue }
            let notify = chars.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
            let write = chars.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
            if let notify, let write {
                let guess = BLEGATTProfile(
                    name: "Heuristic (\(svc.uuid.uuidString))",
                    serviceUUID: svc.uuid,
                    notifyUUID: notify.uuid,
                    writeUUID: write.uuid,
                    isHeuristic: true
                )
                return (guess, notify, write)
            }
        }
        return nil
    }
}
