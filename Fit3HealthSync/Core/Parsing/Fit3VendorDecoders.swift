import Foundation

public enum Fit3FrameOpcode: UInt8, CaseIterable, Sendable {
    case stepsAndCalories = 0x01
    case heartRate = 0x02
    case sleepSession = 0x03
    case workout = 0x04
    case bloodOxygen = 0x05
    case calories = 0x06
    case battery = 0x07
}

/// Modular decoder for Galaxy Fit3 vendor telemetry frames (`0xAA 0x55` header + opcode + XOR checksum).
/// As you map additional Fit3 GATT characteristics in the GATT Inspector, register their UUIDs in
/// `Fit3VendorChannelConfig` or add new `Fit3OpcodeHandler` closures.
public struct Fit3VendorFrameDecoder: TelemetryPacketDecoder {
    public let decoderName = "Galaxy Fit3 Vendor Frame"

    public static let syncByte0: UInt8 = 0xAA
    public static let syncByte1: UInt8 = 0x55

    public init() {}

    public func canDecode(context: TelemetryPacketContext, data: Data) -> Bool {
        if context.vendorConfig.isVendorTelemetryCharacteristic(context.characteristicUUID) {
            return true
        }
        return data.count >= 6 && data[0] == Self.syncByte0 && data[1] == Self.syncByte1
    }

    public func decode(context: TelemetryPacketContext, data: Data) throws -> ParsedTelemetryEvent {
        var reader = BinaryReader(data: data)
        let b0 = try reader.readUInt8()
        let b1 = try reader.readUInt8()
        guard b0 == Self.syncByte0, b1 == Self.syncByte1 else {
            throw PacketParseError.invalidHeader(String(format: "Expected AA 55, got %02X %02X", b0, b1))
        }

        let version = try reader.readUInt8()
        guard version == 0x01 else {
            throw PacketParseError.invalidHeader("Unsupported protocol version \(version)")
        }

        let opcodeRaw = try reader.readUInt8()
        let payloadLength = Int(try reader.readUInt16LE())
        let payload = try reader.readBytes(count: payloadLength)
        let expectedChecksum = try reader.readUInt8()

        let actualChecksum = Self.computeChecksum(
            version: version,
            opcode: opcodeRaw,
            payloadLength: UInt16(payloadLength),
            payload: payload
        )
        guard expectedChecksum == actualChecksum else {
            throw PacketParseError.checksumMismatch(expected: expectedChecksum, actual: actualChecksum)
        }

        guard let opcode = Fit3FrameOpcode(rawValue: opcodeRaw) else {
            throw PacketParseError.unsupportedOpcode(opcodeRaw)
        }

        var payloadReader = BinaryReader(data: payload)
        switch opcode {
        case .stepsAndCalories:
            return try decodeStepsAndCalories(&payloadReader, context: context)
        case .heartRate:
            return try decodeHeartRate(&payloadReader, context: context)
        case .sleepSession:
            return try decodeSleepSession(&payloadReader)
        case .workout:
            return try decodeWorkout(&payloadReader)
        case .bloodOxygen:
            return try decodeBloodOxygen(&payloadReader)
        case .calories:
            return try decodeCalories(&payloadReader)
        case .battery:
            let epoch = TimeInterval(try payloadReader.readUInt32LE())
            let pct = min(100, Int(try payloadReader.readUInt8()))
            return .batteryLevel(pct, Date(timeIntervalSince1970: epoch))
        }
    }

    private func decodeStepsAndCalories(
        _ reader: inout BinaryReader,
        context: TelemetryPacketContext
    ) throws -> ParsedTelemetryEvent {
        let start = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let end = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let steps = Int(try reader.readUInt32LE())
        let distanceMeters = Double(try reader.readUInt32LE())
        let activeKcal = Double(try reader.readUInt32LE()) / 10.0
        let basalKcal = reader.remainingCount >= 2 ? Double(try reader.readUInt16LE()) / 10.0 : nil

        let stepRecord = StepsRecord(
            timestamp: context.receivedAt,
            periodStart: start,
            periodEnd: max(start, end),
            stepCount: steps,
            distanceMeters: distanceMeters,
            sourcePacketID: context.packetID
        )
        let calRecord = CalorieRecord(
            timestamp: context.receivedAt,
            periodStart: start,
            periodEnd: max(start, end),
            activeKilocalories: activeKcal,
            basalKilocalories: basalKcal
        )
        return .batch([.steps(stepRecord), .calories(calRecord)])
    }

    private func decodeHeartRate(
        _ reader: inout BinaryReader,
        context: TelemetryPacketContext
    ) throws -> ParsedTelemetryEvent {
        let timestamp = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let bpm = Int(try reader.readUInt16LE())
        let restingRaw = try reader.readUInt16LE()
        let contactByte = try reader.readUInt8()

        let sample = HeartRateSample(
            timestamp: timestamp,
            bpm: bpm,
            restingBPM: restingRaw > 0 ? Int(restingRaw) : nil,
            sensorContact: contactByte != 0,
            sourcePacketID: context.packetID
        )
        return .heartRate(sample)
    }

