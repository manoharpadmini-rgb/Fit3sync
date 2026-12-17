import Foundation

public enum BLEMockDevice {
    public static func buildDemoGATTServices() -> [GATTServiceItem] {
        [
            GATTServiceItem(
                uuid: Fit3UUIDs.heartRateService,
                characteristics: [
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.heartRateMeasurement,
                        serviceUUID: Fit3UUIDs.heartRateService,
                        properties: ["Notify"],
                        canRead: false,
                        canWrite: false,
                        canNotify: true,
                        isNotifying: true,
                        decodedPreview: "72 bpm"
                    ),
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.bodySensorLocation,
                        serviceUUID: Fit3UUIDs.heartRateService,
                        properties: ["Read"],
                        canRead: true,
                        canWrite: false,
                        canNotify: false,
                        lastValue: Data([0x02]),
                        decodedPreview: "Wrist"
                    )
                ]
            ),
            GATTServiceItem(
                uuid: Fit3UUIDs.pulseOximeterService,
                characteristics: [
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.plxSpotCheckMeasurement,
                        serviceUUID: Fit3UUIDs.pulseOximeterService,
                        properties: ["Indicate"],
                        canRead: false,
                        canWrite: false,
                        canNotify: true,
                        isNotifying: true,
                        decodedPreview: "98.0% SpO2"
                    )
                ]
            ),
            GATTServiceItem(
                uuid: Fit3UUIDs.batteryService,
                characteristics: [
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.batteryLevel,
                        serviceUUID: Fit3UUIDs.batteryService,
                        properties: ["Read", "Notify"],
                        canRead: true,
                        canWrite: false,
                        canNotify: true,
                        isNotifying: true,
                        lastValue: Data([84]),
                        decodedPreview: "Battery: 84%"
                    )
                ]
            ),
            GATTServiceItem(
                uuid: Fit3UUIDs.deviceInformationService,
                characteristics: [
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.manufacturerName,
                        serviceUUID: Fit3UUIDs.deviceInformationService,
                        properties: ["Read"],
                        canRead: true,
                        canWrite: false,
                        canNotify: false,
                        lastValue: Data("Samsung Electronics".utf8),
                        decodedPreview: "Samsung Electronics"
                    ),
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.modelNumber,
                        serviceUUID: Fit3UUIDs.deviceInformationService,
                        properties: ["Read"],
                        canRead: true,
                        canWrite: false,
                        canNotify: false,
                        lastValue: Data("SM-R390".utf8),
                        decodedPreview: "SM-R390"
                    )
                ]
            ),
            GATTServiceItem(
                uuid: Fit3UUIDs.fit3TelemetryServiceUUID,
                characteristics: [
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.fit3TelemetryNotifyUUID,
                        serviceUUID: Fit3UUIDs.fit3TelemetryServiceUUID,
                        properties: ["Notify"],
                        canRead: false,
                        canWrite: false,
                        canNotify: true,
                        isNotifying: true,
                        decodedPreview: "Fit3 Framed Telemetry"
                    ),
                    GATTCharacteristicItem(
                        uuid: Fit3UUIDs.fit3TelemetryWriteUUID,
                        serviceUUID: Fit3UUIDs.fit3TelemetryServiceUUID,
                        properties: ["Write", "WriteNoResp"],
                        canRead: false,
                        canWrite: true,
                        canNotify: false
                    )
                ]
            )
        ]
    }

    public static func generateSevenDayBaselineEvents(now: Date = Date(), calendar: Calendar = .current) -> [ParsedTelemetryEvent] {
        var events: [ParsedTelemetryEvent] = []
        let todayStart = calendar.startOfDay(for: now)

        let dailySteps = [7420, 10840, 6190, 11420, 9380, 12650, 8640]
        let dailyCalories = [380.0, 560.0, 310.0, 615.0, 485.0, 680.0, 435.0]
        let sleepScores = [78, 86, 72, 89, 81, 91, 84]

        for (index, dayOffset) in (0..<7).reversed().enumerated() {
            guard let dayStart = calendar.date(byAdding: .day, value: -dayOffset, to: todayStart) else { continue }
            let dayEnd = dayOffset == 0 ? now : (calendar.date(byAdding: .hour, value: 22, to: dayStart) ?? dayStart)

            events.append(.steps(StepsRecord(
                timestamp: dayEnd,
                periodStart: dayStart,
                periodEnd: dayEnd,
                stepCount: dailySteps[index],
                distanceMeters: Double(dailySteps[index]) * 0.74
            )))
            events.append(.calories(CalorieRecord(
                timestamp: dayEnd,
                periodStart: dayStart,
                periodEnd: dayEnd,
                activeKilocalories: dailyCalories[index],
                basalKilocalories: 1520
            )))

            // Morning sleep session ending at 07:05 on that day
            if let sleepEnd = calendar.date(byAdding: .minute, value: 7 * 60 + 5, to: dayStart) {
                let sleepStart = sleepEnd.addingTimeInterval(-7.2 * 3600)
                let sessionID = UUID()
                let segments: [SleepSegment] = [
                    SleepSegment(startDate: sleepStart, endDate: sleepStart.addingTimeInterval(20 * 60), stage: .light, sessionID: sessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(20 * 60), endDate: sleepStart.addingTimeInterval(110 * 60), stage: .deep, sessionID: sessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(110 * 60), endDate: sleepStart.addingTimeInterval(210 * 60), stage: .light, sessionID: sessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(210 * 60), endDate: sleepStart.addingTimeInterval(280 * 60), stage: .rem, sessionID: sessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(280 * 60), endDate: sleepStart.addingTimeInterval(292 * 60), stage: .awake, sessionID: sessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(292 * 60), endDate: sleepStart.addingTimeInterval(355 * 60), stage: .deep, sessionID: sessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(355 * 60), endDate: sleepEnd, stage: .rem, sessionID: sessionID)
                ]
                events.append(.sleepSession(SleepSession(
                    id: sessionID,
                    startDate: sleepStart,
                    endDate: sleepEnd,
                    segments: segments,
                    sleepScore: sleepScores[index]
                )))
            }

            // Hourly HR samples for today and key samples for past days
            let sampleHours = dayOffset == 0 ? [8, 10, 12, 14, 16, 18, 20] : [9, 15, 20]
            for hour in sampleHours {
                if let sampleDate = calendar.date(byAdding: .hour, value: hour, to: dayStart), sampleDate <= now {
                    let bpm = 60 + ((index * 7 + hour * 3) % 42)
                    events.append(.heartRate(HeartRateSample(
                        timestamp: sampleDate,
                        bpm: bpm,
                        restingBPM: 58,
                        sensorContact: true
                    )))
                }
            }

            // SpO2 reading
            if let spo2Date = calendar.date(byAdding: .hour, value: 8, to: dayStart), spo2Date <= now {
                events.append(.bloodOxygen(BloodOxygenSample(
                    timestamp: spo2Date,
                    percentage: 97.4 + Double(index % 3) * 0.6,
                    pulseRateBPM: 64,
                    isSpotCheck: true
                )))
            }
        }

        // Add two recent workouts
        let runEnd = now.addingTimeInterval(-3600 * 3)
        let runStart = runEnd.addingTimeInterval(-34 * 60)
        events.append(.workout(WorkoutRecord(
            kind: .running,
            startDate: runStart,
            endDate: runEnd,
            activeCalories: 312,
            totalCalories: 368,
            distanceMeters: 5240,
            averageHeartRate: 148,
            maxHeartRate: 171
        )))

        if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
           let walkStart = calendar.date(byAdding: .hour, value: 17, to: yesterday) {
            events.append(.workout(WorkoutRecord(
                kind: .walking,
                startDate: walkStart,
                endDate: walkStart.addingTimeInterval(42 * 60),
                activeCalories: 195,
                totalCalories: 245,
                distanceMeters: 3420,
                averageHeartRate: 112,
                maxHeartRate: 126
            )))
        }

        events.append(.batteryLevel(84, now))
        return events
    }

    public static func generateLiveTelemetryPacket(now: Date = Date()) -> (serviceUUID: String, characteristicUUID: String, data: Data) {
        let roll = Int.random(in: 0...2)
        switch roll {
        case 0:
            let bpm = UInt8(Int.random(in: 64...88))
            return (
                Fit3UUIDs.heartRateService,
                Fit3UUIDs.heartRateMeasurement,
                Fit3PacketBuilder.standardHeartRatePacket(bpm: bpm, rrIntervalMS: 830)
            )
        case 1:
            let spo2 = Double.random(in: 97.0...99.4)
            return (
                Fit3UUIDs.fit3TelemetryServiceUUID,
                Fit3UUIDs.fit3TelemetryNotifyUUID,
                Fit3PacketBuilder.bloodOxygenPayload(timestamp: now, percentage: spo2, pulseRate: 68)
            )
        default:
            let bpm = UInt16(Int.random(in: 65...92))
            return (
                Fit3UUIDs.fit3TelemetryServiceUUID,
                Fit3UUIDs.fit3TelemetryNotifyUUID,
                Fit3PacketBuilder.heartRatePayload(timestamp: now, bpm: bpm, restingBPM: 58)
            )
        }
    }
}
