import Foundation

/// Hard read-only allow-list guarding every single command sent to the ELM327 dongle.
/// Ported from F:\Projects\Ioniq6\b10u\tree\mod\src\ioniq6\cpclimate\ovl\ObdLamps.java
/// and extended strictly with read-only E-GMP BMS (7E4/7EC) Service 0x22 DIDs.
public enum UDSGuard {
    public enum RefusedError: Error, Equatable, LocalizedError, Sendable {
        case emptyCommand
        case disallowedAT(String)
        case forbiddenService(String)
        case notReadService(String)
        case disallowedRequest(cmd: String, header: String?)

        public var errorDescription: String? {
            switch self {
            case .emptyCommand:
                return "Refused empty command (ELM327 would repeat last command)"
            case .disallowedAT(let cmd):
                return "Refused AT command not in allow-list: \(cmd)"
            case .forbiddenService(let cmd):
                return "Refused forbidden UDS/OBD service in: \(cmd)"
            case .notReadService(let cmd):
                return "Refused non-0x22 request: \(cmd)"
            case .disallowedRequest(let cmd, let header):
                return "Refused request \(cmd) for active header \(header ?? "none")"
            }
        }
    }

    /// Standard read-only ELM327 setup and flow-control commands.
    public static let allowedAT: Set<String> = [
        // Adapter init / info
        "ATZ", "ATE0", "ATL0", "ATS0", "ATH1", "ATSP6", "ATST19", "ATST0C", "ATI", "ATRV",
        // Flow control defaults
        "ATFCSD300000", "ATFCSM1",
        // BMS (7E4 -> 7EC)
        "ATSH7E4", "ATCRA7EC", "ATFCSH7E4",
        // BCM exterior lamps (770 -> 778)
        "ATSH770", "ATCRA778", "ATFCSH770",
        // Brake pedal switch / cluster gateway (7A0 -> 7A8)
        "ATSH7A0", "ATCRA7A8", "ATFCSH7A0"
    ]

    /// Explicitly forbidden UDS / OBD services (documented defense-in-depth; allow-list blocks them too).
    public static let forbiddenSIDs: Set<String> = [
        "10", "11", "14", "04", "27", "28", "2E", "2F", "31",
        "34", "35", "36", "37", "85", "3E"
    ]

    /// Allow-listed read-only Service 0x22 DIDs per ECU TX header.
    public static let allowedReadsByHeader: [String: Set<String>] = [
        "7E4": [
            "220101", // Core BMS telemetry (fast tier)
            "220105", // Display SOC, SOH, deterioration, available power, heater/conditioning (fast tier)
            "220102", // Cell voltage block 1 (slow tier)
            "220103", // Cell voltage block 2 (slow tier)
            "220104", // Cell voltage block 3 (slow tier)
            "22010A"  // Extended cell voltage / module block (slow tier)
        ],
        "770": [
            "22BC06", // Brake lamp (verified on car)
            "22BC07", // Turn L/R + hazards (verified on car)
            "22BC09", // High beam / position / low raw (verified high & position)
            "22BC10"  // Headlamps on (verified on car)
        ],
        "7A0": [
            "22B008"  // Brake pedal switch (verified on car, optional)
        ]
    ]

    public static func normalize(_ raw: String) -> String {
        raw.filter { !$0.isWhitespace }.uppercased()
    }

    /// Validates a command before transmission and returns the normalized string or throws `RefusedError`.
    public static func validate(_ raw: String, activeHeader: String?) throws -> String {
        let cmd = normalize(raw)
        guard !cmd.isEmpty else {
            throw RefusedError.emptyCommand
        }
        if cmd.hasPrefix("AT") {
            guard allowedAT.contains(cmd) else {
                throw RefusedError.disallowedAT(cmd)
            }
            return cmd
        }
        // Check explicit forbidden SIDs first for clearest diagnostics.
        for sid in forbiddenSIDs where cmd.hasPrefix(sid) {
            throw RefusedError.forbiddenService(cmd)
        }
        guard cmd.hasPrefix("22") else {
            throw RefusedError.notReadService(cmd)
        }
        guard let header = activeHeader.map(normalize),
              let allowed = allowedReadsByHeader[header],
              allowed.contains(cmd) else {
            throw RefusedError.disallowedRequest(cmd: cmd, header: activeHeader)
        }
        return cmd
    }
}
