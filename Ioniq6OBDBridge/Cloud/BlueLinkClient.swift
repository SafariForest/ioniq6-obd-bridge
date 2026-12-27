import Combine
import Foundation
import LocalAuthentication

// MARK: - Biometric Authentication

public protocol BiometricAuthorizing: Sendable {
    func authorize(reason: String) async throws
}

/// Face ID / Touch ID / device passcode verifier used to gate sensitive remote commands
/// (e.g., Unlock / Climate Start) when enabled.
public struct LAContextBiometricAuthorizer: BiometricAuthorizing, Sendable {
    public init() {}

    public func authorize(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"

        var policyError: NSError?
        let policy: LAPolicy
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) {
            policy = .deviceOwnerAuthenticationWithBiometrics
        } else if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) {
            policy = .deviceOwnerAuthentication
        } else {
            throw BlueLinkError.biometricUnavailable(policyError?.localizedDescription ?? "Biometrics unavailable")
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    cont.resume()
                } else {
                    cont.resume(throwing: BlueLinkError.biometricAuthFailed(error?.localizedDescription ?? "Authentication canceled"))
                }
            }
        }
    }
}

// MARK: - BlueLink Models

public struct BlueLinkCredentials: Codable, Equatable, Sendable {
    public let username: String
    public let password: String
    public let pin: String

    public init(username: String, password: String, pin: String) {
        self.username = username
        self.password = password
        self.pin = pin
    }
}

public struct BlueLinkToken: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func isExpired(now: Date = Date(), safetyMarginSeconds: TimeInterval = 90) -> Bool {
        now.addingTimeInterval(safetyMarginSeconds) >= expiresAt
    }
}

public struct BlueLinkVehicle: Codable, Equatable, Identifiable, Sendable {
    public var id: String { regId }
    public let regId: String
    public let vin: String
    public let nickname: String
    public let modelCode: String
    public let vehicleGeneration: String
    public let isEV: Bool

    public init(
        regId: String,
        vin: String,
        nickname: String,
        modelCode: String,
        vehicleGeneration: String = "3",
        isEV: Bool = true
    ) {
        self.regId = regId
        self.vin = vin
        self.nickname = nickname
        self.modelCode = modelCode
        self.vehicleGeneration = vehicleGeneration
        self.isEV = isEV
    }
}

public struct BlueLinkClimateRequest: Codable, Equatable, Sendable {
    public var targetTempF: Double
    public var defrostFront: Bool
    public var defrostRear: Bool
    public var steeringWheelHeat: Bool
    public var driverSeatHeat: Int
    public var passengerSeatHeat: Int
    public var durationMinutes: Int

    public init(
        targetTempF: Double = 70.0,
        defrostFront: Bool = false,
        defrostRear: Bool = false,
        steeringWheelHeat: Bool = false,
        driverSeatHeat: Int = 0,
        passengerSeatHeat: Int = 0,
        durationMinutes: Int = 10
    ) {
        self.targetTempF = min(max(targetTempF, 62.0), 82.0)
        self.defrostFront = defrostFront
        self.defrostRear = defrostRear
        self.steeringWheelHeat = steeringWheelHeat
        self.driverSeatHeat = VehicleSnapshot.clampSeatLevel(driverSeatHeat)
        self.passengerSeatHeat = VehicleSnapshot.clampSeatLevel(passengerSeatHeat)
        self.durationMinutes = min(max(durationMinutes, 1), 15)
    }
}

/// Decoded remote vehicle status from Hyundai BlueLink US (`/ac/v2/rcs/rvs/vehicleStatus`).
public struct BlueLinkVehicleStatus: Codable, Equatable, Sendable {
    public var socDisplayPct: Double?
    public var rangeMiles: Double?
    public var charging: Bool?
    public var dcCharging: Bool?
    public var acCharging: Bool?
    public var pluggedIn: Bool?
    public var chargeLimitAC: Int?
    public var chargeLimitDC: Int?
    public var timeToTargetMin: Int?
    public var aux12vPct: Int?
    public var aux12vV: Double?

    public var climateOn: Bool?
    public var cabinTempF: Double?
    public var targetTempF: Double?
    public var defrostFront: Bool?
    public var defrostRear: Bool?
    public var steeringWheelHeat: Bool?
    public var driverSeatHeat: Int?
    public var passengerSeatHeat: Int?

    public var locked: Bool?
    public var doorFL: Bool?
    public var doorFR: Bool?
    public var doorRL: Bool?
    public var doorRR: Bool?
    public var trunkOpen: Bool?
    public var hoodOpen: Bool?
    public var chargePortOpen: Bool?
    public var tpmsPsi: TPMSReadings?
    public var latitude: Double?
    public var longitude: Double?
    public var timestampMs: Int64

