# Fit3HealthSync

Native **iOS 17+** Swift & SwiftUI app that connects to a **Samsung Galaxy Fit3** over Bluetooth Low Energy (`CoreBluetooth`), displays a Samsung Health-style fitness dashboard, and syncs health metrics to **Apple Health** (`HealthKit`) with two-layer deduplication.

## Features

1. **BLE Scanner, Connection State Machine & Raw GATT Inspector**
   - Clean lifecycle states: `scanning`, `connecting`, `discoveringServices`, `pairing`, `connected`, `reconnecting` (exponential backoff), and error/permission states.
   - Heuristic Galaxy Fit3 detection (`Galaxy Fit3`, `Samsung`, wearable service UUIDs `FD69`/`FDAA`, Samsung BLE Company ID `0x0075`).
   - **Raw GATT Inspector** (`GATTInspectorView`): browse services & characteristics, read values, subscribe/unsubscribe to notifications, write hex payloads, pin custom vendor characteristic UUIDs directly into the packet router, view live hex/ASCII packet logs, and test-decode hex captures.
   - **Demo Fit3 Mode** for testing the full pipeline, charts, GATT inspector, and HealthKit sync in the iOS Simulator without physical BLE hardware.

2. **Modular Telemetry Packet Parser & Local Persistence**
   - `TelemetryPacketRouter` routes incoming BLE payloads to modular `TelemetryPacketDecoder` implementations:
     - **Bluetooth SIG Standard Profiles**: Heart Rate (`0x2A37`), Pulse Oximeter SpO2 (`0x2A5E` / `0x2A5F` IEEE-11073 SFLOAT-16), Battery (`0x2A19`), Running Speed & Cadence (`0x2A53`).
     - **Galaxy Fit3 Vendor Frame Decoder**: `0xAA 0x55` framed packets with XOR checksum and opcodes for steps & calories (`0x01`), heart rate (`0x02`), sleep stages (`0x03`), workouts (`0x04`), blood oxygen (`0x05`), calories (`0x06`), and battery (`0x07`).
   - **SwiftData Local Store** (`HealthDataStore` & `SyncWatermarkStore`): stores steps, heart rate, sleep sessions/stages, workouts, calories, blood oxygen, and sync watermarks with cumulative vs. windowed step deduplication.

3. **Samsung Health-Inspired SwiftUI Dashboard**
   - Concentric daily activity rings (Steps, Active Time, Active Energy).
   - Summary tiles for Steps, Heart Rate (latest, range, resting), Sleep (duration, score, stages), Active Calories, Blood Oxygen, and Workouts.
   - Interactive 7-day & daily **Swift Charts** trends + manual and configurable automatic HealthKit sync controls.

4. **HealthKit Sync with Two-Layer Deduplication**
   - Requests read & write authorization for Steps, Heart Rate, Sleep Analysis (Core/Deep/REM/Awake), Active Energy Burned, Blood Oxygen, Distance, and Workouts (`HKWorkoutBuilder`).
   - Deduplicates using both a local SwiftData `StoredSyncRecord` ledger and `HKMetadataKeySyncIdentifier` queries against Apple Health.

## Running in Xcode

1. Open `Fit3HealthSync.xcodeproj` in Xcode 15+ (targeting iOS 17.0+).
2. Select your Apple Developer signing team under **Signing & Capabilities** (HealthKit & Background Modes `bluetooth-central` are preconfigured in `Fit3HealthSync/Resources/Fit3HealthSync.entitlements` and `Fit3HealthSync/App/Info.plist`).
3. Build and run on a physical iPhone (for live Galaxy Fit3 BLE + Apple Health) or iOS Simulator (use **Demo Fit3** in the Today or Fit3 & GATT tab).

## Running Unit Tests

```bash
swift test
```