    private func decodeSleepSession(_ reader: inout BinaryReader) throws -> ParsedTelemetryEvent {
        let start = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let end = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let scoreByte = try reader.readUInt8()
        let segmentCount = Int(try reader.readUInt8())

        let sessionID = UUID()
        var segments: [SleepSegment] = []
        segments.reserveCapacity(segmentCount)

        for _ in 0..<segmentCount {
            let stageByte = try reader.readUInt8()
            let offsetMin = TimeInterval(try reader.readUInt16LE()) * 60.0
            let durationMin = TimeInterval(try reader.readUInt16LE()) * 60.0
            let stage = mapSleepStage(stageByte)
            let segStart = start.addingTimeInterval(offsetMin)
            let segEnd = segStart.addingTimeInterval(durationMin)
            segments.append(SleepSegment(startDate: segStart, endDate: segEnd, stage: stage, sessionID: sessionID))
        }

        let session = SleepSession(
            id: sessionID,
            startDate: start,
            endDate: max(start, end),
            segments: segments,
            sleepScore: scoreByte > 0 ? Int(scoreByte) : nil
        )
        return .sleepSession(session)
    }

    private func decodeWorkout(_ reader: inout BinaryReader) throws -> ParsedTelemetryEvent {
        let kindByte = try reader.readUInt8()
        let start = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let end = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let activeKcal = Double(try reader.readUInt32LE()) / 10.0
        let totalKcalRaw = try reader.readUInt32LE()
        let distanceRaw = try reader.readUInt32LE()
        let avgHR = try reader.readUInt16LE()
        let maxHR = try reader.readUInt16LE()

        let workout = WorkoutRecord(
            kind: mapWorkoutKind(kindByte),
            startDate: start,
            endDate: max(start, end),
            activeCalories: activeKcal,
            totalCalories: totalKcalRaw > 0 ? Double(totalKcalRaw) / 10.0 : nil,
            distanceMeters: distanceRaw > 0 ? Double(distanceRaw) : nil,
            averageHeartRate: avgHR > 0 ? Int(avgHR) : nil,
            maxHeartRate: maxHR > 0 ? Int(maxHR) : nil
        )
        return .workout(workout)
    }

    private func decodeBloodOxygen(_ reader: inout BinaryReader) throws -> ParsedTelemetryEvent {
        let timestamp = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let spo2Tenths = try reader.readUInt16LE()
        let pulseRaw = try reader.readUInt16LE()
        let spotFlag = try reader.readUInt8()

        let pct = Double(spo2Tenths) / 10.0
        guard pct >= 50.0, pct <= 100.0 else {
            throw PacketParseError.malformedPayload("SpO2 percentage out of physiological range: \(pct)%")
        }

        let sample = BloodOxygenSample(
            timestamp: timestamp,
            percentage: pct,
            pulseRateBPM: pulseRaw > 0 ? Int(pulseRaw) : nil,
            isSpotCheck: spotFlag != 0
        )
        return .bloodOxygen(sample)
    }

    private func decodeCalories(_ reader: inout BinaryReader) throws -> ParsedTelemetryEvent {
        let start = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let end = Date(timeIntervalSince1970: TimeInterval(try reader.readUInt32LE()))
        let activeKcal = Double(try reader.readUInt32LE()) / 10.0
        let basalRaw = reader.remainingCount >= 2 ? try reader.readUInt16LE() : 0

        let record = CalorieRecord(
            periodStart: start,
            periodEnd: max(start, end),
            activeKilocalories: activeKcal,
            basalKilocalories: basalRaw > 0 ? Double(basalRaw) / 10.0 : nil
        )
        return .calories(record)
    }

    private func mapSleepStage(_ code: UInt8) -> SleepStage {
        switch code {
        case 0: return .awake
        case 1: return .light
        case 2: return .deep
        case 3: return .rem
        default: return .inBed
        }
    }

    private func mapWorkoutKind(_ code: UInt8) -> WorkoutKind {
        switch code {
        case 1: return .walking
        case 2: return .running
        case 3: return .cycling
        case 4: return .swimming
        case 5: return .strengthTraining
        case 6: return .yoga
        case 7: return .hiking
        case 8: return .elliptical
        default: return .other
        }
    }

    public static func computeChecksum(
        version: UInt8,
        opcode: UInt8,
        payloadLength: UInt16,
        payload: Data
    ) -> UInt8 {
        var xor: UInt8 = version ^ opcode ^ UInt8(payloadLength & 0xFF) ^ UInt8((payloadLength >> 8) & 0xFF)
        for byte in payload {
            xor ^= byte
        }
        return xor
    }
}

/// Helper to encode Fit3 vendor frames (used by Demo Fit3 simulator, GATT Inspector tests, and unit tests).
public enum Fit3PacketBuilder {
    public static func frame(opcode: Fit3FrameOpcode, payload: Data) -> Data {
        var data = Data()
        let version: UInt8 = 0x01
        let length = UInt16(payload.count)
        data.append(Fit3VendorFrameDecoder.syncByte0)
        data.append(Fit3VendorFrameDecoder.syncByte1)
        data.append(version)
        data.append(opcode.rawValue)
        data.append(UInt8(length & 0xFF))
        data.append(UInt8((length >> 8) & 0xFF))
        data.append(payload)
        let checksum = Fit3VendorFrameDecoder.computeChecksum(
            version: version,
            opcode: opcode.rawValue,
            payloadLength: length,
            payload: payload
        )
        data.append(checksum)
        return data
    }

