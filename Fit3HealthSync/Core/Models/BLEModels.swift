import Foundation

public enum BLEConnectionState: Equatable, Sendable {
    case unknown
    case poweredOff
    case unauthorized
    case unsupported
    case idle
    case scanning
    case connecting(deviceName: String)
    case discoveringServices(deviceName: String)
    case pairing(deviceName: String)
    case connected(deviceName: String)
    case reconnecting(deviceName: String, attempt: Int)
    case failed(String)

    public var statusTitle: String {
        switch self {
        case .unknown: return "Bluetooth Initializing"
        case .poweredOff: return "Bluetooth Off"
        case .unauthorized: return "Bluetooth Permission Needed"
        case .unsupported: return "Bluetooth Unsupported"
        case .idle: return "Disconnected"
        case .scanning: return "Scanning for Fit3..."
        case .connecting(let name): return "Connecting to \(name)..."
        case .discoveringServices(let name): return "Inspecting GATT on \(name)..."
        case .pairing(let name): return "Pairing with \(name)..."
        case .connected(let name): return "Connected to \(name)"
        case .reconnecting(let name, let attempt): return "Reconnecting to \(name) (#\(attempt))..."
        case .failed(let message): return "Connection Error: \(message)"
        }
    }

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isScanning: Bool {
        if case .scanning = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .scanning, .connecting, .discoveringServices, .pairing, .reconnecting:
            return true
        default:
            return false
        }
    }
}

public enum Fit3UUIDs {
    // Standard Bluetooth SIG Services
    public static let heartRateService = "180D"
    public static let pulseOximeterService = "1822"
    public static let batteryService = "180F"
    public static let deviceInformationService = "180A"
    public static let runningSpeedAndCadenceService = "1814"
    public static let currentTimeService = "1805"

    // Standard Bluetooth SIG Characteristics
    public static let heartRateMeasurement = "2A37"
    public static let bodySensorLocation = "2A38"
    public static let plxSpotCheckMeasurement = "2A5E"
    public static let plxContinuousMeasurement = "2A5F"
    public static let plxFeatures = "2A60"
    public static let batteryLevel = "2A19"
    public static let rscMeasurement = "2A53"
    public static let manufacturerName = "2A29"
    public static let modelNumber = "2A24"
    public static let firmwareRevision = "2A26"
    public static let currentTime = "2A2B"

    // Samsung / Galaxy Fit3 known & candidate vendor wearable UUIDs
    // (Users can also override/add UUIDs from the GATT Inspector)
    public static let samsungWearableServicePrimary = "FD69"
    public static let samsungWearableServiceAlt = "FDAA"
    public static let samsungAccessoryService = "FE59"
    public static let fit3TelemetryServiceUUID = "8B00ACE7-EB0B-49B0-BBE9-9AEE0A26E1A3"
    public static let fit3TelemetryNotifyUUID = "8B00ACE8-EB0B-49B0-BBE9-9AEE0A26E1A3"
    public static let fit3TelemetryWriteUUID = "8B00ACE9-EB0B-49B0-BBE9-9AEE0A26E1A3"

    public static let autoSubscribeCharacteristicUUIDs: Set<String> = [
        heartRateMeasurement,
        plxSpotCheckMeasurement,
        plxContinuousMeasurement,
        batteryLevel,
        rscMeasurement,
        fit3TelemetryNotifyUUID
    ]

    public static func knownName(for uuid: String) -> String? {
        let normalized = uuid.uppercased()
        switch normalized {
        case heartRateService: return "Heart Rate Service"
        case pulseOximeterService: return "Pulse Oximeter Service"
        case batteryService: return "Battery Service"
        case deviceInformationService: return "Device Information"
        case runningSpeedAndCadenceService: return "Running Speed & Cadence"
        case currentTimeService: return "Current Time Service"
        case heartRateMeasurement: return "Heart Rate Measurement"
        case bodySensorLocation: return "Body Sensor Location"
        case plxSpotCheckMeasurement: return "PLX Spot-Check Measurement"
        case plxContinuousMeasurement: return "PLX Continuous Measurement"
        case plxFeatures: return "PLX Features"
        case batteryLevel: return "Battery Level"
        case rscMeasurement: return "RSC Measurement"
        case manufacturerName: return "Manufacturer Name"
        case modelNumber: return "Model Number"
        case firmwareRevision: return "Firmware Revision"
        case currentTime: return "Current Time"
        case samsungWearableServicePrimary: return "Samsung Wearable Service (FD69)"
        case samsungWearableServiceAlt: return "Samsung Wearable Alt (FDAA)"
        case samsungAccessoryService: return "Samsung / Nordic DFU (FE59)"
        case fit3TelemetryServiceUUID: return "Galaxy Fit3 Vendor Telemetry"
        case fit3TelemetryNotifyUUID: return "Fit3 Telemetry Notify"
        case fit3TelemetryWriteUUID: return "Fit3 Command Write"
        default: return nil
        }
    }
}

public struct Fit3VendorChannelConfig: Codable, Equatable, Sendable {
    public var customNotifyUUIDs: [String]
    public var preferredCommandWriteUUID: String