    public init(
        socDisplayPct: Double? = nil,
        rangeMiles: Double? = nil,
        charging: Bool? = nil,
        dcCharging: Bool? = nil,
        acCharging: Bool? = nil,
        pluggedIn: Bool? = nil,
        chargeLimitAC: Int? = nil,
        chargeLimitDC: Int? = nil,
        timeToTargetMin: Int? = nil,
        aux12vPct: Int? = nil,
        aux12vV: Double? = nil,
        climateOn: Bool? = nil,
        cabinTempF: Double? = nil,
        targetTempF: Double? = nil,
        defrostFront: Bool? = nil,
        defrostRear: Bool? = nil,
        steeringWheelHeat: Bool? = nil,
        driverSeatHeat: Int? = nil,
        passengerSeatHeat: Int? = nil,
        locked: Bool? = nil,
        doorFL: Bool? = nil,
        doorFR: Bool? = nil,
        doorRL: Bool? = nil,
        doorRR: Bool? = nil,
        trunkOpen: Bool? = nil,
        hoodOpen: Bool? = nil,
        chargePortOpen: Bool? = nil,
        tpmsPsi: TPMSReadings? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) {
        self.socDisplayPct = socDisplayPct
        self.rangeMiles = rangeMiles
        self.charging = charging
        self.dcCharging = dcCharging
        self.acCharging = acCharging
        self.pluggedIn = pluggedIn
        self.chargeLimitAC = chargeLimitAC
        self.chargeLimitDC = chargeLimitDC
        self.timeToTargetMin = timeToTargetMin
        self.aux12vPct = aux12vPct
        self.aux12vV = aux12vV
        self.climateOn = climateOn
        self.cabinTempF = cabinTempF
        self.targetTempF = targetTempF
        self.defrostFront = defrostFront
        self.defrostRear = defrostRear
        self.steeringWheelHeat = steeringWheelHeat
        self.driverSeatHeat = driverSeatHeat
        self.passengerSeatHeat = passengerSeatHeat
        self.locked = locked
        self.doorFL = doorFL
        self.doorFR = doorFR
        self.doorRL = doorRL
        self.doorRR = doorRR
        self.trunkOpen = trunkOpen
        self.hoodOpen = hoodOpen
        self.chargePortOpen = chargePortOpen
        self.tpmsPsi = tpmsPsi
        self.latitude = latitude
        self.longitude = longitude
        self.timestampMs = timestampMs
    }
}

public enum BlueLinkError: Error, LocalizedError, Equatable, Sendable {
    case notSignedIn
    case noVehicleSelected
    case invalidURL
    case invalidResponse
    case unauthorized(String)
    case serverError(Int, String)
    case biometricUnavailable(String)
    case biometricAuthFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "BlueLink account is not signed in."
        case .noVehicleSelected:
            return "No enrolled BlueLink vehicle found."
        case .invalidURL:
            return "Failed to construct BlueLink API URL."
        case .invalidResponse:
            return "Unexpected response from Hyundai BlueLink US."
        case .unauthorized(let msg):
            return "BlueLink authorization failed: \(msg)"
        case .serverError(let code, let msg):
            return "BlueLink error (\(code)): \(msg)"
        case .biometricUnavailable(let msg):
            return "Biometric verification unavailable: \(msg)"
        case .biometricAuthFailed(let msg):
            return "Biometric verification failed: \(msg)"
        }
    }
}

// MARK: - Hyundai BlueLink US Client

/// Native Swift `async/await` client for Hyundai BlueLink US (`https://api.telematics.hyundaiusa.com`).
///
/// 100% decoupled and opt-in: if the user has not signed into BlueLink, OBD-II and Head-Unit Sync
/// continue working seamlessly with zero network requests or errors.
@MainActor
public final class BlueLinkClient: ObservableObject {
    nonisolated public static let defaultBaseURL = URL(string: "https://api.telematics.hyundaiusa.com")!

    private enum KeychainKeys {
        static let credentials = "bluelink.us.credentials"
        static let token = "bluelink.us.token"
        static let vehicle = "bluelink.us.selectedVehicle"
    }

    private enum APIConstants {
        static let clientID = "m66129Bb-em93-SPAHYN-bZ91-am4540zp19920"
        static let clientSecret = "v558o935-6nne-423i-baa8"
    }

    @Published public private(set) var isSignedIn: Bool = false
    @Published public private(set) var username: String?
    @Published public private(set) var vehicles: [BlueLinkVehicle] = []
    @Published public private(set) var selectedVehicle: BlueLinkVehicle?
    @Published public private(set) var lastStatus: BlueLinkVehicleStatus?
    @Published public private(set) var lastCommandResult: String?
    @Published public private(set) var lastError: String?
    @Published public private(set) var isBusy: Bool = false

