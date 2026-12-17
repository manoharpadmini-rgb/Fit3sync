import SwiftUI

public struct GATTInspectorView: View {
    @Bindable public var bleManager: BLEManager

    @State private var inspectorMode: InspectorPane = .services
    @State private var writeTarget: GATTCharacteristicItem?
    @State private var hexInput: String = "AA 55 01 02 09 00"
    @State private var testDecodeServiceUUID: String = Fit3UUIDs.fit3TelemetryServiceUUID
    @State private var testDecodeCharUUID: String = Fit3UUIDs.fit3TelemetryNotifyUUID
    @State private var testDecodeHex: String = ""
    @State private var testDecodeResult: String?
    @State private var showTestDecoderSheet: Bool = false

    public enum InspectorPane: String, CaseIterable, Identifiable {
        case services = "GATT Tree"
        case packets = "Packet Stream"

        public var id: String { rawValue }
    }

    public init(bleManager: BLEManager) {
        self.bleManager = bleManager
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Inspector Mode", selection: $inspectorMode) {
                    ForEach(InspectorPane.allCases) { pane in
                        Text(pane.rawValue).tag(pane)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    showTestDecoderSheet = true
                } label: {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .padding(8)
                        .background(SamsungHealthTheme.cardBackground, in: Circle())
                }
                .help("Test Hex Decoder")
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            if inspectorMode == .services {
                gattServicesList
            } else {
                packetLogStream
            }
        }
        .sheet(item: $writeTarget) { target in
            writePayloadSheet(for: target)
        }
        .sheet(isPresented: $showTestDecoderSheet) {
            testDecoderSheet
        }
    }

    private var gattServicesList: some View {
        ScrollView {
            VStack(spacing: 12) {
                if bleManager.gattServices.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "cpu")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No GATT services discovered yet.")
                            .font(.subheadline.weight(.semibold))
                        Text("Connect to your Galaxy Fit3 (or start Demo Fit3) to inspect raw services, characteristics, and telemetry payloads.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .samsungCard()
                } else {
                    HStack {
                        Text("\(bleManager.gattServices.count) Services")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Refresh GATT") {
                            bleManager.refreshGATT()
                        }
                        .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 4)

                    ForEach(bleManager.gattServices) { service in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(service.displayName)
                                        .font(.subheadline.weight(.bold))
                                    Text(service.uuid)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(service.characteristics.count) chars")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }

                            Divider()

                            ForEach(service.characteristics) { char in
                                characteristicRow(char)
                                if char.id != service.characteristics.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .samsungCard(padding: 14)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func characteristicRow(_ char: GATTCharacteristicItem) -> some View {
        let isPinnedVendor = bleManager.vendorConfig.isVendorTelemetryCharacteristic(char.uuid)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(char.displayName)
                        .font(.caption.weight(.bold))
                    Text(char.uuid)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(char.properties, id: \.self) { prop in
                        Text(prop)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(SamsungHealthTheme.subtleFill, in: Capsule())
                    }
                }
            }

            if let value = char.lastValue {
                VStack(alignment: .leading, spacing: 3) {
                    Text("HEX: \(value.hexFormatted)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.primary)
                    if let preview = char.decodedPreview {
                        Text("Decoded: \(preview)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(SamsungHealthTheme.emerald)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SamsungHealthTheme.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 8) {
                if char.canRead {
                    Button("Read") {
                        bleManager.readCharacteristic(uuid: char.uuid, serviceUUID: char.serviceUUID)
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                }

                if char.canNotify {
                    Button(char.isNotifying ? "Unsubscribe" : "Subscribe") {
                        bleManager.setNotify(!char.isNotifying, characteristicUUID: char.uuid, serviceUUID: char.serviceUUID)
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(char.isNotifying ? SamsungHealthTheme.amber : SamsungHealthTheme.emerald)
                }

                if char.canWrite {
                    Button("Write Hex") {
                        writeTarget = char
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button {
                    if isPinnedVendor {
                        bleManager.unpinCharacteristicAsVendorTelemetry(char.uuid)
                    } else {
                        bleManager.pinCharacteristicAsVendorTelemetry(char.uuid)
                    }
                } label: {
                    Label(isPinnedVendor ? "Fit3 Map" : "Map Fit3", systemImage: isPinnedVendor ? "pin.fill" : "pin")
                        .font(.caption2.weight(.semibold))
                }
                .tint(isPinnedVendor ? SamsungHealthTheme.indigo : .secondary)
            }
        }
    }

    private var packetLogStream: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Text("\(bleManager.packetLogs.count) Packets Captured")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear Log") {
                        bleManager.clearPacketLogs()
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 4)

                if bleManager.packetLogs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No raw GATT packets logged yet. Subscribe to a characteristic or start Demo Fit3.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .samsungCard()
                } else {
                    ForEach(bleManager.packetLogs) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(entry.direction.rawValue)
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(directionColor(entry.direction).opacity(0.18), in: Capsule())
                                    .foregroundStyle(directionColor(entry.direction))

                                Text(Fit3UUIDs.knownName(for: entry.characteristicUUID) ?? entry.characteristicUUID)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)

                                Spacer()

                                Text(entry.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text(entry.hexString)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)

                            HStack {
                                Text("ASCII: \(entry.asciiPreview)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(entry.rawData.count) B")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text(entry.decodedSummary ?? entry.parseStatus)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(entry.decodedSummary != nil ? SamsungHealthTheme.emerald : .secondary)
                        }
                        .samsungCard(padding: 12)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func writePayloadSheet(for target: GATTCharacteristicItem) -> some View {
        NavigationStack {
            Form {
                Section("Target Characteristic") {
                    Text(target.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text(target.uuid)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Section("Hex Payload") {
                    TextField("e.g. AA 55 01 07 05 00 ...", text: $hexInput, axis: .vertical)
                        .font(.body.monospaced())
                    Button("Send Write with Response") {
                        if let data = Data.fromHexString(hexInput) {
                            bleManager.writeValue(data, characteristicUUID: target.uuid, serviceUUID: target.serviceUUID, withResponse: true)
                            writeTarget = nil
                        }
                    }
                    .disabled(Data.fromHexString(hexInput) == nil)
                }
            }
            .navigationTitle("Write GATT Value")
            .inlineNavigationTitleIfSupported()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { writeTarget = nil }
                }
            }
        }
    }

    private var testDecoderSheet: some View {
        NavigationStack {
            Form {
                Section("Characteristic Context") {
                    TextField("Service UUID", text: $testDecodeServiceUUID)
                        .font(.caption.monospaced())
                    TextField("Characteristic UUID", text: $testDecodeCharUUID)
                        .font(.caption.monospaced())
                }

                Section("Hex Payload") {
                    TextField("Paste Fit3 hex bytes", text: $testDecodeHex, axis: .vertical)
                        .font(.caption.monospaced())
                    Button("Load Sample Fit3 HR Packet") {
                        let sample = Fit3PacketBuilder.heartRatePayload(timestamp: Date(), bpm: 74, restingBPM: 59)
                        testDecodeHex = sample.hexFormatted
                    }
                    Button("Decode Payload") {
                        guard let data = Data.fromHexString(testDecodeHex) else {
                            testDecodeResult = "Invalid hex string."
                            return
                        }
                        let outcome = bleManager.testDecodePayload(
                            data,
                            serviceUUID: testDecodeServiceUUID,
                            characteristicUUID: testDecodeCharUUID
                        )
                        switch outcome {
                        case .decoded(let name, let event):
                            testDecodeResult = "[\(name)] \(event.summaryDescription)"
                        case .unhandled(let reason):
                            testDecodeResult = "Unhandled: \(reason)"
                        case .failed(let name, let err):
                            testDecodeResult = "[\(name)] Error: \(err)"
                        }
                    }
                }

                if let result = testDecodeResult {
                    Section("Result") {
                        Text(result)
                            .font(.subheadline)
                    }
                }
            }
            .navigationTitle("Test Packet Decoder")
            .inlineNavigationTitleIfSupported()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showTestDecoderSheet = false }
                }
            }
        }
    }

    private func directionColor(_ direction: PacketDirection) -> Color {
        switch direction {
        case .incomingNotify: return SamsungHealthTheme.emerald
        case .incomingRead: return SamsungHealthTheme.cobalt
        case .outgoingWrite: return SamsungHealthTheme.amber
        }
    }
}
