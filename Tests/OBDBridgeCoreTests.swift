import XCTest
@testable import Ioniq6OBDBridge

final class OBDBridgeCoreTests: XCTestCase {
    func testUDSGuardAllowsVerifiedReadsAndBlocksWrites() throws {
        XCTAssertEqual(try UDSGuard.validate("atz", activeHeader: nil), "ATZ")
        XCTAssertEqual(try UDSGuard.validate("22 bc 07", activeHeader: "770"), "22BC07")
        XCTAssertEqual(try UDSGuard.validate("220101", activeHeader: "7E4"), "220101")
        XCTAssertEqual(try UDSGuard.validate("22010A", activeHeader: "7E4"), "22010A")
        XCTAssertEqual(try UDSGuard.validate("22B008", activeHeader: "7A0"), "22B008")

        // Wrong header blocked
        XCTAssertThrowsError(try UDSGuard.validate("22BC07", activeHeader: "7E4"))
        // Forbidden services blocked
        for sid in ["1003", "1101", "14FFFFFF", "04", "2701", "2803", "2EF190", "2FBC06", "3101", "34", "35", "36", "37", "8502", "3E00"] {
            XCTAssertThrowsError(try UDSGuard.validate(sid, activeHeader: "7E4"), "Expected block for \(sid)")
        }
        // Empty command blocked (ELM repeats last)
        XCTAssertThrowsError(try UDSGuard.validate("   ", activeHeader: "770"))
        // Arbitrary AT command blocked
        XCTAssertThrowsError(try UDSGuard.validate("ATD", activeHeader: nil))
    }

    func testISOTPMultiFrameReassemblyAndSequenceMismatch() {
        let good = """
        7EC101462010101020304
        7EC2105060708090A0B
        7EC220C0D0E0F101112
        >
        """
        let r = ISOTPReassembler.parse(rawText: good, rxID: "7EC", did: 0x0101)
        XCTAssertEqual(r.status, .ok)
        XCTAssertEqual(r.data.count, 17)
        XCTAssertEqual(r.data.first, 0x01)
        XCTAssertEqual(r.data.last, 0x11)

        // Sequence jump (collision) detected
        let collided = """
        7EC101462010101020304
        7EC2205060708090A0B
        >
        """
        let rc = ISOTPReassembler.parse(rawText: collided, rxID: "7EC", did: 0x0101)
        XCTAssertEqual(rc.status, .collision)
    }

    func testVerifiedBCMLampBitmasks() {
        var dec = BCMLampDecoder(lowFromHead: true)
        XCTAssertTrue(dec.apply(did: 0xBC06, payload: [0, 0, 0, 0, 0x2D]))
        XCTAssertEqual(dec.state.brake, true)

        XCTAssertTrue(dec.apply(did: 0xBC07, payload: [0, 0, 0, 0, 0, 0, 0, 0x04]))
        XCTAssertEqual(dec.state.turnL, true)
        XCTAssertEqual(dec.state.turnR, false)
        XCTAssertEqual(dec.state.hazards, false)

        XCTAssertTrue(dec.apply(did: 0xBC07, payload: [0, 0, 0, 0, 0, 0, 0, 0x0C]))
        XCTAssertEqual(dec.state.hazards, true)

        XCTAssertTrue(dec.apply(did: 0xBC09, payload: [0, 0, 0, 0, 0, 0, 0, 0x33]))
        XCTAssertEqual(dec.state.highBeam, true)
        XCTAssertEqual(dec.state.position, true)

        XCTAssertTrue(dec.apply(did: 0xBC10, payload: [0, 0, 0, 0, 0xF0]))
        XCTAssertEqual(dec.state.headlampsOn, true)
        XCTAssertEqual(dec.state.lowBeam, true)
    }

    func testJSONEncodingMatchesContract() throws {
        var bms = BMSTelemetry()
        bms.socDisplayPct = 74.5
        bms.packVoltageV = 698.4
        let payload = TelemetryPayload(seq: 1, mode: .full, bms: bms, aux12v: Aux12VTelemetry(voltageV: 14.3))
        let data = try JSONEncoder().encode(payload)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(obj?["schema_version"] as? Int, 1)
        XCTAssertEqual(obj?["vehicle"] as? String, "ioniq6_egmp")
        XCTAssertEqual((obj?["bms"] as? [String: Any])?["soc_display_pct"] as? Double, 74.5)
    }
}