    public init(
        customNotifyUUIDs: [String] = [Fit3UUIDs.fit3TelemetryNotifyUUID],
        preferredCommandWriteUUID: String = Fit3UUIDs.fit3TelemetryWriteUUID
    ) {
        self.customNotifyUUIDs = customNotifyUUIDs
        self.preferredCommandWriteUUID = preferredCommandWriteUUID
    }

    public func isVendorTelemetryCharacteristic(_ uuid: String) -> Bool {
        let normalized = uuid.uppercased()
        return customNotifyUUIDs.contains { $0.uppercased() == normalized }
            || normalized == Fit3UUIDs.fit3TelemetryNotifyUUID
    }
}

public struct DiscoveredPeripheral: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let rssi: Int
    public let advertisedServiceUUIDs: [String]
    public let manufacturerDataHex: String?
    public let isLikelyFit3: Bool
    public let lastSeen: Date

    public init(
        id: UUID,
        name: String,
        rssi: Int,
        advertisedServiceUUIDs: [String] = [],
        manufacturerDataHex: String? = nil,
        isLikelyFit3: Bool = false,
        lastSeen: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.advertisedServiceUUIDs = advertisedServiceUUIDs
        self.manufacturerDataHex = manufacturerDataHex
        self.isLikelyFit3 = isLikelyFit3
        self.lastSeen = lastSeen
    }

    public static func detectLikelyFit3(name: String, advertisedUUIDs: [String], manufacturerData: Data?) -> Bool {
        let lowerName = name.lowercased()
        if lowerName.contains("fit3") || lowerName.contains("galaxy fit") || lowerName.contains("samsung") {
            return true
        }
        let fitServices: Set<String> = [
            Fit3UUIDs.samsungWearableServicePrimary,
            Fit3UUIDs.samsungWearableServiceAlt,
            Fit3UUIDs.fit3TelemetryServiceUUID
        ]
        if advertisedUUIDs.contains(where: { fitServices.contains($0.uppercased()) }) {
            return true
        }
        // Samsung Electronics Co. Ltd. Bluetooth SIG Company ID = 0x0075 (little-endian: 75 00)
        if let mfg = manufacturerData, mfg.count >= 2, mfg[0] == 0x75, mfg[1] == 0x00 {
            return true
        }
        return false
    }
}

public struct GATTDescriptorItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let uuid: String
    public let valueDescription: String?

    public init(uuid: String, valueDescription: String? = nil) {
        self.id = uuid
        self.uuid = uuid
        self.valueDescription = valueDescription
    }
}

public struct GATTCharacteristicItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let uuid: String
    public let serviceUUID: String
    public let properties: [String]
    public let canRead: Bool
    public let canWrite: Bool
    public let canNotify: Bool
    public let isNotifying: Bool
    public let lastValue: Data?
    public let lastUpdated: Date?
    public let decodedPreview: String?
    public let descriptors: [GATTDescriptorItem]

    public var displayName: String {
        Fit3UUIDs.knownName(for: uuid) ?? uuid
    }

    public init(
        uuid: String,
        serviceUUID: String,
        properties: [String],
        canRead: Bool,
        canWrite: Bool,
        canNotify: Bool,
        isNotifying: Bool = false,
        lastValue: Data? = nil,
        lastUpdated: Date? = nil,
        decodedPreview: String? = nil,
        descriptors: [GATTDescriptorItem] = []
    ) {
        self.id = "\(serviceUUID)::\(uuid)"
        self.uuid = uuid
        self.serviceUUID = serviceUUID
        self.properties = properties
        self.canRead = canRead
        self.canWrite = canWrite
        self.canNotify = canNotify
        self.isNotifying = isNotifying
        self.lastValue = lastValue
        self.lastUpdated = lastUpdated
        self.decodedPreview = decodedPreview
        self.descriptors = descriptors
    }
}

public struct GATTServiceItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let uuid: String
    public let isPrimary: Bool
    public let characteristics: [GATTCharacteristicItem]

    public var displayName: String {
        Fit3UUIDs.knownName(for: uuid) ?? "Service \(uuid)"
    }

    public init(
        uuid: String,
        isPrimary: Bool = true,
        characteristics: [GATTCharacteristicItem] = []
    ) {
        self.id = uuid
        self.uuid = uuid
        self.isPrimary = isPrimary
        self.characteristics = characteristics
    }
}

public enum PacketDirection: String, Codable, Sendable {
    case incomingNotify = "NOTIFY"
    case incomingRead = "READ"
    case outgoingWrite = "WRITE"
}

public struct RawPacketLogEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let direction: PacketDirection
    public let serviceUUID: String
    public let characteristicUUID: String
    public let rawData: Data
    public let hexString: String
    public let asciiPreview: String
    public let parseStatus: String
    public let decodedSummary: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: PacketDirection,
        serviceUUID: String,
        characteristicUUID: String,
        rawData: Data,
        parseStatus: String,
        decodedSummary: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.serviceUUID = serviceUUID
        self.characteristicUUID = characteristicUUID
        self.rawData = rawData
        self.hexString = rawData.map { String(format: "%02X", $0) }.joined(separator: " ")
        self.asciiPreview = String(rawData.map { byte in
            (32...126).contains(byte) ? Character(UnicodeScalar(byte)) : "."
        })
        self.parseStatus = parseStatus
        self.decodedSummary = decodedSummary
    }
}
