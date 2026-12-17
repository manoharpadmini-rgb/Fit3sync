import SwiftUI

public struct HealthSyncView: View {
    @Bindable public var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    syncActionCard
                    permissionsCard
                    deduplicationLedgerCard
                    syncLogsCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(SamsungHealthTheme.screenBackground)
            .navigationTitle("Apple Health Sync")
            .onAppear {
                appState.healthKitSync.refreshPermissionStatuses()
            }
        }
    }

    private var syncActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("HealthKit Sync")
                        .font(.headline)
                    Text(appState.healthKitSync.lastSyncReport?.summaryText ?? "Ready to sync Fit3 telemetry")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await appState.manualSyncToHealthKit() }
                } label: {
                    if appState.healthKitSync.isSyncing {
                        ProgressView()
                            .padding(.horizontal, 14)
                    } else {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.bold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(SamsungHealthTheme.emerald)
                .disabled(appState.healthKitSync.isSyncing)
            }

            if let error = appState.healthKitSync.lastErrorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(SamsungHealthTheme.coral)
            }

            Divider()

            Toggle("Automatic background/packet sync", isOn: $appState.autoSyncEnabled)
                .tint(SamsungHealthTheme.emerald)

            if appState.autoSyncEnabled {
                Picker("Sync Interval", selection: $appState.autoSyncIntervalMinutes) {
                    Text("Every 5 min").tag(5)
                    Text("Every 15 min").tag(15)
                    Text("Every 30 min").tag(30)
                    Text("Every 60 min").tag(60)
                }
                .pickerStyle(.segmented)
            }
        }
        .samsungCard()
    }

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Apple Health Permissions")
                    .font(.headline)
                Spacer()
                Button("Request Access") {
                    Task { await appState.healthKitSync.requestPermissions() }
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.bordered)
                .tint(SamsungHealthTheme.coral)
            }

            Text("HealthKit requires explicit sharing approval for Steps, Heart Rate, Sleep Analysis, Active Energy, SpO2, and Workouts.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(appState.healthKitSync.permissionStatuses) { item in
                HStack {
                    Text(item.category.displayName)
                        .font(.subheadline)
                    Spacer()
                    Text(item.status.rawValue)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(statusColor(item.status).opacity(0.16), in: Capsule())
                        .foregroundStyle(statusColor(item.status))
                }
                if item.id != appState.healthKitSync.permissionStatuses.last?.id {
                    Divider()
                }
            }
        }
        .samsungCard()
    }

    private var deduplicationLedgerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Deduplication Ledger")
                    .font(.headline)
                Spacer()
                Text("\(appState.syncLedgerSummary.totalSyncedCount) keys")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SamsungHealthTheme.emerald)
            }

            Text("Every metric uses deterministic `HKMetadataKeySyncIdentifier` keys and local watermarks so re-syncs never create duplicate Health samples.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let last = appState.syncLedgerSummary.lastSyncedAt {
                Text("Last HealthKit write: \(last.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Clear Local Data", role: .destructive) {
                    appState.clearLocalData()
                }
                .font(.caption.weight(.semibold))
                Spacer()
            }
        }
        .samsungCard()
    }

    private var syncLogsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sync Activity Log")
                .font(.headline)

            if appState.healthKitSync.syncLogs.isEmpty {
                Text("No sync runs recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(appState.healthKitSync.syncLogs.prefix(12)) { log in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: log.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(log.isError ? SamsungHealthTheme.coral : SamsungHealthTheme.emerald)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(log.status)
                                .font(.caption)
                            Text(log.timestamp, style: .time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    if log.id != appState.healthKitSync.syncLogs.prefix(12).last?.id {
                        Divider()
                    }
                }
            }
        }
        .samsungCard()
    }

    private func statusColor(_ status: HealthPermissionState) -> Color {
        switch status {
        case .authorized: return SamsungHealthTheme.emerald
        case .notDetermined: return SamsungHealthTheme.amber
        case .denied, .unavailable: return SamsungHealthTheme.coral
        }
    }
}
