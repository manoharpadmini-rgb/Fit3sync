import SwiftUI

public struct DashboardView: View {
    @Bindable public var appState: AppState
    public var onOpenDeviceTab: () -> Void

    public init(appState: AppState, onOpenDeviceTab: @escaping () -> Void) {
        self.appState = appState
        self.onOpenDeviceTab = onOpenDeviceTab
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    connectionAndSyncHeader
                    DailyRingsCard(summary: appState.todaySummary)
                    metricSummaryGrid
                    MetricTrendsCard(
                        weeklySummaries: appState.weeklySummaries,
                        todayHeartRates: appState.todayHeartRateSamples,
                        recentSpO2: appState.recentSpO2Samples,
                        latestSleep: appState.latestSleepSession
                    )
                    WorkoutListView(workouts: appState.recentWorkouts)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(SamsungHealthTheme.screenBackground)
            .navigationTitle("Fit3 Health")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await appState.manualSyncToHealthKit() }
                    } label: {
                        if appState.healthKitSync.isSyncing {
                            ProgressView()
                        } else {
                            Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(appState.healthKitSync.isSyncing)
                }
            }
        }
    }

    private var connectionAndSyncHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button(action: onOpenDeviceTab) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(connectionStatusColor)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(appState.bleManager.connectionState.statusTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let battery = appState.todaySummary.batteryLevel {
                                Text("Battery \(battery)% • Tap to manage")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Tap to scan or inspect GATT")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if !appState.bleManager.connectionState.isConnected {
                    Button("Demo Fit3") {
                        appState.startDemoMode()
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(SamsungHealthTheme.emerald.opacity(0.16), in: Capsule())
                    .foregroundStyle(SamsungHealthTheme.emerald)
                }
            }

            Divider()

            HStack {
                Toggle(isOn: $appState.autoSyncEnabled) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.text.square.fill")
                            .foregroundStyle(SamsungHealthTheme.coral)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Auto-sync to Apple Health")
                                .font(.caption.weight(.semibold))
                            Text(syncSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .tint(SamsungHealthTheme.emerald)

                Button {
                    Task { await appState.manualSyncToHealthKit() }
                } label: {
                    Text(appState.healthKitSync.isSyncing ? "Syncing..." : "Sync Now")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(SamsungHealthTheme.emerald, in: Capsule())
                        .foregroundStyle(.white)
                }
                .disabled(appState.healthKitSync.isSyncing)
            }
        }
        .samsungCard(padding: 14)
    }

    private var metricSummaryGrid: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            MetricSummaryTile(
                title: "Steps",
                icon: "figure.walk",
                accent: SamsungHealthTheme.emerald,
                primaryValue: appState.todaySummary.totalSteps.formatted(),
                unit: "steps",
                subtitle: "\(Int(min(100, Double(appState.todaySummary.totalSteps) / Double(max(1, appState.todaySummary.stepGoal)) * 100)))% of goal",
                progress: Double(appState.todaySummary.totalSteps) / Double(max(1, appState.todaySummary.stepGoal))
            )

            MetricSummaryTile(
                title: "Heart Rate",
                icon: "heart.fill",
                accent: SamsungHealthTheme.coral,
                primaryValue: appState.todaySummary.latestHeartRate.map(String.init) ?? "--",
                unit: "bpm",
                subtitle: heartRateSubtitle
            )

            MetricSummaryTile(
                title: "Sleep",
                icon: "moon.zzz.fill",
                accent: SamsungHealthTheme.indigo,
                primaryValue: formattedSleepDuration(appState.todaySummary.sleepMinutes),
                unit: "",
                subtitle: sleepSubtitle
            )

            MetricSummaryTile(
                title: "Calories",
                icon: "flame.fill",
                accent: SamsungHealthTheme.amber,
                primaryValue: "\(Int(appState.todaySummary.activeCalories.rounded()))",
                unit: "kcal",
                subtitle: "Goal \(Int(appState.todaySummary.calorieGoal)) kcal",
                progress: appState.todaySummary.activeCalories / max(1, appState.todaySummary.calorieGoal)
            )

            MetricSummaryTile(
                title: "Blood Oxygen",
                icon: "lungs.fill",
                accent: SamsungHealthTheme.cyan,
                primaryValue: appState.todaySummary.latestSpO2.map { String(format: "%.1f", $0) } ?? "--",
                unit: "%",
                subtitle: appState.todaySummary.latestSpO2 == nil ? "Awaiting SpO2 packet" : "Spot check normal"
            )

            MetricSummaryTile(
                title: "Workouts",
                icon: "figure.run",
                accent: SamsungHealthTheme.cobalt,
                primaryValue: "\(appState.todaySummary.workouts.count)",
                unit: "today",
                subtitle: workoutSubtitle
            )
        }
    }

    private var connectionStatusColor: Color {
        let state = appState.bleManager.connectionState
        if state.isConnected { return SamsungHealthTheme.emerald }
        if state.isBusy { return SamsungHealthTheme.amber }
        if case .failed = state { return SamsungHealthTheme.coral }
        return .secondary
    }

    private var syncSubtitle: String {
        if let report = appState.healthKitSync.lastSyncReport {
            return report.summaryText
        }
        if let last = appState.syncLedgerSummary.lastSyncedAt {
            return "Last synced \(last.formatted(date: .omitted, time: .shortened))"
        }
        return "Every \(appState.autoSyncIntervalMinutes) min + on packet ingest"
    }

    private var heartRateSubtitle: String {
        if let minHR = appState.todaySummary.minHeartRate,
           let maxHR = appState.todaySummary.maxHeartRate {
            return "Range \(minHR)–\(maxHR) • Rest \(appState.todaySummary.restingHeartRate ?? minHR)"
        }
        return "No HR samples today"
    }

    private var sleepSubtitle: String {
        if let score = appState.todaySummary.sleepScore {
            return "Sleep score \(score) • Deep \(Int(appState.todaySummary.deepSleepMinutes))m"
        }
        if appState.todaySummary.sleepMinutes > 0 {
            return "Deep \(Int(appState.todaySummary.deepSleepMinutes))m • REM \(Int(appState.todaySummary.remSleepMinutes))m"
        }
        return "No sleep recorded"
    }

    private var workoutSubtitle: String {
        let totalMin = Int(appState.todaySummary.workouts.reduce(0) { $0 + $1.durationSeconds } / 60)
        return totalMin > 0 ? "\(totalMin) min total today" : "Tap Device to sync"
    }

    private func formattedSleepDuration(_ minutes: Double) -> String {
        guard minutes > 0 else { return "--" }
        let hrs = Int(minutes) / 60
        let mins = Int(minutes) % 60
        return "\(hrs)h \(mins)m"
    }
}

private struct MetricSummaryTile: View {
    let title: String
    let icon: String
    let accent: Color
    let primaryValue: String
    let unit: String
    let subtitle: String
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(primaryValue)
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            if let progress {
                ProgressView(value: min(1.0, max(0.0, progress)))
                    .tint(accent)
            }

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .samsungCard(padding: 14)
    }
}