    public static func stepsAndCaloriesPayload(
        start: Date,
        end: Date,
        steps: UInt32,
        distanceMeters: UInt32,
        activeKcal: Double,
        basalKcal: Double = 0
    ) -> Data {
        var payload = Data()
        appendUInt32LE(&payload, UInt32(max(0, start.timeIntervalSince1970)))
        appendUInt32LE(&payload, UInt32(max(0, end.timeIntervalSince1970)))
        appendUInt32LE(&payload, steps)
        appendUInt32LE(&payload, distanceMeters)
        appendUInt32LE(&payload, UInt32((activeKcal * 10.0).rounded()))
        appendUInt16LE(&payload, UInt16((basalKcal * 10.0).rounded()))
        return frame(opcode: .stepsAndCalories, payload: payload)
    }

    public static func heartRatePayload(
        timestamp: Date,
        bpm: UInt16,
        restingBPM: UInt16 = 0,
        sensorContact: Bool = true
    ) -> Data {
        var payload = Data()
        appendUInt32LE(&payload, UInt32(max(0, timestamp.timeIntervalSince1970)))
        appendUInt16LE(&payload, bpm)
        appendUInt16LE(&payload, restingBPM)
        payload.append(sensorContact ? 1 : 0)
        return frame(opcode: .heartRate, payload: payload)
    }

    public static func sleepPayload(
        start: Date,
        end: Date,
        score: UInt8,
        stages: [(stage: SleepStage, offsetMinutes: UInt16, durationMinutes: UInt16)]
    ) -> Data {
        var payload = Data()
        appendUInt32LE(&payload, UInt32(max(0, start.timeIntervalSince1970)))
        appendUInt32LE(&payload, UInt32(max(0, end.timeIntervalSince1970)))
        payload.append(score)
        payload.append(UInt8(stages.count))
        for seg in stages {
            let code: UInt8
            switch seg.stage {
            case .awake: code = 0
            case .light: code = 1
            case .deep: code = 2
            case .rem: code = 3
            case .inBed: code = 4
            }
            payload.append(code)
            appendUInt16LE(&payload, seg.offsetMinutes)
            appendUInt16LE(&payload, seg.durationMinutes)
        }
        return frame(opcode: .sleepSession, payload: payload)
    }

    public static func workoutPayload(
        kind: WorkoutKind,
        start: Date,
        end: Date,
        activeKcal: Double,
        totalKcal: Double = 0,
        distanceMeters: UInt32 = 0,
        avgHR: UInt16 = 0,
        maxHR: UInt16 = 0
    ) -> Data {
        var payload = Data()
        let kindCode: UInt8
        switch kind {
        case .walking: kindCode = 1
        case .running: kindCode = 2
        case .cycling: kindCode = 3
        case .swimming: kindCode = 4
        case .strengthTraining: kindCode = 5
        case .yoga: kindCode = 6
        case .hiking: kindCode = 7
        case .elliptical: kindCode = 8
        case .other: kindCode = 0
        }
        payload.append(kindCode)
        appendUInt32LE(&payload, UInt32(max(0, start.timeIntervalSince1970)))
        appendUInt32LE(&payload, UInt32(max(0, end.timeIntervalSince1970)))
        appendUInt32LE(&payload, UInt32((activeKcal * 10.0).rounded()))
        appendUInt32LE(&payload, UInt32((totalKcal * 10.0).rounded()))
        appendUInt32LE(&payload, distanceMeters)
        appendUInt16LE(&payload, avgHR)
        appendUInt16LE(&payload, maxHR)
        return frame(opcode: .workout, payload: payload)
    }

    public static func bloodOxygenPayload(
        timestamp: Date,
        percentage: Double,
        pulseRate: UInt16 = 0,
        isSpotCheck: Bool = true
    ) -> Data {
        var payload = Data()
        appendUInt32LE(&payload, UInt32(max(0, timestamp.timeIntervalSince1970)))
        appendUInt16LE(&payload, UInt16((percentage * 10.0).rounded()))
        appendUInt16LE(&payload, pulseRate)
        payload.append(isSpotCheck ? 1 : 0)
        return frame(opcode: .bloodOxygen, payload: payload)
    }

    public static func standardHeartRatePacket(bpm: UInt8, rrIntervalMS: Double? = nil) -> Data {
        var data = Data()
        var flags: UInt8 = 0b0000_0110 // Sensor contact supported & detected
        if rrIntervalMS != nil {
            flags |= 0b0001_0000
        }
        data.append(flags)
        data.append(bpm)
        if let rr = rrIntervalMS {
            let raw = UInt16(((rr / 1000.0) * 1024.0).rounded())
            appendUInt16LE(&data, raw)
        }
        return data
    }

    private static func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
