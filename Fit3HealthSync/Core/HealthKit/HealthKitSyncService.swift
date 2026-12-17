import Foundation
import HealthKit
import Observation

public enum HealthPermissionState: String, Sendable {
    case notDetermined = "Not Requested"
    case authorized = "Authorized"
    case denied = "Denied"
    case unavailable = "Unavailable"
}

public struct MetricPermissionStatus: Identifiable, Equatable, Sendable {
    public var id: MetricCategory { category }
    public let category: MetricCategory
    public let status: HealthPermissionState
}

public struct SyncBatchReport: Equatable, Sendable {
    public let timestamp: Date
    public let uploadedSteps: Int
    public let uploadedHeartRate: Int
    public let uploadedSleepSegments: Int
    public let uploadedActiveEnergy: Int
    public let uploadedBloodOxygen: Int
    public let uploadedWorkouts: Int
    public let skippedDuplicates: Int

    public var totalUploaded: Int {
        uploadedSteps + uploadedHeartRate + uploadedSleepSegments + uploadedActiveEnergy + uploadedBloodOxygen + uploadedWorkouts
    }

    public var summaryText: String {
        if totalUploaded == 0 && skippedDuplicates > 0 {
            return "Up to date (\(skippedDuplicates) duplicates skipped)"
        }
        if totalUploaded == 0 {
            return "No new samples to sync"
        }
        return "Synced \(totalUploaded) items (\(skippedDuplicates) skipped)"
    }
}

public struct SyncLogEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let status: String
    public let isError: Bool

    public init(id: UUID = UUID(), timestamp: Date = Date(), status: String, isError: Bool = false) {
        self.id = id
        self.timestamp = timestamp
        self.status = status
        self.isError = isError
    }
}

@MainActor
@Observable
public final class HealthKitSyncService {
    public private(set) var isSyncing: Bool = false
    public private(set) var lastSyncReport: SyncBatchReport?
    public private(set) var lastErrorMessage: String?
    public private(set) var permissionStatuses: [MetricPermissionStatus] = []
    public private(set) var syncLogs: [SyncLogEntry] = []

    private let healthStore: any HealthStoreProviding
    private let syncVersion: Int = 1

    public init(healthStore: any HealthStoreProviding = SystemHealthStoreProvider()) {
        self.healthStore = healthStore
        refreshPermissionStatuses()
    }

    public var isHealthDataAvailable: Bool {
        healthStore.isHealthDataAvailable
    }

