import Foundation

public enum PacketParseError: Error, LocalizedError, Equatable, Sendable {
    case truncated(expected: Int, actual: Int)
    case invalidHeader(String)
    case checksumMismatch(expected: UInt8, actual: UInt8)
    case unsupportedCharacteristic(String)
    case unsupportedOpcode(UInt8)
    case malformedPayload(String)

    public var errorDescription: String? {
        switch self {
        case .truncated(let expected, let actual):
            return "Packet truncated: expected at least \(expected) bytes, got \(actual)."
        case .invalidHeader(let detail):
            return "Invalid packet header: \(detail)"
        case .checksumMismatch(let expected, let actual):
            return String(format: "Checksum mismatch: expected 0x%02X, got 0x%02X.", expected, actual)
        case .unsupportedCharacteristic(let uuid):
            return "No decoder registered for characteristic \(uuid)."
        case .unsupportedOpcode(let opcode):
            return String(format: "Unsupported Fit3 telemetry opcode: 0x%02X.", opcode)
        case .malformedPayload(let reason):
            return "Malformed payload: \(reason)"
        }
    }
}

public struct TelemetryPacketContext: Sendable {
    public let packetID: UUID
    public let serviceUUID: String
    public let characteristicUUID: String
    public let receivedAt: Date
    public let vendorConfig: Fit3VendorChannelConfig

    public init(
        packetID: UUID = UUID(),
        serviceUUID: String,
        characteristicUUID: String,
        receivedAt: Date = Date(),
        vendorConfig: Fit3VendorChannelConfig = Fit3VendorChannelConfig()
    ) {
        self.packetID = packetID
        self.serviceUUID = serviceUUID.uppercased()
        self.characteristicUUID = characteristicUUID.uppercased()
        self.receivedAt = receivedAt
        self.vendorConfig = vendorConfig
    }
}

public protocol TelemetryPacketDecoder: Sendable {
    var decoderName: String { get }
    func canDecode(context: TelemetryPacketContext, data: Data) -> Bool
    func decode(context: TelemetryPacketContext, data: Data) throws -> ParsedTelemetryEvent
}

public enum TelemetryRouteOutcome: Equatable, Sendable {
    case decoded(decoderName: String, event: ParsedTelemetryEvent)
    case unhandled(reason: String)
    case failed(decoderName: String, error: String)
}

public final class TelemetryPacketRouter: Sendable {
    public let decoders: [any TelemetryPacketDecoder]

    public init(decoders: [any TelemetryPacketDecoder] = TelemetryPacketRouter.defaultDecoders()) {
        self.decoders = decoders
    }

    public static func defaultDecoders() -> [any TelemetryPacketDecoder] {
        [
            HeartRateMeasurementDecoder(),
            PulseOximeterDecoder(),
            BatteryLevelDecoder(),
            RunningSpeedCadenceDecoder(),
            Fit3VendorFrameDecoder()
        ]
    }

    public func route(data: Data, context: TelemetryPacketContext) -> TelemetryRouteOutcome {
        guard !data.isEmpty else {
            return .unhandled(reason: "Empty payload")
        }

        for decoder in decoders where decoder.canDecode(context: context, data: data) {
            do {
                let event = try decoder.decode(context: context, data: data)
                return .decoded(decoderName: decoder.decoderName, event: event)
            } catch {
                return .failed(decoderName: decoder.decoderName, error: error.localizedDescription)
            }
        }
        return .unhandled(reason: "No matching decoder for \(context.characteristicUUID)")
    }
}

/// Bounds-checked binary reader for BLE little-endian & IEEE-11073 payloads.
public struct BinaryReader {
    private let bytes: [UInt8]
    public private(set) var offset: Int = 0

    public var remainingCount: Int {
        max(0, bytes.count - offset)
    }

    public init(data: Data) {
        self.bytes = Array(data)
    }

    public mutating func readUInt8() throws -> UInt8 {
        try ensureAvailable(1)
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func readUInt16LE() throws -> UInt16 {
        try ensureAvailable(2)
        defer { offset += 2 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    public mutating func readInt16LE() throws -> Int16 {
        Int16(bitPattern: try readUInt16LE())
    }

    public mutating func readUInt32LE() throws -> UInt32 {
        try ensureAvailable(4)
        defer { offset += 4 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    public mutating func readFloat32LE() throws -> Float {
        let bits = try readUInt32LE()
        return Float(bitPattern: bits)
    }

    /// IEEE-11073 16-bit SFLOAT (4-bit signed exponent, 12-bit signed mantissa)
    public mutating func readSFLOAT16LE() throws -> Double? {
        let raw = try readUInt16LE()
        // Special IEEE-11073 values (NaN, NRes, +INF, -INF, RFU)
        switch raw {
        case 0x07FF, 0x0800, 0x07FE, 0x0802, 0x0801:
            return nil
        default:
            break
        }
        var mantissa = Int(raw & 0x0FFF)
        if mantissa >= 0x0800 {
            mantissa -= 0x1000
        }
        var exponent = Int((raw >> 12) & 0x000F)
        if exponent >= 0x0008 {
            exponent -= 0x0010
        }
        return Double(mantissa) * pow(10.0, Double(exponent))
    }

    public mutating func readBytes(count: Int) throws -> Data {
        try ensureAvailable(count)
        defer { offset += count }
        return Data(bytes[offset..<(offset + count)])
    }

    private func ensureAvailable(_ count: Int) throws {
        guard offset + count <= bytes.count else {
            throw PacketParseError.truncated(expected: offset + count, actual: bytes.count)
        }
    }
}

public extension Data {
    static func fromHexString(_ hex: String) -> Data? {
        let cleaned = hex
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "\n", with: "")
        guard !cleaned.isEmpty, cleaned.count.isMultiple(of: 2) else { return nil }
        var result = Data(capacity: cleaned.count / 2)
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let nextIndex = cleaned.index(index, offsetBy: 2)
            let byteString = cleaned[index..<nextIndex]
            guard let byte = UInt8(byteString, radix: 16) else { return nil }
            result.append(byte)
            index = nextIndex
        }
        return result
    }

    var hexFormatted: String {
        map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
