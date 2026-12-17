import Foundation
import Observation

@MainActor
@Observable
public final class AppState {
    public let bleManager: BLEManager
    public let dataStore: HealthDataStore
    public let healthKitSync: HealthKitSyncService

    public var autoSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoSyncEnabled, forKey: Keys.autoSyncEnabled)
            rescheduleAutoSync()
        }
    }

    public var autoSyncIntervalMinutes: Int {
        didSet {
            UserDefaults.standard.set(autoSyncIntervalMinutes, forKey: Keys.autoSyncIntervalMinutes)
            rescheduleAutoSync()
        }
    }

    public private(set) var todaySummary: DailyHealthSummary = DailyHealthSummary(date: Date())
    public private(set) var weeklySummaries: [DailyHealthSummary] = []
    public private(set) var todayHeartRateSamples: [HeartRateSample] = []
    public private(set) var latestSleepSession: SleepSession?
    public private(set) var recentWorkouts: [WorkoutRecord] = []
    public private(set) var recentSpO2Samples: [BloodOxygenSample] = []
    public private(set) var syncLedgerSummary: SyncLedgerSummary = SyncLedgerSummary()
    public private(set) var lastDataIngestedAt: Date?

    private var autoSyncTask: Task<Void, Never>?
    private var pendingAutoSyncDebounce: Task<Void, Never>?

    private enum Keys {
        static let autoSyncEnabled = "fit3.autoSyncEnabled"
        static let autoSyncIntervalMinutes = "fit3.autoSyncIntervalMinutes"
    }

    public init(
        bleManager: BLEManager? = nil,
        dataStore: HealthDataStore? = nil,
        healthKitSync: HealthKitSyncService? = nil
    ) {
        let resolvedBLE = bleManager ?? BLEManager()
        let resolvedStore: HealthDataStore
        if let dataStore {
            resolvedStore = dataStore
        } else if let created = try? HealthDataStore(inMemory: false) {
            resolvedStore = created
        } else {
            // Fallback to in-memory store if container initialization fails in restricted environments
            resolvedStore = try! HealthDataStore(inMemory: true)
        }
        let resolvedHK = healthKitSync ?? HealthKitSyncService()

        self.bleManager = resolvedBLE
        self.dataStore = resolvedStore
        self.healthKitSync = resolvedHK
        self.autoSyncEnabled = UserDefaults.standard.object(forKey: Keys.autoSyncEnabled) as? Bool ?? true
        let savedInterval = UserDefaults.standard.integer(forKey: Keys.autoSyncIntervalMinutes)
        self.autoSyncIntervalMinutes = savedInterval > 0 ? savedInterval : 15

        wireCallbacks()
        reloadDashboardData()
        rescheduleAutoSync()
    }

    private func wireCallbacks() {
        bleManager.onParsedEvents = { [weak self] events in
            guard let self else { return }
            self.ingestEvents(events)
        }
    }

    public func ingestEvents(_ events: [ParsedTelemetryEvent]) {
        guard !events.isEmpty else { return }
        _ = try? dataStore.ingest(events)
        lastDataIngestedAt = Date()
        reloadDashboardData()

        if autoSyncEnabled && !bleManager.isDemoMode {
            scheduleDebouncedAutoSync()
        }
    }

    public func reloadDashboardData(now: Date = Date()) {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: now)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        todaySummary = dataStore.dailySummary(for: now, calendar: cal)
        weeklySummaries = dataStore.weeklySummaries(endingOn: now, days: 7, calendar: cal)
        todayHeartRateSamples = dataStore.fetchHeartRateSamples(from: dayStart, to: dayEnd)
        latestSleepSession = dataStore.fetchSleepSessions().last
        recentWorkouts = Array(dataStore.fetchWorkouts().prefix(10))
        recentSpO2Samples = Array(dataStore.fetchBloodOxygenSamples().suffix(14))
        syncLedgerSummary = dataStore.syncWatermarkStore.summary()
    }

    public func startDemoMode() {
        let seedEvents = bleManager.startDemoFit3()
        ingestEvents(seedEvents)
    }

    public func manualSyncToHealthKit() async {
        _ = await healthKitSync.syncAllPending(from: dataStore)
        reloadDashboardData()
    }

    public func clearLocalData() {
        try? dataStore.clearAllHealthData()
        reloadDashboardData()
    }

    private func scheduleDebouncedAutoSync() {
        pendingAutoSyncDebounce?.cancel()
        pendingAutoSyncDebounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.autoSyncEnabled else { return }
            await self.manualSyncToHealthKit()
        }
    }

    private func rescheduleAutoSync() {
        autoSyncTask?.cancel()
        guard autoSyncEnabled else { return }
        let minutes = max(1, autoSyncIntervalMinutes)
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled, let self, self.autoSyncEnabled else { break }
                if self.bleManager.connectionState.isConnected {
                    await self.manualSyncToHealthKit()
                }
            }
        }
    }
}