    public static func shareTypes() -> Set<HKSampleType> {
        var types = Set<HKSampleType>()
        if let steps = HKQuantityType.quantityType(forIdentifier: .stepCount) { types.insert(steps) }
        if let hr = HKQuantityType.quantityType(forIdentifier: .heartRate) { types.insert(hr) }
        if let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) { types.insert(energy) }
        if let spo2 = HKQuantityType.quantityType(forIdentifier: .oxygenSaturation) { types.insert(spo2) }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        types.insert(HKObjectType.workoutType())
        return types
    }

    public static func readTypes() -> Set<HKObjectType> {
        var types = Set<HKObjectType>(shareTypes())
        if let distance = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) {
            types.insert(distance)
        }
        return types
    }

    public func requestPermissions() async {
        guard healthStore.isHealthDataAvailable else {
            lastErrorMessage = "HealthKit is unavailable on this device."
            appendLog("HealthKit unavailable on this device", isError: true)
            refreshPermissionStatuses()
            return
        }

        do {
            try await healthStore.requestAuthorization(
                toShare: Self.shareTypes(),
                read: Self.readTypes()
            )
            lastErrorMessage = nil
            appendLog("HealthKit read/write permissions updated")
        } catch {
            lastErrorMessage = error.localizedDescription
            appendLog("Permission error: \(error.localizedDescription)", isError: true)
        }
        refreshPermissionStatuses()
    }

    public func refreshPermissionStatuses() {
        guard healthStore.isHealthDataAvailable else {
            permissionStatuses = [
                MetricPermissionStatus(category: .steps, status: .unavailable),
                MetricPermissionStatus(category: .heartRate, status: .unavailable),
                MetricPermissionStatus(category: .sleep, status: .unavailable),
                MetricPermissionStatus(category: .calories, status: .unavailable),
                MetricPermissionStatus(category: .bloodOxygen, status: .unavailable),
                MetricPermissionStatus(category: .workout, status: .unavailable)
            ]
            return
        }

        func mapStatus(_ type: HKObjectType?) -> HealthPermissionState {
            guard let type else { return .unavailable }
            switch healthStore.authorizationStatus(for: type) {
            case .notDetermined: return .notDetermined
            case .sharingAuthorized: return .authorized
            case .sharingDenied: return .denied
            @unknown default: return .notDetermined
            }
        }

        permissionStatuses = [
            MetricPermissionStatus(category: .steps, status: mapStatus(HKQuantityType.quantityType(forIdentifier: .stepCount))),
            MetricPermissionStatus(category: .heartRate, status: mapStatus(HKQuantityType.quantityType(forIdentifier: .heartRate))),
            MetricPermissionStatus(category: .sleep, status: mapStatus(HKCategoryType.categoryType(forIdentifier: .sleepAnalysis))),
            MetricPermissionStatus(category: .calories, status: mapStatus(HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned))),
            MetricPermissionStatus(category: .bloodOxygen, status: mapStatus(HKQuantityType.quantityType(forIdentifier: .oxygenSaturation))),
            MetricPermissionStatus(category: .workout, status: mapStatus(HKObjectType.workoutType()))
        ]
    }

    @discardableResult
    public func syncAllPending(from dataStore: HealthDataStore) async -> SyncBatchReport {
        guard !isSyncing else {
            return lastSyncReport ?? SyncBatchReport(
                timestamp: Date(),
                uploadedSteps: 0,
                uploadedHeartRate: 0,
                uploadedSleepSegments: 0,
                uploadedActiveEnergy: 0,
                uploadedBloodOxygen: 0,
                uploadedWorkouts: 0,
                skippedDuplicates: 0
            )
        }

        guard healthStore.isHealthDataAvailable else {
            let msg = "HealthKit is not available on this platform."
            lastErrorMessage = msg
            appendLog(msg, isError: true)
            let empty = SyncBatchReport(
                timestamp: Date(),
                uploadedSteps: 0,
                uploadedHeartRate: 0,
                uploadedSleepSegments: 0,
                uploadedActiveEnergy: 0,
                uploadedBloodOxygen: 0,
                uploadedWorkouts: 0,
                skippedDuplicates: 0
            )
            lastSyncReport = empty
            return empty
        }

        isSyncing = true
        defer { isSyncing = false }

        let watermarks = dataStore.syncWatermarkStore
        var skippedDuplicates = 0
        var uploadedSteps = 0
        var uploadedHR = 0
        var uploadedSleep = 0
        var uploadedEnergy = 0
        var uploadedSpO2 = 0
        var uploadedWorkouts = 0

        do {
            // 1. Steps
            if let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount) {
                let syncedKeys = watermarks.syncedDedupeKeys(for: .steps)
                let candidates = dataStore.fetchSteps().filter { $0.stepCount > 0 }
                let localPending = candidates.filter { !syncedKeys.contains($0.dedupeKey) }
                skippedDuplicates += candidates.count - localPending.count

                if !localPending.isEmpty {
                    let remoteExisting = try await healthStore.existingSyncIdentifiers(
                        for: stepType,
                        candidates: localPending.map(\.dedupeKey)
                    )
                    let toUpload = localPending.filter { !remoteExisting.contains($0.dedupeKey) }
                    skippedDuplicates += localPending.count - toUpload.count

                    let samples = toUpload.map { record in
                        HKQuantitySample(
                            type: stepType,
                            quantity: HKQuantity(unit: .count(), doubleValue: Double(record.stepCount)),
                            start: record.periodStart,
                            end: max(record.periodStart.addingTimeInterval(1), record.periodEnd),
                            metadata: syncMetadata(identifier: record.dedupeKey)
                        )
                    }
                    try await healthStore.saveSamples(samples)
                    try watermarks.markBatchSynced(
                        localPending.map { ($0.dedupeKey, .steps, $0.dedupeKey) }
                    )
                    uploadedSteps = samples.count
                }
            }

            // 2. Heart Rate
            if let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
                let syncedKeys = watermarks.syncedDedupeKeys(for: .heartRate)
                let candidates = dataStore.fetchHeartRateSamples().filter { $0.bpm > 0 }
                let localPending = candidates.filter { !syncedKeys.contains($0.dedupeKey) }
                skippedDuplicates += candidates.count - localPending.count

                if !localPending.isEmpty {
                    let remoteExisting = try await healthStore.existingSyncIdentifiers(
                        for: hrType,
                        candidates: localPending.map(\.dedupeKey)
                    )
                    let toUpload = localPending.filter { !remoteExisting.contains($0.dedupeKey) }
                    skippedDuplicates += localPending.count - toUpload.count

                    let bpmUnit = HKUnit.count().unitDivided(by: .minute())
                    let samples = toUpload.map { sample in
                        HKQuantitySample(
                            type: hrType,
                            quantity: HKQuantity(unit: bpmUnit, doubleValue: Double(sample.bpm)),
                            start: sample.timestamp,
                            end: sample.timestamp,
                            metadata: syncMetadata(identifier: sample.dedupeKey)
                        )
                    }
                    try await healthStore.saveSamples(samples)
                    try watermarks.markBatchSynced(
                        localPending.map { ($0.dedupeKey, .heartRate, $0.dedupeKey) }
                    )
                    uploadedHR = samples.count
                }
            }

            // 3. Sleep Analysis
            if let sleepType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) {
                let syncedKeys = watermarks.syncedDedupeKeys(for: .sleep)
                let allSegments = dataStore.fetchSleepSessions().flatMap(\.segments).filter { $0.durationMinutes > 0 }
                let localPending = allSegments.filter { !syncedKeys.contains($0.dedupeKey) }
                skippedDuplicates += allSegments.count - localPending.count

                if !localPending.isEmpty {
                    let remoteExisting = try await healthStore.existingSyncIdentifiers(
                        for: sleepType,
                        candidates: localPending.map(\.dedupeKey)
                    )
                    let toUpload = localPending.filter { !remoteExisting.contains($0.dedupeKey) }
                    skippedDuplicates += localPending.count - toUpload.count

                    let samples = toUpload.map { segment in
                        HKCategorySample(
                            type: sleepType,
                            value: segment.stage.hkSleepValue.rawValue,
                            start: segment.startDate,
                            end: max(segment.startDate.addingTimeInterval(1), segment.endDate),
                            metadata: syncMetadata(identifier: segment.dedupeKey)
                        )
                    }
                    try await healthStore.saveSamples(samples)
                    try watermarks.markBatchSynced(
                        localPending.map { ($0.dedupeKey, .sleep, $0.dedupeKey) }
                    )
                    uploadedSleep = samples.count
                }
            }

            // 4. Active Energy Burned
            if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
                let syncedKeys = watermarks.syncedDedupeKeys(for: .calories)
                let candidates = dataStore.fetchCalorieRecords().filter { $0.activeKilocalories > 0 }
                let localPending = candidates.filter { !syncedKeys.contains($0.dedupeKey) }
                skippedDuplicates += candidates.count - localPending.count

                if !localPending.isEmpty {
                    let remoteExisting = try await healthStore.existingSyncIdentifiers(
                        for: energyType,
                        candidates: localPending.map(\.dedupeKey)
                    )
                    let toUpload = localPending.filter { !remoteExisting.contains($0.dedupeKey) }
                    skippedDuplicates += localPending.count - toUpload.count

                    let samples = toUpload.map { record in
                        HKQuantitySample(
                            type: energyType,
                            quantity: HKQuantity(unit: .kilocalorie(), doubleValue: record.activeKilocalories),
                            start: record.periodStart,
                            end: max(record.periodStart.addingTimeInterval(1), record.periodEnd),
                            metadata: syncMetadata(identifier: record.dedupeKey)
                        )
                    }
                    try await healthStore.saveSamples(samples)
                    try watermarks.markBatchSynced(
                        localPending.map { ($0.dedupeKey, .calories, $0.dedupeKey) }
                    )
                    uploadedEnergy = samples.count
                }
            }

            // 5. Blood Oxygen (SpO2)
            if let spo2Type = HKQuantityType.quantityType(forIdentifier: .oxygenSaturation) {
                let syncedKeys = watermarks.syncedDedupeKeys(for: .bloodOxygen)
                let candidates = dataStore.fetchBloodOxygenSamples().filter { $0.percentage > 0 }
                let localPending = candidates.filter { !syncedKeys.contains($0.dedupeKey) }
                skippedDuplicates += candidates.count - localPending.count

                if !localPending.isEmpty {
                    let remoteExisting = try await healthStore.existingSyncIdentifiers(
                        for: spo2Type,
                        candidates: localPending.map(\.dedupeKey)
                    )
                    let toUpload = localPending.filter { !remoteExisting.contains($0.dedupeKey) }
                    skippedDuplicates += localPending.count - toUpload.count

                    let samples = toUpload.map { sample in
                        HKQuantitySample(
                            type: spo2Type,
                            quantity: HKQuantity(unit: .percent(), doubleValue: sample.percentage / 100.0),
                            start: sample.timestamp,
                            end: sample.timestamp,
                            metadata: syncMetadata(identifier: sample.dedupeKey)
                        )
                    }
                    try await healthStore.saveSamples(samples)
                    try watermarks.markBatchSynced(
                        localPending.map { ($0.dedupeKey, .bloodOxygen, $0.dedupeKey) }
                    )
                    uploadedSpO2 = samples.count
                }
            }

            // 6. Workouts
            let workoutType = HKObjectType.workoutType()
            let syncedWorkoutKeys = watermarks.syncedDedupeKeys(for: .workout)
            let workoutCandidates = dataStore.fetchWorkouts()
            let localPendingWorkouts = workoutCandidates.filter { !syncedWorkoutKeys.contains($0.dedupeKey) }
            skippedDuplicates += workoutCandidates.count - localPendingWorkouts.count

            if !localPendingWorkouts.isEmpty {
                let remoteExisting = try await healthStore.existingSyncIdentifiers(
                    for: workoutType,
                    candidates: localPendingWorkouts.map(\.dedupeKey)
                )
                let toUpload = localPendingWorkouts.filter { !remoteExisting.contains($0.dedupeKey) }
                skippedDuplicates += localPendingWorkouts.count - toUpload.count

                for workout in toUpload {
                    try await healthStore.saveWorkout(workout, syncVersion: syncVersion)
                }
                try watermarks.markBatchSynced(
                    localPendingWorkouts.map { ($0.dedupeKey, .workout, $0.dedupeKey) }
                )
                uploadedWorkouts = toUpload.count
            }

            let report = SyncBatchReport(
                timestamp: Date(),
                uploadedSteps: uploadedSteps,
                uploadedHeartRate: uploadedHR,
                uploadedSleepSegments: uploadedSleep,
                uploadedActiveEnergy: uploadedEnergy,
                uploadedBloodOxygen: uploadedSpO2,
                uploadedWorkouts: uploadedWorkouts,
                skippedDuplicates: skippedDuplicates
            )
            lastSyncReport = report
            lastErrorMessage = nil
            appendLog(report.summaryText)
            refreshPermissionStatuses()
            return report
        } catch {
            lastErrorMessage = error.localizedDescription
            appendLog("Sync failed: \(error.localizedDescription)", isError: true)
            let report = SyncBatchReport(
                timestamp: Date(),
                uploadedSteps: uploadedSteps,
                uploadedHeartRate: uploadedHR,
                uploadedSleepSegments: uploadedSleep,
                uploadedActiveEnergy: uploadedEnergy,
                uploadedBloodOxygen: uploadedSpO2,
                uploadedWorkouts: uploadedWorkouts,
                skippedDuplicates: skippedDuplicates
            )
            lastSyncReport = report
            return report
        }
    }

    private func syncMetadata(identifier: String) -> [String: Any] {
        [
            HKMetadataKeySyncIdentifier: identifier,
            HKMetadataKeySyncVersion: syncVersion
        ]
    }

    private func appendLog(_ status: String, isError: Bool = false) {
        syncLogs.insert(SyncLogEntry(status: status, isError: isError), at: 0)
        if syncLogs.count > 50 {
            syncLogs.removeLast(syncLogs.count - 50)
        }
    }
}
