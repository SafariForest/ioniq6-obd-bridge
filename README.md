# IONIQ 6 OBD Bridge (iOS SwiftUI App)

Personal Xcode-sideloaded iOS companion app that reads **strictly read-only UDS Service `0x22`** telemetry from a BLE ELM327 dongle (e.g., Veepeak OBDCheck BLE / BLE+) and streams it over Wireless CarPlay's local Wi-Fi AP (`192.168.0.1:8765`) to the **NEMESIS Car Hub receiver (`ioniq6.obd-bridge`)** without switching Wi-Fi or disturbing Wireless CarPlay.

## Open & Sideload on Mac

```bash
cd ios-obd-bridge
brew install xcodegen   # one-time
xcodegen generate
open Ioniq6OBDBridge.xcodeproj
```

1. Select the `Ioniq6OBDBridge` target -> **Signing & Capabilities** -> pick your Personal Team (free Apple ID works; no CarPlay or Multicast entitlement is required).
2. Connect your iPhone and hit **Run** (`Cmd+R`).
3. On first launch in the car (while Wireless CarPlay is active), grant **Bluetooth** and **Local Network** permissions.

### Manual Xcode Setup (Without XcodeGen)
Create an iOS App project (`SwiftUI`, `iOS 16.0+`, bundle ID `dev.ioniq6.obdbridge`), drag in `Ioniq6OBDBridge/`, replace `Info.plist` with `Ioniq6OBDBridge/Info.plist`, and add `Tests/` as an iOS Unit Testing Bundle target.

## Key Safety & Coexistence Features
- **Hard read-only allow-list (`UDSGuard.swift`):** Every single command written over BLE passes through `UDSGuard.validate(_:activeHeader:)`. Service `0x22` only; SIDs `10, 11, 14, 04, 27, 28, 2E, 2F, 31, 34, 35, 36, 37, 85, 3E` are explicitly blocked.
- **Numen coexistence:**
  - **Mode picker:** `Full (BMS + Lamps)`, `Lamps Only (770)` (safe Y-splitter companion when Numen owns `7E4`), `BMS Only (7E4)`, or `Passive / Yield`.
  - **1-Tap Yield / Reclaim Dongle:** Disconnects BLE immediately so Numen can connect to the Veepeak dongle with zero contention.
- **No multicast entitlement required:** Discovery uses unicast probes (`lastKnownIP` -> `en0` `/24` `.1` -> `192.168.0.1` -> unicast UDP `8766`).
- **12V battery protection:** Auto-stops polling and disconnects BLE after repeated `NO DATA`/timeout failures (car off/asleep).
- **Raw Hex Logger:** Built-in toggle + export (`ShareLink`) to verify every BMS `220101` / `220105` / `220102-0104` / `22010A` byte offset on your exact 2023 US IONIQ 6 SEL firmware.

## Background Execution Note
`Info.plist` enables `UIBackgroundModes: bluetooth-central` with `CBCentralManager` state preservation/restoration (`dev.ioniq6.obdbridge.central`). However, iOS throttles periodic foreground timers ~10–30 s after screen lock without an active wake source. For continuous 5–10 Hz lamp + 1 Hz BMS updates while driving, enable **Keep Screen Awake (OLED Dash Mode)** in the app on a charger mount. *(If you later want locked-pocket backgrounding for personal use, you can optionally add the `location` background mode in Xcode; no location tracking is enabled in this default scaffold.)*
