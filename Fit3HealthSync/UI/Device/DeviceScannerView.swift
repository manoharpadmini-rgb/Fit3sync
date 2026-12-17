import SwiftUI

public struct DeviceScannerView: View {
    @Bindable public var appState: AppState
    @State private var selectedSection: DeviceTabSection = .scanner

    public enum DeviceTabSection: String, CaseIterable, Identifiable {
        case scanner = "Scanner & Link"
        case gatt = "GATT Inspector"

        public var id: String { rawValue }
    }

    public init(appState: AppState) {
        self.appState = appState
    }

    private var visiblePeripherals: [DiscoveredPeripheral] {
        let all = appState.bleManager.discoveredPeripherals
        if appState.bleManager.filterFit3Only {
            return all.filter(\.isLikelyFit3)
        }
        return all
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $selectedSection) {
                    ForEach(DeviceTabSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(SamsungHealthTheme.screenBackground)

                if selectedSection == .scanner {
                    scannerContent
                } else {
                    GATTInspectorView(bleManager: appState.bleManager)
                }
            }
            .background(SamsungHealthTheme.screenBackground)
            .navigationTitle("Galaxy Fit3 BLE")
        }
    }

    private var scannerContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                connectionStatusCard
                deviceInfoAndControlsCard
                discoveredDevicesCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var connectionStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: statusIcon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(statusColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(appState.bleManager.connectionState.statusTitle)
                        .font(.headline)
                    if let rssi = appState.bleManager.lastSignalRSSI {
                        Text("Signal RSSI: \(rssi) dBm • \(appState.bleManager.gattServices.count) GATT services")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let savedName = appState.bleManager.savedPeripheralName {
                        Text("Last paired: \(savedName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Ready to scan for Samsung Galaxy Fit3")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if appState.bleManager.connectionState.isBusy {
                    ProgressView()
                }
            }

            HStack(spacing: 10) {
                if appState.bleManager.connectionState.isConnected {
                    Button(role: .destructive) {
                        appState.bleManager.disconnect(forgetDevice: false)
                    } label: {
                        Label("Disconnect", systemImage: "xmark.circle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        selectedSection = .gatt
                    } label: {
                        Label("Inspect GATT", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SamsungHealthTheme.emerald)
                } else {
                    Button {
                        if appState.bleManager.connectionState.isScanning {
                            appState.bleManager.stopScanning()
                        } else {
                            appState.bleManager.startScanning()
                        }
                    } label: {
                        Label(
                            appState.bleManager.connectionState.isScanning ? "Stop Scan" : "Scan BLE",
                            systemImage: appState.bleManager.connectionState.isScanning ? "stop.fill" : "dot.radiowaves.left.and.right"
                        )
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SamsungHealthTheme.emerald)

                    Button {
                        appState.startDemoMode()
                    } label: {
                        Label("Demo Fit3", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .samsungCard()
    }

    private var deviceInfoAndControlsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connection Settings")
                .font(.headline)

            Toggle("Auto-reconnect on disconnect", isOn: $appState.bleManager.autoReconnectEnabled)
                .tint(SamsungHealthTheme.emerald)

            Toggle("Filter likely Galaxy Fit3 devices", isOn: $appState.bleManager.filterFit3Only)
                .tint(SamsungHealthTheme.emerald)

            if !appState.bleManager.connectedDeviceInfo.isEmpty {
                Divider()
                ForEach(appState.bleManager.connectedDeviceInfo.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                    HStack {
                        Text(key)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(value)
                            .font(.caption.weight(.medium))
                    }
                }
            }

            if appState.bleManager.savedPeripheralID != nil {
                Divider()
                HStack {
                    Button("Reconnect Saved Device") {
                        appState.bleManager.reconnectToSavedDevice()
                    }
                    .font(.caption.weight(.semibold))

                    Spacer()

                    Button("Forget Device", role: .destructive) {
                        appState.bleManager.disconnect(forgetDevice: true)
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
        .samsungCard()
    }

    private var discoveredDevicesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Nearby Peripherals")
                    .font(.headline)
                Spacer()
                Text("\(visiblePeripherals.count) found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if visiblePeripherals.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "wave.3.right.circle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(appState.bleManager.connectionState.isScanning
                         ? "Listening for BLE advertisements..."
                         : "Tap Scan BLE to discover your Galaxy Fit3, or use Demo Fit3 in Simulator.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else {
                ForEach(visiblePeripherals) { device in
                    HStack(spacing: 12) {
                        SignalBarsView(rssi: device.rssi)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(device.name)
                                    .font(.subheadline.weight(.semibold))
                                if device.isLikelyFit3 {
                                    Text("Fit3 Match")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(SamsungHealthTheme.emerald.opacity(0.16), in: Capsule())
                                        .foregroundStyle(SamsungHealthTheme.emerald)
                                }
                            }
                            Text("RSSI \(device.rssi) dBm • \(device.id.uuidString.prefix(8))…")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            if !device.advertisedServiceUUIDs.isEmpty {
                                Text("Services: \(device.advertisedServiceUUIDs.joined(separator: ", "))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if let mfg = device.manufacturerDataHex {
                                Text("Mfg: \(mfg)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Button("Connect") {
                            appState.bleManager.connect(to: device)
                        }
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderedProminent)
                        .tint(SamsungHealthTheme.emerald)
                    }
                    .padding(.vertical, 4)

                    if device.id != visiblePeripherals.last?.id {
                        Divider()
                    }
                }
            }
        }
        .samsungCard()
    }

    private var statusColor: Color {
        let state = appState.bleManager.connectionState
        if state.isConnected { return SamsungHealthTheme.emerald }
        if state.isBusy { return SamsungHealthTheme.amber }
        switch state {
        case .failed, .poweredOff, .unauthorized, .unsupported:
            return SamsungHealthTheme.coral
        default:
            return .secondary
        }
    }

    private var statusIcon: String {
        let state = appState.bleManager.connectionState
        if state.isConnected { return "checkmark.circle.fill" }
        if state.isScanning { return "dot.radiowaves.left.and.right" }
        if state.isBusy { return "arrow.triangle.2.circlepath" }
        if case .poweredOff = state { return "bolt.slash.fill" }
        if case .failed = state { return "exclamationmark.triangle.fill" }
        return "antenna.radiowaves.left.and.right.slash"
    }
}

private struct SignalBarsView: View {
    let rssi: Int

    private var activeBars: Int {
        if rssi >= -55 { return 4 }
        if rssi >= -68 { return 3 }
        if rssi >= -80 { return 2 }
        return 1
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { level in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(level <= activeBars ? SamsungHealthTheme.emerald : Color.secondary.opacity(0.25))
                    .frame(width: 4, height: CGFloat(level * 4 + 4))
            }
        }
        .frame(width: 24, height: 22)
    }
}