    private let baseURL: URL
    private let session: URLSession
    private let keychain: KeychainStoring
    private let biometrics: BiometricAuthorizing

    private var cachedCredentials: BlueLinkCredentials?
    private var cachedToken: BlueLinkToken?

    public init(
        baseURL: URL = BlueLinkClient.defaultBaseURL,
        session: URLSession? = nil,
        keychain: KeychainStoring = KeychainStore.shared,
        biometrics: BiometricAuthorizing = LAContextBiometricAuthorizer()
    ) {
        self.baseURL = baseURL
        self.keychain = keychain
        self.biometrics = biometrics

        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 30.0
            cfg.timeoutIntervalForResource = 60.0
            self.session = URLSession(configuration: cfg)
        }

        hydrateFromKeychain()
    }

    // MARK: - Authentication

    /// Signs into Hyundai BlueLink US, persists credentials/tokens in Keychain,
    /// loads enrolled vehicles, and fetches initial cached EV status.
    @discardableResult
    public func signIn(username: String, password: String, pin: String) async throws -> [BlueLinkVehicle] {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let creds = BlueLinkCredentials(username: trimmedUser, password: password, pin: pin)
        isBusy = true
        lastError = nil
        defer { isBusy = false }

        do {
            let token = try await authenticateWithPassword(creds)
            try keychain.saveCodable(creds, forKey: KeychainKeys.credentials)
            try keychain.saveCodable(token, forKey: KeychainKeys.token)

            self.cachedCredentials = creds
            self.cachedToken = token
            self.username = trimmedUser
            self.isSignedIn = true

            let enrolled = try await fetchVehicles()
            if let preferred = enrolled.first(where: { $0.isEV }) ?? enrolled.first {
                selectVehicle(preferred)
                _ = try? await fetchVehicleStatus(forceRemote: false)
            }
            return enrolled
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Signs out and removes all stored BlueLink credentials & tokens from Keychain.
    public func signOut() {
        try? keychain.deleteValue(forKey: KeychainKeys.credentials)
        try? keychain.deleteValue(forKey: KeychainKeys.token)
        try? keychain.deleteValue(forKey: KeychainKeys.vehicle)
        cachedCredentials = nil
        cachedToken = nil
        username = nil
        isSignedIn = false
        vehicles = []
        selectedVehicle = nil
        lastStatus = nil
        lastCommandResult = nil
        lastError = nil
    }

    public func selectVehicle(_ vehicle: BlueLinkVehicle) {
        selectedVehicle = vehicle
        try? keychain.saveCodable(vehicle, forKey: KeychainKeys.vehicle)
    }

    // MARK: - Vehicle Discovery & Status

    @discardableResult
    public func fetchVehicles() async throws -> [BlueLinkVehicle] {
        guard let creds = cachedCredentials else { throw BlueLinkError.notSignedIn }
        let token = try await ensureValidToken()
        let encodedUser = creds.username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? creds.username
        let data = try await sendRequest(
            method: "GET",
            path: "/ac/v2/enrollment/details/\(encodedUser)",
            token: token,
            includeVehicleHeaders: false
        )
        let parsed = try Self.parseEnrolledVehicles(from: data)
        self.vehicles = parsed
        if selectedVehicle == nil, let first = parsed.first(where: { $0.isEV }) ?? parsed.first {
            selectVehicle(first)
        }
        return parsed
    }

    /// Fetches vehicle status from Hyundai BlueLink US.
    /// - Parameter forceRemote: When `false`, returns cached cloud status instantly (zero 12V wake).
    ///   When `true`, wakes the vehicle modem for a live refresh.
    @discardableResult
    public func fetchVehicleStatus(forceRemote: Bool = false) async throws -> BlueLinkVehicleStatus {
        guard isSignedIn else { throw BlueLinkError.notSignedIn }
        isBusy = true
        lastError = nil
        defer { isBusy = false }

        do {
            let token = try await ensureValidToken()
            let data = try await sendRequest(
                method: "GET",
                path: "/ac/v2/rcs/rvs/vehicleStatus",
                token: token,
                extraHeaders: ["refresh": forceRemote ? "true" : "false"],
                includeVehicleHeaders: true
            )
            let status = try Self.parseVehicleStatus(from: data)
            lastStatus = status
            return status
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    // MARK: - Remote Commands

    public func lock(requireBiometrics: Bool = false) async throws {
        if requireBiometrics {
            try await biometrics.authorize(reason: "Authorize locking your IONIQ 6")
        }
        try await executeRemoteCommand(
            name: "Lock Doors",
            path: "/ac/v2/rcs/rdo/on",
            body: ["userName": cachedCredentials?.username ?? "", "vin": selectedVehicle?.vin ?? ""]
        )
    }

    public func unlock(requireBiometrics: Bool = true) async throws {
        if requireBiometrics {
            try await biometrics.authorize(reason: "Authorize unlocking your IONIQ 6")
        }
        try await executeRemoteCommand(
            name: "Unlock Doors",
            path: "/ac/v2/rcs/rdo/off",
            body: ["userName": cachedCredentials?.username ?? "", "vin": selectedVehicle?.vin ?? ""]
        )
    }

    public func startClimate(
        _ request: BlueLinkClimateRequest = BlueLinkClimateRequest(),
        requireBiometrics: Bool = false
    ) async throws {
        if requireBiometrics {
            try await biometrics.authorize(reason: "Authorize starting IONIQ 6 climate control")
        }
        let body: [String: Any] = [
            "airCtrl": 1,
            "airTemp": [
                "unit": 1, // Fahrenheit (US)
                "value": String(Int(request.targetTempF.rounded()))
            ],
            "defrost": request.defrostFront,
            "heating1": Self.encodeHeatingBitmask(rearDefrost: request.defrostRear, steeringWheel: request.steeringWheelHeat),
            "igniOnDuration": request.durationMinutes,
            "seatHeaterVentInfo": [
                "drvSeatHeatState": Self.encodeSeatHeatLevel(request.driverSeatHeat),
                "astSeatHeatState": Self.encodeSeatHeatLevel(request.passengerSeatHeat)
            ],
            "username": cachedCredentials?.username ?? "",
            "vin": selectedVehicle?.vin ?? ""
        ]
        try await executeRemoteCommand(
            name: "Start Climate (\(Int(request.targetTempF.rounded()))°F)",
            path: "/ac/v2/rcs/rsc/start",
            body: body
        )
    }

    public func stopClimate() async throws {
        try await executeRemoteCommand(
            name: "Stop Climate",
            path: "/ac/v2/rcs/rsc/stop",
            body: ["username": cachedCredentials?.username ?? "", "vin": selectedVehicle?.vin ?? ""]
        )
    }

    public func startCharge() async throws {
        try await executeRemoteCommand(
            name: "Start Charging",
            path: "/ac/v2/rcs/evc/charge/start",
            body: ["chargeRatio": 100]
        )
    }

    public func stopCharge() async throws {
        try await executeRemoteCommand(
            name: "Stop Charging",
            path: "/ac/v2/rcs/evc/charge/stop",
            body: [:]
        )
    }

    public func setChargeLimits(ac: Int, dc: Int) async throws {
        let clampedAC = Self.snapChargeLimit(ac)
        let clampedDC = Self.snapChargeLimit(dc)
        let body: [String: Any] = [
            "targetSOClist": [
                ["plugType": 0, "targetSOClevel": clampedDC],
                ["plugType": 1, "targetSOClevel": clampedAC]
            ]
        ]
        try await executeRemoteCommand(
            name: "Set Charge Limits (AC \(clampedAC)% / DC \(clampedDC)%)",
            path: "/ac/v2/rcs/evc/charge/limit",
            body: body
        )
    }

    public func honkAndLights() async throws {
        try await executeRemoteCommand(
            name: "Honk & Lights",
            path: "/ac/v2/rcs/rhl/start",
            body: ["horn": true, "lights": true]
        )
    }

    /// Triggers Hyundai Surround View Monitor (360° camera capture) on supported trims.
    public func requestSurroundView360() async throws {
        try await executeRemoteCommand(
            name: "360° Surround View Capture",
            path: "/ac/v2/rcs/svm/capture",
            body: ["username": cachedCredentials?.username ?? "", "vin": selectedVehicle?.vin ?? ""]
        )
    }

    // MARK: - Token Management

    public func ensureValidToken() async throws -> BlueLinkToken {
        if let token = cachedToken, !token.isExpired() {
            return token
        }
        guard let creds = cachedCredentials else {
            throw BlueLinkError.notSignedIn
        }
        if let refresh = cachedToken?.refreshToken, !refresh.isEmpty {
            if let refreshed = try? await refreshAccessToken(refreshToken: refresh) {
                cachedToken = refreshed
                try? keychain.saveCodable(refreshed, forKey: KeychainKeys.token)
                return refreshed
            }
        }
        let fresh = try await authenticateWithPassword(creds)
        cachedToken = fresh
        try? keychain.saveCodable(fresh, forKey: KeychainKeys.token)
        return fresh
    }

    // MARK: - Pure Static Parsers (Unit-Testable)

    public nonisolated static func parseEnrolledVehicles(from data: Data) throws -> [BlueLinkVehicle] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BlueLinkError.invalidResponse
        }
        let list = (root["enrolledVehicleDetails"] as? [[String: Any]])
            ?? (root["vehicles"] as? [[String: Any]])
            ?? []

        return list.compactMap { entry -> BlueLinkVehicle? in
            let details = (entry["vehicleDetails"] as? [String: Any]) ?? entry
            guard let regId = stringValue(details, keys: ["regid", "regId", "vehicleId"]),
                  let vin = stringValue(details, keys: ["vin", "VIN"]) else {
                return nil
            }
            let nickname = stringValue(details, keys: ["nickName", "nickname", "modelName"]) ?? "IONIQ 6"
            let modelCode = stringValue(details, keys: ["modelCode", "model", "vehicleModel"]) ?? "CE"
            let gen = stringValue(details, keys: ["vehicleGeneration", "gen"]) ?? "3"
            let evFlag = (boolValue(details, keys: ["evStatus", "isEV"])
                ?? (stringValue(details, keys: ["evStatus"])?.uppercased() == "E"))
                || modelCode.uppercased().contains("CE")
                || nickname.uppercased().contains("IONIQ")

            return BlueLinkVehicle(
                regId: regId,
                vin: vin,
                nickname: nickname,
                modelCode: modelCode,
                vehicleGeneration: gen,
                isEV: evFlag
            )
        }
    }

    /// Parses Hyundai BlueLink US `/ac/v2/rcs/rvs/vehicleStatus` responses (supports both
    /// standard US `vehicleStatus` envelope and nested `resMsg.vehicleStatusInfo.vehicleStatus`).
    public nonisolated static func parseVehicleStatus(from data: Data) throws -> BlueLinkVehicleStatus {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BlueLinkError.invalidResponse
        }

        let resMsg = root["resMsg"] as? [String: Any]
        let statusInfo = resMsg?["vehicleStatusInfo"] as? [String: Any]
        let vs = (root["vehicleStatus"] as? [String: Any])
            ?? (statusInfo?["vehicleStatus"] as? [String: Any])
            ?? root

        let ev = vs["evStatus"] as? [String: Any]
        let doorOpen = vs["doorOpen"] as? [String: Any]
        let seatState = vs["seatHeaterVentState"] as? [String: Any]
        let battery = vs["battery"] as? [String: Any]
        let location = (root["vehicleLocation"] as? [String: Any])
            ?? (statusInfo?["vehicleLocation"] as? [String: Any])
            ?? (vs["vehicleLocation"] as? [String: Any])
        let coord = location?["coord"] as? [String: Any]

        var status = BlueLinkVehicleStatus()

        // EV Battery & Charging
        if let ev {
            status.socDisplayPct = doubleValue(ev, keys: ["batteryStatus", "soc", "socDisplayPct"])
            status.charging = boolValue(ev, keys: ["batteryCharge", "charging"])

            if let plugin = intValue(ev, keys: ["batteryPlugin", "plugin"]) {
                status.pluggedIn = plugin > 0
                // Hyundai US plugin codes: 0 = unplugged, 1 = DC fast charger, 2 = AC portable/wallbox
                status.dcCharging = (status.charging == true) && (plugin == 1)
                status.acCharging = (status.charging == true) && (plugin >= 2)
                if status.chargePortOpen == nil {
                    status.chargePortOpen = plugin > 0
                }
            }

            // EV Range (handles drvDistance[0].rangeByFuel.evModeRange or flat evRange)
            if let drvList = ev["drvDistance"] as? [[String: Any]],
               let first = drvList.first,
               let rangeByFuel = first["rangeByFuel"] as? [String: Any],
               let evMode = (rangeByFuel["evModeRange"] as? [String: Any]) ?? (rangeByFuel["totalAvailableRange"] as? [String: Any]),
               let rawVal = doubleValue(evMode, keys: ["value"]) {
                let unit = intValue(evMode, keys: ["unit"]) ?? 3 // 3 = miles, 1 = km
                status.rangeMiles = round1(unit == 1 ? rawVal * 0.621371 : rawVal)
            } else if let directRange = doubleValue(ev, keys: ["rangeMiles", "range_miles"]) {
                status.rangeMiles = round1(directRange)
            }

            // Remaining charge time
            if let remain = ev["remainTime2"] as? [String: Any],
               let atc = remain["atc"] as? [String: Any],
               let mins = intValue(atc, keys: ["value"]), mins > 0 {
                status.timeToTargetMin = mins
            }

            // Charge limits (AC plugType == 1, DC plugType == 0)
            if let reserve = ev["reserveChargeInfos"] as? [String: Any],
               let targets = reserve["targetSOClist"] as? [[String: Any]] {
                for entry in targets {
                    guard let plugType = intValue(entry, keys: ["plugType"]),
                          let level = intValue(entry, keys: ["targetSOClevel"]) else { continue }
                    if plugType == 0 { status.chargeLimitDC = VehicleSnapshot.clampChargeLimit(level) }
                    if plugType == 1 { status.chargeLimitAC = VehicleSnapshot.clampChargeLimit(level) }
                }
            }
        }

        // 12V Aux battery
        if let battery {
            status.aux12vPct = intValue(battery, keys: ["batSoc"])
            status.aux12vV = doubleValue(battery, keys: ["batVolt", "voltage"])
        }

        // Climate
        status.climateOn = boolValue(vs, keys: ["airCtrlOn", "climateOn"])
        status.defrostFront = boolValue(vs, keys: ["defrost", "defrostFront"])
        status.defrostRear = boolValue(vs, keys: ["sideBackWindowHeat", "defrostRear"])
        status.steeringWheelHeat = boolValue(vs, keys: ["steerWheelHeat", "steeringWheelHeat"])

        if let airTemp = vs["airTemp"] as? [String: Any],
           let rawTemp = airTemp["value"] {
            let unit = intValue(airTemp, keys: ["unit"]) ?? 1 // 1 = F, 0 = C
            let parsedF = parseHyundaiTempF(rawValue: rawTemp, unit: unit, climateOn: status.climateOn ?? false)
            if let parsedF {
                status.targetTempF = parsedF
            }
        }
        status.cabinTempF = doubleValue(vs, keys: ["cabinTempF", "insideTempF"])

        if let seatState {
            if let rawDrv = intValue(seatState, keys: ["drvSeatHeatState", "driverSeatHeat"]) {
                status.driverSeatHeat = decodeSeatHeatLevel(rawDrv)
            }
            if let rawPas = intValue(seatState, keys: ["astSeatHeatState", "passengerSeatHeat"]) {
                status.passengerSeatHeat = decodeSeatHeatLevel(rawPas)
            }
        }

        // Body & Security
        status.locked = boolValue(vs, keys: ["doorLock", "locked"])
        if let doorOpen {
            status.doorFL = boolValue(doorOpen, keys: ["frontLeft", "fl"])
            status.doorFR = boolValue(doorOpen, keys: ["frontRight", "fr"])
            status.doorRL = boolValue(doorOpen, keys: ["backLeft", "rearLeft", "rl"])
            status.doorRR = boolValue(doorOpen, keys: ["backRight", "rearRight", "rr"])
        }
        status.trunkOpen = boolValue(vs, keys: ["trunkOpen", "trunk"])
        status.hoodOpen = boolValue(vs, keys: ["hoodOpen", "hood"])
        if let explicitChargePort = boolValue(vs, keys: ["chargePortOpen", "chargeDoorOpen"]) {
            status.chargePortOpen = explicitChargePort
        }

        // TPMS (numeric PSI if provided)
        if let tpmsObj = (vs["tpms"] as? [String: Any]) ?? (vs["tirePressure"] as? [String: Any]) {
            let readings = TPMSReadings(
                fl: doubleValue(tpmsObj, keys: ["fl", "frontLeft", "tirePressureLampFL"]),
                fr: doubleValue(tpmsObj, keys: ["fr", "frontRight", "tirePressureLampFR"]),
                rl: doubleValue(tpmsObj, keys: ["rl", "rearLeft", "tirePressureLampRL"]),
                rr: doubleValue(tpmsObj, keys: ["rr", "rearRight", "tirePressureLampRR"])
            )
            if readings.hasAnyReading {
                status.tpmsPsi = readings
            }
        }

        // GPS Coordinates
        if let coord {
            status.latitude = doubleValue(coord, keys: ["lat", "latitude"])
            status.longitude = doubleValue(coord, keys: ["lon", "lng", "longitude"])
        } else if let location {
            status.latitude = doubleValue(location, keys: ["lat", "latitude"])
            status.longitude = doubleValue(location, keys: ["lon", "lng", "longitude"])
        }

        // Timestamp (`dateTime` format `yyyyMMddHHmmss` UTC or ISO-8601)
        if let dtStr = stringValue(vs, keys: ["dateTime", "time"]),
           let parsedDate = parseBlueLinkDate(dtStr) {
            status.timestampMs = Int64((parsedDate.timeIntervalSince1970 * 1000.0).rounded())
        } else {
            status.timestampMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        }

        return status
    }

    // MARK: - Hyundai Encoding / Decoding Helpers

    /// Decodes Hyundai BlueLink seat heater codes (6=Low/1, 7=Med/2, 8=High/3, 0/1/2=Off)
    /// as well as plain 0...3 levels.
    public nonisolated static func decodeSeatHeatLevel(_ raw: Int) -> Int {
        switch raw {
        case 6: return 1
        case 7: return 2
        case 8: return 3
        case 0...3: return raw
        default: return 0
        }
    }

    /// Encodes 0...3 UI seat heater level into Hyundai BlueLink US API code.
    public nonisolated static func encodeSeatHeatLevel(_ level: Int) -> Int {
        switch VehicleSnapshot.clampSeatLevel(level) {
        case 1: return 6
        case 2: return 7
        case 3: return 8
        default: return 2 // Off
        }
    }

    /// Encodes Hyundai US `heating1` flags (1 = rear defrost, 3 = steering wheel, 4 = both).
    public nonisolated static func encodeHeatingBitmask(rearDefrost: Bool, steeringWheel: Bool) -> Int {
        switch (rearDefrost, steeringWheel) {
        case (true, true): return 4
        case (false, true): return 3
        case (true, false): return 1
        case (false, false): return 0
        }
    }

    private nonisolated static func snapChargeLimit(_ pct: Int) -> Int {
        let clamped = VehicleSnapshot.clampChargeLimit(pct)
        return Int((Double(clamped) / 10.0).rounded()) * 10
    }

    private nonisolated static func parseHyundaiTempF(rawValue: Any, unit: Int, climateOn: Bool = true) -> Double? {
        if let num = rawValue as? Double {
            if unit == 0, (10.0...35.0).contains(num) { return round1(num * 9.0 / 5.0 + 32.0) }
            if unit == 1, (55.0...90.0).contains(num) { return round1(num) }
            return nil
        }
        if let num = rawValue as? Int {
            let d = Double(num)
            if unit == 0, (10.0...35.0).contains(d) { return round1(d * 9.0 / 5.0 + 32.0) }
            if unit == 1, (55.0...90.0).contains(d) { return round1(d) }
            return nil
        }
        guard let str = rawValue as? String else { return nil }
        let upper = str.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper.isEmpty { return nil }
        if upper == "LO" { return climateOn ? 62.0 : nil }
        if upper == "HI" { return 82.0 }
        if let direct = Double(upper) {
            if unit == 0, (10.0...35.0).contains(direct) {
                return round1(direct * 9.0 / 5.0 + 32.0)
            }
            if unit == 1, (55.0...90.0).contains(direct) {
                return round1(direct)
            }
        }
        // Hyundai hex code (e.g. "0E" / "0EH" -> 0x0E = 14 -> 70°F; "00H"/"01H"/"02H" when climate is off = unset sentinel)
        let hexClean = upper.hasSuffix("H") ? String(upper.dropLast()) : upper
        if let hexByte = UInt8(hexClean, radix: 16) {
            if !climateOn && hexByte <= 0x02 {
                return nil
            }
            if unit == 1 {
                return Double(min(max(Int(hexByte) + 56, 62), 82))
            } else {
                let celsius = 14.0 + (Double(hexByte) * 0.5)
                return round1(celsius * 9.0 / 5.0 + 32.0)
            }
        }
        return nil
    }

    private nonisolated static func parseBlueLinkDate(_ str: String) -> Date? {
        let compact = DateFormatter()
        compact.locale = Locale(identifier: "en_US_POSIX")
        compact.timeZone = TimeZone(secondsFromGMT: 0)
        compact.dateFormat = "yyyyMMddHHmmss"
        if let d = compact.date(from: str) {
            return d
        }
        let iso = ISO8601DateFormatter()
        return iso.date(from: str)
    }

    // MARK: - Private Networking

    private func hydrateFromKeychain() {
        cachedCredentials = try? keychain.loadCodable(BlueLinkCredentials.self, forKey: KeychainKeys.credentials)
        cachedToken = try? keychain.loadCodable(BlueLinkToken.self, forKey: KeychainKeys.token)
        selectedVehicle = try? keychain.loadCodable(BlueLinkVehicle.self, forKey: KeychainKeys.vehicle)
        username = cachedCredentials?.username
        isSignedIn = (cachedCredentials != nil)
    }

    private func authenticateWithPassword(_ creds: BlueLinkCredentials) async throws -> BlueLinkToken {
        let payload: [String: Any] = [
            "username": creds.username,
            "password": creds.password
        ]
        let data = try await sendRequest(
            method: "POST",
            path: "/v2/ac/oauth/token",
            token: nil,
            body: payload,
            includeVehicleHeaders: false
        )
        return try parseTokenResponse(data)
    }

    private func refreshAccessToken(refreshToken: String) async throws -> BlueLinkToken {
        let payload: [String: Any] = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        let data = try await sendRequest(
            method: "POST",
            path: "/v2/ac/oauth/token",
            token: nil,
            body: payload,
            includeVehicleHeaders: false
        )
        return try parseTokenResponse(data)
    }

    private func parseTokenResponse(_ data: Data) throws -> BlueLinkToken {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = obj["access_token"] as? String, !access.isEmpty else {
            throw BlueLinkError.unauthorized("Missing access_token in OAuth response")
        }
        let refresh = obj["refresh_token"] as? String
        let expiresIn: Double
        if let sec = obj["expires_in"] as? Double {
            expiresIn = sec
        } else if let sec = obj["expires_in"] as? Int {
            expiresIn = Double(sec)
        } else if let str = obj["expires_in"] as? String, let sec = Double(str) {
            expiresIn = sec
        } else {
            expiresIn = 3600.0
        }
        return BlueLinkToken(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
    }

    private func executeRemoteCommand(name: String, path: String, body: [String: Any]) async throws {
        guard isSignedIn else { throw BlueLinkError.notSignedIn }
        guard selectedVehicle != nil else { throw BlueLinkError.noVehicleSelected }

        isBusy = true
        lastError = nil
        defer { isBusy = false }

        do {
            let token = try await ensureValidToken()
            _ = try await sendRequest(
                method: "POST",
                path: path,
                token: token,
                body: body,
                includeVehicleHeaders: true
            )
            lastCommandResult = "\(name) sent"
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    private func sendRequest(
        method: String,
        path: String,
        token: BlueLinkToken?,
        body: [String: Any]? = nil,
        extraHeaders: [String: String] = [:],
        includeVehicleHeaders: Bool
    ) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw BlueLinkError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(APIConstants.clientID, forHTTPHeaderField: "client_id")
        req.setValue(APIConstants.clientSecret, forHTTPHeaderField: "clientSecret")
        req.setValue("H", forHTTPHeaderField: "brandIndicator")
        req.setValue("SPA", forHTTPHeaderField: "origin")
        req.setValue("SPA", forHTTPHeaderField: "from")
        req.setValue("ISS", forHTTPHeaderField: "to")
        req.setValue("0", forHTTPHeaderField: "language")
        let tzOffsetHours = TimeZone.current.secondsFromGMT() / 3600
        req.setValue(String(tzOffsetHours), forHTTPHeaderField: "offset")

        if let token {
            req.setValue(token.accessToken, forHTTPHeaderField: "accessToken")
        }
        if let creds = cachedCredentials {
            req.setValue(creds.username, forHTTPHeaderField: "username")
            if includeVehicleHeaders {
                req.setValue(creds.pin, forHTTPHeaderField: "blueLinkServicePin")
            }
        }
        if includeVehicleHeaders {
            guard let vehicle = selectedVehicle else {
                throw BlueLinkError.noVehicleSelected
            }
            req.setValue(vehicle.regId, forHTTPHeaderField: "registrationId")
            req.setValue(vehicle.vin, forHTTPHeaderField: "vin")
            req.setValue(vehicle.vehicleGeneration, forHTTPHeaderField: "vehicleGeneration")
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw BlueLinkError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            let msg = Self.extractFriendlyErrorMessage(from: data) ?? "Unauthorized"
            throw BlueLinkError.unauthorized(msg)
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = Self.extractFriendlyErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw BlueLinkError.serverError(http.statusCode, msg)
        }
        return data
    }

    private nonisolated static func extractFriendlyErrorMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let subCode = (obj["errorSubCode"] as? String) ?? ""
            if subCode == "HT_533" {
                return "Car is still finishing the previous BlueLink command — wait ~15s and retry."
            }
            if let msg = obj["errorMessage"] as? String, !msg.isEmpty {
                return msg
            }
            if let msg = obj["message"] as? String, !msg.isEmpty {
                return msg
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw : nil
    }

    // MARK: - JSON Extraction Helpers

    private nonisolated static func stringValue(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = dict[key] as? String, !s.isEmpty { return s }
            if let n = dict[key] as? NSNumber { return n.stringValue }
        }
        return nil
    }

    private nonisolated static func boolValue(_ dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let b = val as? Bool { return b }
            if let n = val as? NSNumber { return n.intValue != 0 }
            if let s = val as? String {
                switch s.lowercased() {
                case "true", "1", "yes", "on": return true
                case "false", "0", "no", "off": return false
                default: break
                }
            }
        }
        return nil
    }

    private nonisolated static func doubleValue(_ dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let d = val as? Double { return d }
            if let n = val as? NSNumber { return n.doubleValue }
            if let s = val as? String, let d = Double(s) { return d }
        }
        return nil
    }

    private nonisolated static func intValue(_ dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            guard let val = dict[key] else { continue }
            if let i = val as? Int { return i }
            if let n = val as? NSNumber { return n.intValue }
            if let s = val as? String, let i = Int(s) { return i }
        }
        return nil
    }

    private nonisolated static func round1(_ v: Double) -> Double { (v * 10.0).rounded() / 10.0 }
}
