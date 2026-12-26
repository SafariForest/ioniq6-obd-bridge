import Foundation

/// ISO 15765-2 (ISO-TP) single-frame and multi-frame reassembler for ATH1 ATS0 ELM327 responses.
/// Handles sequence-number validation, collision/truncation detection, NRC 0x78 (responsePending),
/// NRC 0x21 (busyRepeatRequest), clone responses without PCI bytes, and ELM bus errors.
public enum ISOTPReassembler {
    public enum Status: String, Equatable, Sendable {
        case ok
        case nrc
        case noData
        case elmError
        case timeout
        case collision
        case bad
    }

    public struct Reply: Equatable, Sendable {
        public let status: Status
        /// Payload bytes AFTER `62 <DID_HI> <DID_LO>` (so `d[0]` matches `ObdLamps.java`).
        public let data: [UInt8]
        public let nrc: UInt8?
        public let note: String

        public var isBusyNRC: Bool {
            status == .nrc && (nrc == 0x21 || nrc == 0x78)
        }

        public var isCanError: Bool {
            status == .elmError && note.contains("CAN ERROR")
        }
    }

    private static let elmErrors: [String] = [
        "NO DATA", "CAN ERROR", "BUS ERROR", "BUS INIT", "BUFFER FULL", "DATA ERROR",
        "RX ERROR", "STOPPED", "UNABLE TO CONNECT", "FB ERROR", "LV RESET", "ACT ALERT", "ERR"
    ]

    public static func cleanLines(from rawText: String) -> [String] {
        rawText
            .components(separatedBy: CharacterSet.newlines)
            .map { line -> String in
                var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
                while s.hasPrefix(">") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
                while s.hasSuffix(">") { s = String(s.dropLast()).trimmingCharacters(in: .whitespaces) }
                return s
            }
            .filter { !$0.isEmpty }
    }

    public static func parse(rawText: String, rxID: String, did: UInt16) -> Reply {
        let lines = cleanLines(from: rawText)
        guard !lines.isEmpty else {
            return Reply(status: .timeout, data: [], nrc: nil, note: "empty reply")
        }
        if lines.contains("?") {
            return Reply(status: .elmError, data: [], nrc: nil, note: "? (ELM rejected command)")
        }

        let targetRx = rxID.uppercased()
        let (messages, sawSequenceMismatch) = reassembleMessages(lines: lines, rxID: targetRx)
        var lastNRC: UInt8?

        for msg in messages {
            if msg.count >= 3 && msg[0] == 0x7F && msg[1] == 0x22 {
                if msg[2] != 0x78 { // Ignore responsePending if positive reply follows
                    lastNRC = msg[2]
                }
                continue
            }
            if msg.count >= 3 && msg[0] == 0x62 {
                let gotDid = (UInt16(msg[1]) << 8) | UInt16(msg[2])
                if gotDid == did {
                    return Reply(status: .ok, data: Array(msg.dropFirst(3)), nrc: nil, note: "")
                }
            }
        }

        if let nrc = lastNRC {
            return Reply(status: .nrc, data: [], nrc: nrc, note: String(format: "NRC 0x%02X", nrc))
        }
        if sawSequenceMismatch {
            return Reply(status: .collision, data: [], nrc: nil, note: "ISO-TP consecutive frame sequence mismatch")
        }
        for line in lines {
            let u = line.uppercased()
            if u.contains("NO DATA") {
                return Reply(status: .noData, data: [], nrc: nil, note: "NO DATA")
            }
            for err in elmErrors where u.contains(err) {
                return Reply(status: .elmError, data: [], nrc: nil, note: err)
            }
        }
        return Reply(status: .bad, data: [], nrc: nil, note: "unparsed response")
    }

    public static func reassembleMessages(lines: [String], rxID: String) -> (messages: [[UInt8]], sawSequenceMismatch: Bool) {
        var out: [[UInt8]] = []
        var current: [UInt8]?
        var needed = 0
        var expectedSeq: UInt8 = 1
        var sawMismatch = false

        for line in lines {
            let compact = line.filter { !$0.isWhitespace }.uppercased()
            // Expect 3-hex CAN ID + even-length hex bytes -> odd total length >= 5
            guard compact.count >= 5, compact.count % 2 == 1, isHex(compact) else { continue }
            let id = String(compact.prefix(3))
            guard id == rxID else { continue }
            let frame = hexToBytes(String(compact.dropFirst(3)))
            guard let b0 = frame.first else { continue }

            let pci = b0 >> 4
            // Some ELM clones strip PCI bytes on single-line replies
            if b0 == 0x62 || b0 == 0x7F {
                out.append(frame)
                current = nil
                continue
            }

            if pci == 0 {
                // Single Frame (SF): low nibble = length
                let n = min(Int(b0 & 0x0F), frame.count - 1)
                if n > 0 {
                    out.append(Array(frame[1..<(1 + n)]))
                }
                current = nil
            } else if pci == 1 && frame.count >= 2 {
                // First Frame (FF): 12-bit payload length
                needed = (Int(b0 & 0x0F) << 8) | Int(frame[1])
                var buf: [UInt8] = []
                buf.reserveCapacity(needed)
                buf.append(contentsOf: frame.dropFirst(2))
                expectedSeq = 1
                if buf.count >= needed {
                    out.append(Array(buf.prefix(needed)))
                    current = nil
                } else {
                    current = buf
                }
            } else if pci == 2, var buf = current {
                // Consecutive Frame (CF): SN cycles 0x1..0xF, 0x0, 0x1...
                let gotSeq = b0 & 0x0F
                if gotSeq != (expectedSeq & 0x0F) {
                    sawMismatch = true
                    current = nil
                    continue
                }
                expectedSeq = (expectedSeq &+ 1) & 0x0F
                let remaining = needed - buf.count
                let slice = frame.dropFirst(1).prefix(max(0, remaining))
                buf.append(contentsOf: slice)
                if buf.count >= needed {
                    out.append(Array(buf.prefix(needed)))
                    current = nil
                } else {
                    current = buf
                }
            }
        }
        return (out, sawMismatch)
    }

    public static func isHex(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy {
            (0x30...0x39).contains($0.value) || (0x41...0x46).contains($0.value) || (0x61...0x66).contains($0.value)
        }
    }

    public static func hexToBytes(_ hex: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard hex.distance(from: idx, to: next) == 2 else { break }
            if let byte = UInt8(hex[idx..<next], radix: 16) {
                bytes.append(byte)
            }
            idx = next
        }
        return bytes
    }

    public static func bytesToHex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }
}
