import Foundation
import Testing
@testable import Fit3HealthSyncKit

@Suite("Packet Parser Tests")
struct PacketParserTests {
    private let router = TelemetryPacketRouter()

    @Test("Standard 8-bit Heart Rate with RR interval")
    func standardHeartRate8BitWithRRInterval() throws {
        let packet = Fit3PacketBuilder.standardHeartRatePacket(bpm: 72, rrIntervalMS: 850)
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.heartRateService,
            characteristicUUID: Fit3UUIDs.heartRateMeasurement
        )

        let outcome = router.route(data: packet, context: context)
        guard case .decoded(_, .heartRate(let sample)) = outcome else {
            Issue.record("Expected decoded heartRate, got \(outcome)")
            return
        }
        #expect(sample.bpm == 72)
        #expect(sample.sensorContact == true)
        #expect(sample.rrIntervalsMS.count == 1)
        #expect(abs(sample.rrIntervalsMS[0] - 850) < 2.0)
    }

    @Test("Standard 16-bit Heart Rate with Energy Expended")
    func standardHeartRate16BitWithEnergyExpended() {
        let data = Data([0x09, 0x2C, 0x01, 0xFA, 0x00]) // BPM = 300, Energy = 250 kJ
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.heartRateService,
            characteristicUUID: Fit3UUIDs.heartRateMeasurement
        )

        let outcome = router.route(data: data, context: context)
        guard case .decoded(_, .heartRate(let sample)) = outcome else {
            Issue.record("Expected decoded heartRate, got \(outcome)")
            return
        }
        #expect(sample.bpm == 300)
        #expect(sample.energyExpendedKJ == 250)
    }

    @Test("Pulse Oximeter SFLOAT-16 SpO2 decoding")
    func pulseOximeterSFLOAT16Decoding() {
        let data = Data([0x00, 0xD9, 0xF3, 0x40, 0x00])
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.pulseOximeterService,
            characteristicUUID: Fit3UUIDs.plxSpotCheckMeasurement
        )

        let outcome = router.route(data: data, context: context)
        guard case .decoded(_, .bloodOxygen(let spo2)) = outcome else {
            Issue.record("Expected decoded bloodOxygen, got \(outcome)")
            return
        }
        #expect(abs(spo2.percentage - 98.5) < 0.01)
        #expect(spo2.pulseRateBPM == 64)
        #expect(spo2.isSpotCheck)
    }

    @Test("Battery level decoding")
    func batteryLevelDecoding() {
        let data = Data([87])
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.batteryService,
            characteristicUUID: Fit3UUIDs.batteryLevel
        )

        let outcome = router.route(data: data, context: context)
        guard case .decoded(_, .batteryLevel(let level, _)) = outcome else {
            Issue.record("Expected decoded batteryLevel, got \(outcome)")
            return
        }
        #expect(level == 87)
    }

    @Test("Fit3 vendor steps and calories frame")
    func fit3VendorStepsAndCaloriesFrame() {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let end = start.addingTimeInterval(3600)
        let frame = Fit3PacketBuilder.stepsAndCaloriesPayload(
            start: start,
            end: end,
            steps: 4_820,
            distanceMeters: 3_560,
            activeKcal: 215.5,
            basalKcal: 120.0
        )
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.fit3TelemetryServiceUUID,
            characteristicUUID: Fit3UUIDs.fit3TelemetryNotifyUUID
        )

        let outcome = router.route(data: frame, context: context)
        guard case .decoded(_, .batch(let events)) = outcome else {
            Issue.record("Expected decoded batch, got \(outcome)")
            return
        }
        #expect(events.count == 2)
        if case .steps(let steps) = events[0] {
            #expect(steps.stepCount == 4_820)
            #expect(steps.distanceMeters == 3_560)
        } else {
            Issue.record("Expected steps event")
        }
        if case .calories(let cal) = events[1] {
            #expect(abs(cal.activeKilocalories - 215.5) < 0.1)
            #expect(abs((cal.basalKilocalories ?? 0) - 120.0) < 0.1)
        } else {
            Issue.record("Expected calories event")
        }
    }

    @Test("Fit3 vendor sleep and workout frames")
    func fit3VendorSleepAndWorkoutFrames() {
        let sleepStart = Date(timeIntervalSince1970: 1_760_000_000)
        let sleepEnd = sleepStart.addingTimeInterval(7 * 3600)
        let sleepFrame = Fit3PacketBuilder.sleepPayload(
            start: sleepStart,
            end: sleepEnd,
            score: 88,
            stages: [
                (.light, 0, 60),
                (.deep, 60, 120),
                (.rem, 180, 90)
            ]
        )
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.fit3TelemetryServiceUUID,
            characteristicUUID: Fit3UUIDs.fit3TelemetryNotifyUUID
        )

        let sleepOutcome = router.route(data: sleepFrame, context: context)
        guard case .decoded(_, .sleepSession(let session)) = sleepOutcome else {
            Issue.record("Expected sleepSession, got \(sleepOutcome)")
            return
        }
        #expect(session.sleepScore == 88)
        #expect(session.segments.count == 3)
        #expect(abs(session.minutes(for: .deep) - 120) < 0.1)
        #expect(abs(session.minutes(for: .rem) - 90) < 0.1)

        let workoutFrame = Fit3PacketBuilder.workoutPayload(
            kind: .running,
            start: sleepEnd.addingTimeInterval(3600),
            end: sleepEnd.addingTimeInterval(5400),
            activeKcal: 310.5,
            totalKcal: 360.0,
            distanceMeters: 5_000,
            avgHR: 152,
            maxHR: 174
        )
        let workoutOutcome = router.route(data: workoutFrame, context: context)
        guard case .decoded(_, .workout(let workout)) = workoutOutcome else {
            Issue.record("Expected workout, got \(workoutOutcome)")
            return
        }
        #expect(workout.kind == .running)
        #expect(abs(workout.activeCalories - 310.5) < 0.1)
        #expect(workout.distanceMeters == 5_000)
        #expect(workout.averageHeartRate == 152)
        #expect(workout.maxHeartRate == 174)
    }

    @Test("Fit3 vendor frame rejects corrupted checksum")
    func fit3VendorFrameRejectsBadChecksum() {
        var frame = Fit3PacketBuilder.heartRatePayload(timestamp: Date(), bpm: 68)
        frame[frame.count - 1] ^= 0xFF
        let context = TelemetryPacketContext(
            serviceUUID: Fit3UUIDs.fit3TelemetryServiceUUID,
            characteristicUUID: Fit3UUIDs.fit3TelemetryNotifyUUID
        )
        let outcome = router.route(data: frame, context: context)
        guard case .failed = outcome else {
            Issue.record("Expected failed parse for corrupted checksum, got \(outcome)")
            return
        }
    }

    @Test("Hex string parsing")
    func hexStringParsing() {
        let parsed = Data.fromHexString("AA 55 01-02")
        #expect(parsed == Data([0xAA, 0x55, 0x01, 0x02]))
        #expect(Data.fromHexString("AA 5") == nil)
    }
}
