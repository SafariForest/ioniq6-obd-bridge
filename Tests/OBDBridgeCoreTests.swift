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

    // MARK: - VehicleSnapshot & SharedVehicleStore

    func testVehicleSnapshotRoundTripCodableAndHelpers() throws {
        var snap = VehicleSnapshot.placeholder
        snap.doorFL = true
        snap.driverSeatHeat = 3
        snap.theme = HeadUnitThemeInfo(
            themeId: "ccnc_crimson",
            name: "Crimson Horizon",
            accentHex: "#FF3B5C",
            bgHexes: ["#14060A", "#2A0B14"],
            hasWallpaper: true,
            wallpaperHash: "sha256:abc123",
            cachedWallpaperFilename: "ccnc_wallpaper.jpg"
        )

        let data = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(VehicleSnapshot.self, from: data)
        XCTAssertEqual(decoded, snap)
        XCTAssertTrue(decoded.anyDoorOpen)
        XCTAssertTrue(decoded.anyOpeningAjar)

        // Seat heater button cycle: Off(0) -> High(3) -> Med(2) -> Low(1) -> Off(0)
        XCTAssertEqual(VehicleSnapshot.nextSeatHeatLevel(from: 0), 3)
        XCTAssertEqual(VehicleSnapshot.nextSeatHeatLevel(from: 3), 2)
        XCTAssertEqual(VehicleSnapshot.nextSeatHeatLevel(from: 2), 1)
        XCTAssertEqual(VehicleSnapshot.nextSeatHeatLevel(from: 1), 0)

        // Preconditioning cycle
        XCTAssertEqual(PreconditioningMode.smart.next, .always)
        XCTAssertEqual(PreconditioningMode.always.next, .off)
        XCTAssertEqual(PreconditioningMode.off.next, .smart)
    }

    func testSharedVehicleStoreSnapshotAndWallpaperPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedVehicleStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let suiteName = "dev.ioniq6.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SharedVehicleStore(customBaseDirectory: tmpDir, customUserDefaults: defaults)
        var snap = VehicleSnapshot.placeholder
        snap.socDisplayPct = 82.5
        snap.locked = false
        store.saveSnapshot(snap, reloadWidgets: false)

        let loaded = store.loadSnapshot()
        XCTAssertEqual(loaded?.socDisplayPct, 82.5)
        XCTAssertEqual(loaded?.locked, false)

        let fakeJpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        store.saveWallpaperData(fakeJpeg, etag: "\"v42\"", reloadWidgets: false)
        XCTAssertEqual(store.loadWallpaperData(), fakeJpeg)
        XCTAssertEqual(store.cachedWallpaperETag, "\"v42\"")

        store.savePreconditioningMode(.always)
        XCTAssertEqual(store.loadPreconditioningMode(), .always)
    }

    // MARK: - ChargingCurveRecorder

    @MainActor
    func testChargingCurveRecorderTrapezoidalIntegrationAndPersistence() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChargingCurveTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let suiteName = "dev.ioniq6.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SharedVehicleStore(customBaseDirectory: tmpDir, customUserDefaults: defaults)
        let recorder = ChargingCurveRecorder(
            store: store,
            sampleIntervalSeconds: 60.0,
            nonChargingEndThreshold: 1
        )

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // Simulate 3 minutes of 800V DC fast charging:
        // t=0m: 20% @ 120 kW
        // t=1m: 25% @ 240 kW -> avg 180 kW for 1/60 h = 3.0 kWh
        // t=2m: 31% @ 240 kW -> avg 240 kW for 1/60 h = 4.0 kWh
        // t=3m: 36% @ 180 kW -> avg 210 kW for 1/60 h = 3.5 kWh
        // Total = 10.5 kWh, Peak = 240.0 kW
        var bms0 = BMSTelemetry()
        bms0.socDisplayPct = 20.0
        bms0.powerKw = -120.0 // negative charge current sign convention
        bms0.packVoltageV = 685.0
        bms0.tempMaxC = 28.0
        bms0.charging = true
        bms0.dcCharging = true
        recorder.ingest(bms: bms0, at: t0)

        recorder.ingestSample(socPct: 25.0, powerKw: 240.0, tempMaxC: 31.0, packVoltageV: 705.0, isCharging: true, isDC: true, at: t0.addingTimeInterval(60))
        recorder.ingestSample(socPct: 31.0, powerKw: 240.0, tempMaxC: 34.0, packVoltageV: 720.0, isCharging: true, isDC: true, at: t0.addingTimeInterval(120))
        recorder.ingestSample(socPct: 36.0, powerKw: 180.0, tempMaxC: 36.0, packVoltageV: 735.0, isCharging: true, isDC: true, at: t0.addingTimeInterval(180))

        XCTAssertNotNil(recorder.activeSession)
        XCTAssertEqual(recorder.activeSession?.isDC, true)
        XCTAssertEqual(recorder.activeSession?.samples.count, 4)
        XCTAssertEqual(recorder.activeSession?.peakKw ?? 0, 240.0, accuracy: 0.01)
        XCTAssertEqual(recorder.activeSession?.energyAddedKwh ?? 0, 10.5, accuracy: 0.01)

        // End session and verify archival & reload
        recorder.ingestSample(socPct: 36.0, powerKw: 0.0, isCharging: false, isDC: false, at: t0.addingTimeInterval(190))
        XCTAssertNil(recorder.activeSession)
        XCTAssertEqual(recorder.recentSessions.count, 1)
        XCTAssertEqual(recorder.recentSessions.first?.energyAddedKwh ?? 0, 10.5, accuracy: 0.01)

        let reloaded = ChargingCurveRecorder(store: store)
        XCTAssertEqual(reloaded.recentSessions.count, 1)
        XCTAssertEqual(reloaded.displayCurveSamples.count, 4)
        XCTAssertEqual(ChargingCurveRecorder.integrateEnergyKwh(samples: reloaded.displayCurveSamples), 10.5, accuracy: 0.01)
    }

    // MARK: - HeadUnitThemeSync JSON Decoding

    func testHeadUnitThemeAndBodyJSONDecoding() throws {
        let themeJSON = """
        {
          "theme_id": "ccnc_aurora_teal",
          "name": "Aurora Teal",
          "accent_hex": "#1EE6D6",
          "bg_hexes": ["#06131C", "#0B2433", "#10374A"],
          "has_wallpaper": true,
          "wallpaper_hash": "etag-998877"
        }
        """
        let theme = try HeadUnitThemeSync.decodeTheme(from: Data(themeJSON.utf8))
        XCTAssertEqual(theme.themeId, "ccnc_aurora_teal")
        XCTAssertEqual(theme.name, "Aurora Teal")
        XCTAssertEqual(theme.accentHex, "#1EE6D6")
        XCTAssertEqual(theme.bgHexes, ["#06131C", "#0B2433", "#10374A"])
        XCTAssertTrue(theme.hasWallpaper)
        XCTAssertEqual(theme.wallpaperHash, "etag-998877")

        let bodyJSON = """
        {
          "locked": false,
          "doors": {
            "fl": true,
            "fr": false,
            "rl": false,
            "rr": true,
            "trunk": true,
            "hood": false
          },
          "charge_port_open": true,
          "climate": {
            "on": true,
            "cabin_temp_c": 20.0,
            "target_temp_f": 71.0,
            "defrost_front": true,
            "steering_wheel_heat": true,
            "driver_seat_heat": 3
          },
          "tpms": { "fl": 36.5, "fr": 36.0, "rl": 35.5, "rr": 36.0 },
          "timestamp_ms": 1700000123000
        }
        """
        let body = try HeadUnitThemeSync.decodeBody(from: Data(bodyJSON.utf8))
        XCTAssertEqual(body.locked, false)
        XCTAssertEqual(body.doorFL, true)
        XCTAssertEqual(body.doorRR, true)
        XCTAssertEqual(body.trunkOpen, true)
        XCTAssertEqual(body.hoodOpen, false)
        XCTAssertEqual(body.chargePortOpen, true)
        XCTAssertEqual(body.climateOn, true)
        XCTAssertEqual(body.cabinTempF ?? 0, 68.0, accuracy: 0.1) // 20 C -> 68 F
        XCTAssertEqual(body.targetTempF, 71.0)
        XCTAssertEqual(body.defrostFront, true)
        XCTAssertEqual(body.steeringWheelHeat, true)
        XCTAssertEqual(body.driverSeatHeat, 3)
        XCTAssertEqual(body.tpmsPsi?.fl, 36.5)
        XCTAssertEqual(body.tpmsPsi?.rl, 35.5)
    }

    // MARK: - Hyundai BlueLink US Parsing

    func testBlueLinkEnrolledVehiclesAndStatusParsing() throws {
        let vehiclesJSON = """
        {
          "enrolledVehicleDetails": [
            {
              "vehicleDetails": {
                "regid": "REG-12345",
                "vin": "KMHM34AA5PA000001",
                "nickName": "IONIQ 6 SEL",
                "modelCode": "CE",
                "vehicleGeneration": "3",
                "evStatus": "E"
              }
            }
          ]
        }
        """
        let vehicles = try BlueLinkClient.parseEnrolledVehicles(from: Data(vehiclesJSON.utf8))
        XCTAssertEqual(vehicles.count, 1)
        XCTAssertEqual(vehicles.first?.regId, "REG-12345")
        XCTAssertEqual(vehicles.first?.vin, "KMHM34AA5PA000001")
        XCTAssertEqual(vehicles.first?.isEV, true)

        let statusJSON = """
        {
          "vehicleStatus": {
            "dateTime": "20260415183000",
            "airCtrlOn": true,
            "airTemp": { "value": "72", "unit": 1 },
            "defrost": true,
            "sideBackWindowHeat": 1,
            "steerWheelHeat": 1,
            "doorLock": true,
            "doorOpen": {
              "frontLeft": 0,
              "frontRight": 1,
              "backLeft": 0,
              "backRight": 0
            },
            "trunkOpen": false,
            "hoodOpen": false,
            "seatHeaterVentState": {
              "drvSeatHeatState": 8,
              "astSeatHeatState": 6
            },
            "battery": { "batSoc": 87, "batVolt": 13.4 },
            "evStatus": {
              "batteryStatus": 79,
              "batteryCharge": true,
              "batteryPlugin": 1,
              "remainTime2": { "atc": { "value": 18, "unit": 4 } },
              "drvDistance": [
                {
                  "rangeByFuel": {
                    "evModeRange": { "value": 252, "unit": 3 }
                  }
                }
              ],
              "reserveChargeInfos": {
                "targetSOClist": [
                  { "plugType": 0, "targetSOClevel": 80 },
                  { "plugType": 1, "targetSOClevel": 90 }
                ]
              }
            }
          },
          "vehicleLocation": {
            "coord": { "lat": 37.7749, "lon": -122.4194 }
          }
        }
        """
        let status = try BlueLinkClient.parseVehicleStatus(from: Data(statusJSON.utf8))
        XCTAssertEqual(status.socDisplayPct, 79.0)
        XCTAssertEqual(status.rangeMiles, 252.0)
        XCTAssertEqual(status.charging, true)
        XCTAssertEqual(status.dcCharging, true)
        XCTAssertEqual(status.acCharging, false)
        XCTAssertEqual(status.timeToTargetMin, 18)
        XCTAssertEqual(status.chargeLimitDC, 80)
        XCTAssertEqual(status.chargeLimitAC, 90)
        XCTAssertEqual(status.climateOn, true)
        XCTAssertEqual(status.targetTempF, 72.0)
        XCTAssertEqual(status.defrostFront, true)
        XCTAssertEqual(status.defrostRear, true)
        XCTAssertEqual(status.steeringWheelHeat, true)
        XCTAssertEqual(status.driverSeatHeat, 3)   // code 8 -> High(3)
        XCTAssertEqual(status.passengerSeatHeat, 1) // code 6 -> Low(1)
        XCTAssertEqual(status.locked, true)
        XCTAssertEqual(status.doorFL, false)
        XCTAssertEqual(status.doorFR, true)
        XCTAssertEqual(status.aux12vV, 13.4)
        XCTAssertEqual(status.latitude ?? 0, 37.7749, accuracy: 0.0001)
        XCTAssertEqual(status.longitude ?? 0, -122.4194, accuracy: 0.0001)
    }

    // MARK: - VehicleStateFusion Priority Rules

    func testVehicleStateFusionPriorityRules() {
        let base = VehicleSnapshot.placeholder

        var bms = BMSTelemetry()
        bms.socDisplayPct = 64.5
        bms.socBmsPct = 63.0
        bms.packVoltageV = 708.2
        bms.powerKw = -185.0
        bms.sohPct = 99.1
        bms.charging = true
        bms.dcCharging = true
        bms.preconditioningActive = true

        var lamps = LampsTelemetry()
        lamps.brake = true
        lamps.lowBeam = true

        let body = HeadUnitBodyState(
            locked: false,
            doorFL: true,
            doorFR: false,
            trunkOpen: false,
            cabinTempF: 69.5,
            climateOn: true,
            driverSeatHeat: 2,
            tpmsPsi: TPMSReadings(fl: 36, fr: 36, rl: 35, rr: 36),
            timestampMs: 1_700_000_500_000
        )

        let bl = BlueLinkVehicleStatus(
            socDisplayPct: 60.0, // Stale cloud SOC — OBD 64.5% must win!
            rangeMiles: 215.0,   // Cloud enriches range
            charging: false,     // OBD charging=true must win!
            chargeLimitAC: 90,
            chargeLimitDC: 80,
            timeToTargetMin: 14,
            climateOn: false,    // Head-Unit body climateOn=true must win!
            locked: true,        // Head-Unit body locked=false must win!
            doorFL: false,       // Head-Unit body doorFL=true must win!
            latitude: 33.6846,
            longitude: -117.8265,
            timestampMs: 1_700_000_400_000
        )

        let session = ChargingSession(
            startedAtMs: 1_700_000_000_000,
            isDC: true,
            startSocPct: 20.0,
            endSocPct: 64.5,
            peakKw: 233.4,
            energyAddedKwh: 32.8
        )

        let theme = HeadUnitThemeInfo(
            themeId: "ccnc_cyber",
            name: "Cyber Blue",
            accentHex: "#38BDF8",
            bgHexes: ["#020617", "#0F172A"],
            hasWallpaper: true,
            wallpaperHash: "h1",
            cachedWallpaperFilename: "ccnc_wallpaper.jpg"
        )

        // Case 1: In-car with OBD Live + Head-Unit Body + BlueLink Cloud
        let fusedInCar = VehicleStateFusion.fuse(
            previous: base,
            obdBMS: bms,
            obdAux12V: Aux12VTelemetry(voltageV: 14.2),
            obdLamps: lamps,
            obdCellsV: [3.95, 3.96],
            obdFresh: true,
            chargingSession: session,
            headUnitBody: body,
            headUnitFresh: true,
            headUnitTheme: theme,
            blueLinkStatus: bl,
            blueLinkFresh: true,
            bridgeConnected: true,
            dongleConnected: true,
            pollingHz: 18.4,
            operatingMode: .full,
            preconditioningMode: .always,
            nowMs: 1_700_000_600_000
        )

        XCTAssertEqual(fusedInCar.dataSource, .obdLive)
        XCTAssertEqual(fusedInCar.socDisplayPct, 64.5)       // OBD wins over BlueLink 60%
        XCTAssertEqual(fusedInCar.charging, true)            // OBD wins over BlueLink false
        XCTAssertEqual(fusedInCar.aux12vV, 14.2)             // OBD 12V
        XCTAssertEqual(fusedInCar.peakChargeKw, 233.4)       // ChargingCurveRecorder
        XCTAssertEqual(fusedInCar.energyAddedKwh, 32.8)
        XCTAssertEqual(fusedInCar.locked, false)             // HU /api/body wins over BlueLink true
        XCTAssertEqual(fusedInCar.doorFL, true)              // HU /api/body wins over BlueLink false
        XCTAssertEqual(fusedInCar.climateOn, true)           // HU /api/body wins over BlueLink false
        XCTAssertEqual(fusedInCar.rangeMiles, 215.0)         // Enriched from BlueLink
        XCTAssertEqual(fusedInCar.chargeLimitAC, 90)
        XCTAssertEqual(fusedInCar.latitude, 33.6846)
        XCTAssertEqual(fusedInCar.lamps.brake, true)
        XCTAssertEqual(fusedInCar.pollingHz, 18.4)
        XCTAssertEqual(fusedInCar.preconditioningMode, .always)
        XCTAssertEqual(fusedInCar.theme.themeId, "ccnc_cyber")

        // Case 2: Away from car — OBD & Head-Unit disconnected, fresh BlueLink takes over
        let fusedRemote = VehicleStateFusion.fuse(
            previous: fusedInCar,
            obdBMS: nil,
            obdFresh: false,
            headUnitBody: nil,
            headUnitFresh: false,
            blueLinkStatus: bl,
            blueLinkFresh: true,
            bridgeConnected: false,
            dongleConnected: false,
            pollingHz: nil,
            operatingMode: .full,
            nowMs: 1_700_000_900_000
        )

        XCTAssertEqual(fusedRemote.dataSource, .blueLink)
        XCTAssertEqual(fusedRemote.socDisplayPct, 60.0)      // BlueLink takes over when OBD offline
        XCTAssertEqual(fusedRemote.locked, true)             // BlueLink takes over when HU offline
        XCTAssertEqual(fusedRemote.doorFL, false)
        XCTAssertEqual(fusedRemote.sohPct, 99.1)             // Cached OBD SOH preserved
        XCTAssertNil(fusedRemote.pollingHz)
        XCTAssertEqual(fusedRemote.theme.themeId, "ccnc_cyber") // Synced theme preserved
    }
}
