import Foundation

/// Bluetooth SIG Heart Rate Measurement (0x2A37)
public struct HeartRateMeasurementDecoder: TelemetryPacketDecoder {
    public let decoderName = "SIG Heart Rate (0x2A37)"

    public init() {}

    public func canDecode(context: TelemetryPacketContext, data: Data) -> Bool {
        context.characteristicUUID == Fit3UUIDs.heartRateMeasurement
    }

    public func decode(context: TelemetryPacketContext, data: Data) throws -> ParsedTelemetryEvent {
        var reader = BinaryReader(data: data)
        let flags = try reader.readUInt8()

        let isUInt16Format = (flags & 0x01) != 0
        let sensorContactSupported = (flags & 0x04) != 0
        let sensorContactDetected = (flags & 0x02) != 0
        let energyExpendedPresent = (flags & 0x08) != 0
        let rrIntervalPresent = (flags & 0x10) != 0

        let bpm: Int
        if isUInt16Format {
            bpm = Int(try reader.readUInt16LE())
        } else {
            bpm = Int(try reader.readUInt8())
        }

        let energyExpendedKJ: Int?
        if energyExpendedPresent {
            energyExpendedKJ = Int(try reader.readUInt16LE())
        } else {
            energyExpendedKJ = nil
        }

        var rrIntervalsMS: [Double] = []
        if rrIntervalPresent {
            while reader.remainingCount >= 2 {
                let rawRR = try reader.readUInt16LE()
                // Bluetooth SIG spec: resolution is 1/1024 second
                let ms = (Double(rawRR) / 1024.0) * 1000.0
                rrIntervalsMS.append(ms)
            }
        }

        let sample = HeartRateSample(
            timestamp: context.receivedAt,
            bpm: bpm,
            sensorContact: sensorContactSupported ? sensorContactDetected : nil,
            energyExpendedKJ: energyExpendedKJ,
            rrIntervalsMS: rrIntervalsMS,
            sourcePacketID: context.packetID
        )
        return .heartRate(sample)
    }
}

/// Bluetooth SIG Pulse Oximeter Service Spot-Check (0x2A5E) & Continuous (0x2A5F)
public struct PulseOximeterDecoder: TelemetryPacketDecoder {
    public let decoderName = "SIG Pulse Oximeter (0x2A5E/0x2A5F)"

    public init() {}

    public func canDecode(context: TelemetryPacketContext, data: Data) -> Bool {
        context.characteristicUUID == Fit3UUIDs.plxSpotCheckMeasurement
            || context.characteristicUUID == Fit3UUIDs.plxContinuousMeasurement
    }

    public func decode(context: TelemetryPacketContext, data: Data) throws -> ParsedTelemetryEvent {
        var reader = BinaryReader(data: data)
        let _ = try reader.readUInt8() // Flags byte (timestamp / measurement status / etc.)
        let isSpotCheck = context.characteristicUUID == Fit3UUIDs.plxSpotCheckMeasurement

        guard let spo2 = try reader.readSFLOAT16LE(), spo2 > 0, spo2 <= 100 else {
            throw PacketParseError.malformedPayload("Invalid SpO2 SFLOAT-16 value")
        }

        let pulseRate = try reader.readSFLOAT16LE().map { Int($0.rounded()) }

        let sample = BloodOxygenSample(
            timestamp: context.receivedAt,
            percentage: spo2,
            pulseRateBPM: pulseRate,
            isSpotCheck: isSpotCheck
        )
        return .bloodOxygen(sample)
    }
}

/// Bluetooth SIG Battery Level (0x2A19)
public struct BatteryLevelDecoder: TelemetryPacketDecoder {
    public let decoderName = "SIG Battery Level (0x2A19)"

    public init() {}

    public func canDecode(context: TelemetryPacketContext, data: Data) -> Bool {
        context.characteristicUUID == Fit3UUIDs.batteryLevel
    }

    public func decode(context: TelemetryPacketContext, data: Data) throws -> ParsedTelemetryEvent {
        var reader = BinaryReader(data: data)
        let level = min(100, Int(try reader.readUInt8()))
        return .batteryLevel(level, context.receivedAt)
    }
}

/// Bluetooth SIG Running Speed and Cadence (0x2A53) - maps step cadence/distance updates when broadcast
public struct RunningSpeedCadenceDecoder: TelemetryPacketDecoder {
    public let decoderName = "SIG RSC Measurement (0x2A53)"

    public init() {}

    public func canDecode(context: TelemetryPacketContext, data: Data) -> Bool {
        context.characteristicUUID == Fit3UUIDs.rscMeasurement
    }

    public func decode(context: TelemetryPacketContext, data: Data) throws -> ParsedTelemetryEvent {
        var reader = BinaryReader(data: data)
        let flags = try reader.readUInt8()
        let stridePresent = (flags & 0x01) != 0
        let totalDistancePresent = (flags & 0x02) != 0

        let _ = try reader.readUInt16LE() // Instantaneous speed (1/256 m/s)
        let cadenceSPM = Int(try reader.readUInt8()) // Steps per minute

        if stridePresent {
            let _ = try reader.readUInt16LE()
        }

        var distanceMeters: Double?
        if totalDistancePresent && reader.remainingCount >= 4 {
            // 1/10 meter units
            distanceMeters = Double(try reader.readUInt32LE()) / 10.0
        }

        // Convert instantaneous cadence sample into a 1-minute rolling step estimate window
        let periodEnd = context.receivedAt
        let periodStart = periodEnd.addingTimeInterval(-60)
        let record = StepsRecord(
            timestamp: context.receivedAt,
            periodStart: periodStart,
            periodEnd: periodEnd,
            stepCount: cadenceSPM,
            distanceMeters: distanceMeters,
            sourcePacketID: context.packetID
        )
        return .steps(record)
    }
}
