import Combine
import CoreBluetooth
import Foundation
import Observation

@MainActor
@Observable
public final class BLEManager: NSObject {
    public private(set) var connectionState: BLEConnectionState = .unknown
    public private(set) var discoveredPeripherals: [DiscoveredPeripheral] = []
    public private(set) var gattServices: [GATTServiceItem] = []
    public private(set) var packetLogs: [RawPacketLogEntry] = []
    public private(set) var connectedDeviceInfo: [String: String] = [:]
    public private(set) var lastSignalRSSI: Int?
    public private(set) var isDemoMode: Bool = false

    public var autoReconnectEnabled: Bool = true
    public var filterFit3Only: Bool = false
    public var vendorConfig: Fit3VendorChannelConfig {
        didSet {
            saveVendorConfig()
        }
    }

    public var savedPeripheralID: UUID? {
        get {
            UserDefaults.standard.string(forKey: Keys.savedPeripheralID).flatMap(UUID.init(uuidString:))
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.uuidString, forKey: Keys.savedPeripheralID)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.savedPeripheralID)
            }
        }
    }

    public var savedPeripheralName: String? {
        get { UserDefaults.standard.string(forKey: Keys.savedPeripheralName) }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: Keys.savedPeripheralName)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.savedPeripheralName)
            }
        }
    }

    public var onParsedEvents: (([ParsedTelemetryEvent]) -> Void)?

    private var centralManager: CBCentralManager?
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var pendingDisconnectIntentional = false
    private var reconnectAttempt = 0
    private let maxReconnectAttempts = 5
    private var reconnectTask: Task<Void, Never>?
    private var scanTimeoutTask: Task<Void, Never>?
    private var demoStreamTask: Task<Void, Never>?
    private let router: TelemetryPacketRouter
    private let maxPacketLogs = 300

    private enum Keys {
        static let savedPeripheralID = "fit3.savedPeripheralID"
        static let savedPeripheralName = "fit3.savedPeripheralName"
        static let vendorConfig = "fit3.vendorConfig"
    }

    public init(router: TelemetryPacketRouter = TelemetryPacketRouter(), initializeCentral: Bool = true) {
        self.router = router
        if let data = UserDefaults.standard.data(forKey: Keys.vendorConfig),
           let decoded = try? JSONDecoder().decode(Fit3VendorChannelConfig.self, from: data) {
            self.vendorConfig = decoded
        } else {
            self.vendorConfig = Fit3VendorChannelConfig()
        }
        super.init()
        if initializeCentral {
            #if os(iOS)
            let options: [String: Any] = [
                CBCentralManagerOptionShowPowerAlertKey: true,
                CBCentralManagerOptionRestoreIdentifierKey: "com.fit3healthsync.ble.central"
            ]
            #else
            let options: [String: Any] = [
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
            #endif
            self.centralManager = CBCentralManager(delegate: self, queue: .main, options: options)
        }
    }

    // MARK: - Scanning & Connection Lifecycle

    public func startScanning(timeoutSeconds: TimeInterval = 20) {
        stopDemoMode()
        guard let central = centralManager else {
            connectionState = .unsupported
            return
        }
        guard central.state == .poweredOn else {
            updateStateForCentral(central.state)
            return
        }

        discoveredPeripherals.removeAll()
        connectionState = .scanning
        // Scan all peripherals so Fit3 advertising with proprietary or masked service UUIDs is always visible in inspector
        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])

        scanTimeoutTask?.cancel()
        scanTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard let self, self.connectionState.isScanning else { return }
            self.stopScanning()
        }
    }

    public func stopScanning() {
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        centralManager?.stopScan()
        if connectionState.isScanning {
            connectionState = .idle
        }
    }

    public func connect(to discovered: DiscoveredPeripheral) {
        stopDemoMode()
        stopScanning()
        guard let central = centralManager,
              let peripheral = peripheralsByID[discovered.id] else {
            connectionState = .failed("Peripheral reference no longer available. Rescan and try again.")
            return
        }
        connect(peripheral: peripheral, displayName: discovered.name, using: central)
    }

    public func reconnectToSavedDevice() {
        stopDemoMode()
        guard let central = centralManager, central.state == .poweredOn else { return }
        guard let savedID = savedPeripheralID else { return }

        let known = central.retrievePeripherals(withIdentifiers: [savedID])
        if let peripheral = known.first {
            peripheralsByID[peripheral.identifier] = peripheral
            let name = peripheral.name ?? savedPeripheralName ?? "Galaxy Fit3"
            connect(peripheral: peripheral, displayName: name, using: central)
        } else {
            startScanning()
        }
    }

    public func disconnect(forgetDevice: Bool = false) {
        reconnectTask?.cancel()
        reconnectTask = nil
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil

        if isDemoMode {
            stopDemoMode()
            if forgetDevice {
                savedPeripheralID = nil
                savedPeripheralName = nil
            }
            return
        }

        pendingDisconnectIntentional = true
        reconnectAttempt = 0
        if let peripheral = activePeripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
        }
        activePeripheral = nil
        gattServices.removeAll()
        connectedDeviceInfo.removeAll()
        lastSignalRSSI = nil
        connectionState = .idle

        if forgetDevice {
            savedPeripheralID = nil
            savedPeripheralName = nil
        }
    }

    // MARK: - GATT Inspector Actions

    public func refreshGATT() {
        guard let peripheral = activePeripheral else { return }
        peripheral.discoverServices(nil)
    }

    public func readCharacteristic(uuid: String, serviceUUID: String) {
        if isDemoMode {
            simulateDemoRead(characteristicUUID: uuid, serviceUUID: serviceUUID)
            return
        }
        guard let cbChar = findCBCharacteristic(uuid: uuid, serviceUUID: serviceUUID) else { return }
        activePeripheral?.readValue(for: cbChar)
    }

    public func setNotify(_ enabled: Bool, characteristicUUID: String, serviceUUID: String) {
        if isDemoMode {
            updateCharacteristicInTree(uuid: characteristicUUID, serviceUUID: serviceUUID) { item in
                GATTCharacteristicItem(
                    uuid: item.uuid,
                    serviceUUID: item.serviceUUID,
                    properties: item.properties,
                    canRead: item.canRead,
                    canWrite: item.canWrite,
                    canNotify: item.canNotify,
                    isNotifying: enabled,
                    lastValue: item.lastValue,
                    lastUpdated: item.lastUpdated,
                    decodedPreview: item.decodedPreview,
                    descriptors: item.descriptors
                )
            }
            return
        }
        guard let cbChar = findCBCharacteristic(uuid: characteristicUUID, serviceUUID: serviceUUID) else { return }
        activePeripheral?.setNotifyValue(enabled, for: cbChar)
    }

    public func writeValue(
        _ data: Data,
        characteristicUUID: String,
        serviceUUID: String,
        withResponse: Bool = true
    ) {
        if isDemoMode {
            let entry = RawPacketLogEntry(
                direction: .outgoingWrite,
                serviceUUID: serviceUUID,
                characteristicUUID: characteristicUUID,
                rawData: data,
                parseStatus: "Sent (Demo)"
            )
            appendPacketLog(entry)
            return
        }
        guard let peripheral = activePeripheral,
              let cbChar = findCBCharacteristic(uuid: characteristicUUID, serviceUUID: serviceUUID) else { return }
        let writeType: CBCharacteristicWriteType = withResponse ? .withResponse : .withoutResponse
        peripheral.writeValue(data, for: cbChar, type: writeType)
        appendPacketLog(
            RawPacketLogEntry(
                direction: .outgoingWrite,
                serviceUUID: serviceUUID,
                characteristicUUID: characteristicUUID,
                rawData: data,
                parseStatus: withResponse ? "Write w/ Response" : "Write w/o Response"
            )
        )
    }

    public func pinCharacteristicAsVendorTelemetry(_ uuid: String) {
        let normalized = uuid.uppercased()
        if !vendorConfig.customNotifyUUIDs.contains(where: { $0.uppercased() == normalized }) {
            vendorConfig.customNotifyUUIDs.append(normalized)
        }
    }

    public func unpinCharacteristicAsVendorTelemetry(_ uuid: String) {
        let normalized = uuid.uppercased()
        vendorConfig.customNotifyUUIDs.removeAll { $0.uppercased() == normalized }
    }

    public func clearPacketLogs() {
        packetLogs.removeAll()
    }

    /// Tests decoding an arbitrary hex payload in the GATT Inspector without writing to hardware.
    public func testDecodePayload(_ data: Data, serviceUUID: String, characteristicUUID: String) -> TelemetryRouteOutcome {
        let context = TelemetryPacketContext(
            serviceUUID: serviceUUID,
            characteristicUUID: characteristicUUID,
            receivedAt: Date(),
            vendorConfig: vendorConfig
        )
        return router.route(data: data, context: context)
    }

    // MARK: - Demo Galaxy Fit3 Mode (Simulator / Testing)

    public func startDemoFit3() -> [ParsedTelemetryEvent] {
        disconnect(forgetDevice: false)
        isDemoMode = true
        let deviceName = "Galaxy Fit3 (Demo)"
        connectionState = .connected(deviceName: deviceName)
        lastSignalRSSI = -52
        connectedDeviceInfo = [
            "Manufacturer": "Samsung Electronics",
            "Model": "SM-R390 (Galaxy Fit3)",
            "Firmware": "R390XXU1AXB4"
        ]
        gattServices = BLEMockDevice.buildDemoGATTServices()

        let seedEvents = BLEMockDevice.generateSevenDayBaselineEvents()
        for event in seedEvents.prefix(5) {
            let sampleData: Data
            let charUUID: String
            switch event {
            case .heartRate(let hr):
                sampleData = Fit3PacketBuilder.standardHeartRatePacket(bpm: UInt8(clamping: hr.bpm))
                charUUID = Fit3UUIDs.heartRateMeasurement
            case .bloodOxygen(let spo2):
                sampleData = Fit3PacketBuilder.bloodOxygenPayload(timestamp: spo2.timestamp, percentage: spo2.percentage)
                charUUID = Fit3UUIDs.fit3TelemetryNotifyUUID
            default:
                sampleData = Fit3PacketBuilder.heartRatePayload(timestamp: Date(), bpm: 72, restingBPM: 58)
                charUUID = Fit3UUIDs.fit3TelemetryNotifyUUID
            }
            processIncomingData(sampleData, serviceUUID: Fit3UUIDs.fit3TelemetryServiceUUID, characteristicUUID: charUUID, direction: .incomingNotify)
        }

        demoStreamTask?.cancel()
        demoStreamTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard let self, self.isDemoMode else { break }
                let livePacket = BLEMockDevice.generateLiveTelemetryPacket()
                self.processIncomingData(
                    livePacket.data,
                    serviceUUID: livePacket.serviceUUID,
                    characteristicUUID: livePacket.characteristicUUID,
                    direction: .incomingNotify
                )
            }
        }
        return seedEvents
    }

    public func stopDemoMode() {
        demoStreamTask?.cancel()
        demoStreamTask = nil
        if isDemoMode {
            isDemoMode = false
            gattServices.removeAll()
            connectedDeviceInfo.removeAll()
            lastSignalRSSI = nil
            connectionState = .idle
        }
    }

    // MARK: - Private Helpers

    private func connect(peripheral: CBPeripheral, displayName: String, using central: CBCentralManager) {
        pendingDisconnectIntentional = false
        reconnectTask?.cancel()
        reconnectTask = nil
        activePeripheral = peripheral
        peripheral.delegate = self
        savedPeripheralID = peripheral.identifier
        savedPeripheralName = displayName
        connectionState = .connecting(deviceName: displayName)
        central.connect(peripheral, options: [
            CBConnectPeripheralOptionNotifyOnConnectionKey: true,
            CBConnectPeripheralOptionNotifyOnDisconnectionKey: true
        ])
    }

    private func scheduleReconnect(for peripheral: CBPeripheral) {
        guard autoReconnectEnabled, !pendingDisconnectIntentional else {
            connectionState = .idle
            return
        }
        guard reconnectAttempt < maxReconnectAttempts else {
            connectionState = .failed("Unable to reconnect after \(maxReconnectAttempts) attempts.")
            return
        }

        reconnectAttempt += 1
        let attempt = reconnectAttempt
        let name = peripheral.name ?? savedPeripheralName ?? "Galaxy Fit3"
        connectionState = .reconnecting(deviceName: name, attempt: attempt)

        let delaySeconds = min(16.0, pow(2.0, Double(attempt - 1)) * 1.5)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled, let self, let central = self.centralManager, central.state == .poweredOn else { return }
            self.connect(peripheral: peripheral, displayName: name, using: central)
        }
    }

    private func updateStateForCentral(_ state: CBManagerState) {
        switch state {
        case .unknown, .resetting:
            connectionState = .unknown
        case .unsupported:
            connectionState = .unsupported
        case .unauthorized:
            connectionState = .unauthorized
        case .poweredOff:
            connectionState = .poweredOff
        case .poweredOn:
            if !connectionState.isConnected && !connectionState.isBusy {
                connectionState = .idle
            }
        @unknown default:
            connectionState = .unknown
        }
    }

    private func processIncomingData(
        _ data: Data,
        serviceUUID: String,
        characteristicUUID: String,
        direction: PacketDirection
    ) {
        let now = Date()
        let context = TelemetryPacketContext(
            serviceUUID: serviceUUID,
            characteristicUUID: characteristicUUID,
            receivedAt: now,
            vendorConfig: vendorConfig
        )
        let outcome = router.route(data: data, context: context)

        let status: String
        let summary: String?
        switch outcome {
        case .decoded(let decoderName, let event):
            status = "Decoded (\(decoderName))"
            summary = event.summaryDescription
            onParsedEvents?(event.flattened)
        case .unhandled(let reason):
            status = "Raw (\(reason))"
            summary = nil
        case .failed(let decoderName, let error):
            status = "Parse Error (\(decoderName)): \(error)"
            summary = nil
        }

        // Update Device Information strings if applicable
        if serviceUUID.uppercased() == Fit3UUIDs.deviceInformationService,
           let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters),
           !str.isEmpty {
            let key = Fit3UUIDs.knownName(for: characteristicUUID) ?? characteristicUUID
            connectedDeviceInfo[key] = str
        }

        let logEntry = RawPacketLogEntry(
            timestamp: now,
            direction: direction,
            serviceUUID: serviceUUID,
            characteristicUUID: characteristicUUID,
            rawData: data,
            parseStatus: status,
            decodedSummary: summary
        )
        appendPacketLog(logEntry)

        updateCharacteristicInTree(uuid: characteristicUUID, serviceUUID: serviceUUID) { item in
            GATTCharacteristicItem(
                uuid: item.uuid,
                serviceUUID: item.serviceUUID,
                properties: item.properties,
                canRead: item.canRead,
                canWrite: item.canWrite,
                canNotify: item.canNotify,
                isNotifying: item.isNotifying,
                lastValue: data,
                lastUpdated: now,
                decodedPreview: summary ?? logEntry.asciiPreview,
                descriptors: item.descriptors
            )
        }
    }

    private func simulateDemoRead(characteristicUUID: String, serviceUUID: String) {
        let data: Data
        switch characteristicUUID.uppercased() {
        case Fit3UUIDs.batteryLevel:
            data = Data([84])
        case Fit3UUIDs.heartRateMeasurement:
            data = Fit3PacketBuilder.standardHeartRatePacket(bpm: 71, rrIntervalMS: 845)
        case Fit3UUIDs.manufacturerName:
            data = Data("Samsung Electronics".utf8)
        case Fit3UUIDs.modelNumber:
            data = Data("SM-R390".utf8)
        default:
            data = Fit3PacketBuilder.bloodOxygenPayload(timestamp: Date(), percentage: 98.2, pulseRate: 70)
        }
        processIncomingData(data, serviceUUID: serviceUUID, characteristicUUID: characteristicUUID, direction: .incomingRead)
    }

    private func appendPacketLog(_ entry: RawPacketLogEntry) {
        packetLogs.insert(entry, at: 0)
        if packetLogs.count > maxPacketLogs {
            packetLogs.removeLast(packetLogs.count - maxPacketLogs)
        }
    }

    private func findCBCharacteristic(uuid: String, serviceUUID: String) -> CBCharacteristic? {
        guard let services = activePeripheral?.services else { return nil }
        for service in services where service.uuid.uuidString.uppercased() == serviceUUID.uppercased() {
            if let match = service.characteristics?.first(where: { $0.uuid.uuidString.uppercased() == uuid.uppercased() }) {
                return match
            }
        }
        return nil
    }

    private func updateCharacteristicInTree(
        uuid: String,
        serviceUUID: String,
        transform: (GATTCharacteristicItem) -> GATTCharacteristicItem
    ) {
        gattServices = gattServices.map { service in
            guard service.uuid.uppercased() == serviceUUID.uppercased() else { return service }
            let updatedChars = service.characteristics.map { char in
                char.uuid.uppercased() == uuid.uppercased() ? transform(char) : char
            }
            return GATTServiceItem(uuid: service.uuid, isPrimary: service.isPrimary, characteristics: updatedChars)
        }
    }

    private func rebuildGATTSnapshot(from peripheral: CBPeripheral) {
        let services = peripheral.services ?? []
        let existingMap: [String: GATTCharacteristicItem] = Dictionary(
            uniqueKeysWithValues: gattServices.flatMap(\.characteristics).map { ($0.id, $0) }
        )

        gattServices = services.map { service in
            let sUUID = service.uuid.uuidString.uppercased()
            let chars: [GATTCharacteristicItem] = (service.characteristics ?? []).map { cbChar in
                let cUUID = cbChar.uuid.uuidString.uppercased()
                let id = "\(sUUID)::\(cUUID)"
                let prev = existingMap[id]
                let props = describeProperties(cbChar.properties)
                let descriptors = (cbChar.descriptors ?? []).map {
                    GATTDescriptorItem(uuid: $0.uuid.uuidString.uppercased(), valueDescription: ($0.value as? CustomStringConvertible)?.description)
                }
                return GATTCharacteristicItem(
                    uuid: cUUID,
                    serviceUUID: sUUID,
                    properties: props,
                    canRead: cbChar.properties.contains(.read),
                    canWrite: cbChar.properties.contains(.write) || cbChar.properties.contains(.writeWithoutResponse),
                    canNotify: cbChar.properties.contains(.notify) || cbChar.properties.contains(.indicate),
                    isNotifying: cbChar.isNotifying,
                    lastValue: cbChar.value ?? prev?.lastValue,
                    lastUpdated: prev?.lastUpdated,
                    decodedPreview: prev?.decodedPreview,
                    descriptors: descriptors
                )
            }
            return GATTServiceItem(uuid: sUUID, isPrimary: service.isPrimary, characteristics: chars)
        }
    }

    private func describeProperties(_ props: CBCharacteristicProperties) -> [String] {
        var result: [String] = []
        if props.contains(.read) { result.append("Read") }
        if props.contains(.write) { result.append("Write") }
        if props.contains(.writeWithoutResponse) { result.append("WriteNoResp") }
        if props.contains(.notify) { result.append("Notify") }
        if props.contains(.indicate) { result.append("Indicate") }
        if props.contains(.broadcast) { result.append("Broadcast") }
        return result
    }

    private func saveVendorConfig() {
        if let data = try? JSONEncoder().encode(vendorConfig) {
            UserDefaults.standard.set(data, forKey: Keys.vendorConfig)
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BLEManager: CBCentralManagerDelegate {
    nonisolated public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor [weak self] in
            self?.updateStateForCentral(state)
        }
    }

    nonisolated public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let id = peripheral.identifier
        let advertisedName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "Unknown BLE Device"
        let serviceUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map {
            $0.uuidString.uppercased()
        } ?? []
        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let mfgHex = mfgData?.hexFormatted
        let rssiValue = RSSI.intValue
        let isFit3 = DiscoveredPeripheral.detectLikelyFit3(
            name: advertisedName,
            advertisedUUIDs: serviceUUIDs,
            manufacturerData: mfgData
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.peripheralsByID[id] = peripheral
            let item = DiscoveredPeripheral(
                id: id,
                name: advertisedName,
                rssi: rssiValue,
                advertisedServiceUUIDs: serviceUUIDs,
                manufacturerDataHex: mfgHex,
                isLikelyFit3: isFit3,
                lastSeen: Date()
            )
            if let idx = self.discoveredPeripherals.firstIndex(where: { $0.id == id }) {
                self.discoveredPeripherals[idx] = item
            } else {
                self.discoveredPeripherals.append(item)
            }
            self.discoveredPeripherals.sort { lhs, rhs in
                if lhs.isLikelyFit3 != rhs.isLikelyFit3 {
                    return lhs.isLikelyFit3 && !rhs.isLikelyFit3
                }
                return lhs.rssi > rhs.rssi
            }
        }
    }

    nonisolated public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let name = peripheral.name ?? "Galaxy Fit3"
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.reconnectAttempt = 0
            self.connectionState = .discoveringServices(deviceName: name)
            peripheral.readRSSI()
            peripheral.discoverServices(nil)
        }
    }

    nonisolated public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let message = error?.localizedDescription ?? "Failed to connect."
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.connectionState = .failed(message)
            self.scheduleReconnect(for: peripheral)
        }
    }

    nonisolated public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.pendingDisconnectIntentional {
                self.connectionState = .idle
                return
            }
            if error != nil {
                self.scheduleReconnect(for: peripheral)
            } else {
                self.connectionState = .idle
            }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BLEManager: CBPeripheralDelegate {
    nonisolated public func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        let value = RSSI.intValue
        Task { @MainActor [weak self] in
            self?.lastSignalRSSI = value
        }
    }

    nonisolated public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let name = peripheral.name ?? "Galaxy Fit3"
        let services = peripheral.services ?? []
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let error {
                self.connectionState = .failed("Service discovery failed: \(error.localizedDescription)")
                return
            }
            self.connectionState = .pairing(deviceName: name)
            self.rebuildGATTSnapshot(from: peripheral)
            for service in services {
                peripheral.discoverCharacteristics(nil, for: service)
            }
            if services.isEmpty {
                self.connectionState = .connected(deviceName: name)
            }
        }
    }

    nonisolated public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let name = peripheral.name ?? "Galaxy Fit3"
        let chars = service.characteristics ?? []
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.rebuildGATTSnapshot(from: peripheral)
            for cbChar in chars {
                peripheral.discoverDescriptors(for: cbChar)
                let uuid = cbChar.uuid.uuidString.uppercased()
                let shouldSubscribe = Fit3UUIDs.autoSubscribeCharacteristicUUIDs.contains(uuid)
                    || self.vendorConfig.isVendorTelemetryCharacteristic(uuid)
                if shouldSubscribe && (cbChar.properties.contains(.notify) || cbChar.properties.contains(.indicate)) {
                    peripheral.setNotifyValue(true, for: cbChar)
                }
                if cbChar.properties.contains(.read) && (
                    uuid == Fit3UUIDs.batteryLevel
                    || uuid == Fit3UUIDs.manufacturerName
                    || uuid == Fit3UUIDs.modelNumber
                    || uuid == Fit3UUIDs.firmwareRevision
                ) {
                    peripheral.readValue(for: cbChar)
                }
            }
            self.connectionState = .connected(deviceName: name)
        }
    }

    nonisolated public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverDescriptorsFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            self?.rebuildGATTSnapshot(from: peripheral)
        }
    }

    nonisolated public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            self?.rebuildGATTSnapshot(from: peripheral)
        }
    }

    nonisolated public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let data = characteristic.value else { return }
        let sUUID = characteristic.service?.uuid.uuidString.uppercased() ?? "UNKNOWN"
        let cUUID = characteristic.uuid.uuidString.uppercased()
        let direction: PacketDirection = characteristic.isNotifying ? .incomingNotify : .incomingRead
        Task { @MainActor [weak self] in
            self?.processIncomingData(data, serviceUUID: sUUID, characteristicUUID: cUUID, direction: direction)
        }
    }
}
