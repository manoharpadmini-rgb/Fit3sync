import Foundation
import Testing
@testable import Fit3HealthSyncKit

@Suite("BLE State & Discovery Tests")
@MainActor
struct BLEStateTests {
    @Test("Galaxy Fit3 heuristic detection")
    func fit3HeuristicDetection() {
        #expect(DiscoveredPeripheral.detectLikelyFit3(
            name: "Galaxy Fit3 (A1B2)",
            advertisedUUIDs: [],
            manufacturerData: nil
        ))
        #expect(DiscoveredPeripheral.detectLikelyFit3(
            name: "Unknown",
            advertisedUUIDs: [Fit3UUIDs.samsungWearableServicePrimary],
            manufacturerData: nil
        ))
        #expect(DiscoveredPeripheral.detectLikelyFit3(
            name: "Wearable",
            advertisedUUIDs: [],
            manufacturerData: Data([0x75, 0x00, 0x01, 0x02])
        ))
        #expect(!DiscoveredPeripheral.detectLikelyFit3(
            name: "Generic Sensor",
            advertisedUUIDs: ["180D"],
            manufacturerData: Data([0x4C, 0x00])
        ))
    }

    @Test("Vendor characteristic pinning and test hex decoding")
    func vendorPinningAndTestDecode() {
        let ble = BLEManager(initializeCentral: false)
        let customUUID = "1234ABCD-0000-1000-8000-00805F9B34FB"
        ble.pinCharacteristicAsVendorTelemetry(customUUID)
        #expect(ble.vendorConfig.isVendorTelemetryCharacteristic(customUUID))

        let packet = Fit3PacketBuilder.heartRatePayload(timestamp: Date(), bpm: 67, restingBPM: 55)
        let outcome = ble.testDecodePayload(packet, serviceUUID: "FFFF", characteristicUUID: customUUID)
        guard case .decoded(_, .heartRate(let sample)) = outcome else {
            Issue.record("Expected decoded HR sample, got \(outcome)")
            return
        }
        #expect(sample.bpm == 67)
        #expect(sample.restingBPM == 55)

        ble.unpinCharacteristicAsVendorTelemetry(customUUID)
        #expect(!ble.vendorConfig.isVendorTelemetryCharacteristic(customUUID))
    }
}
