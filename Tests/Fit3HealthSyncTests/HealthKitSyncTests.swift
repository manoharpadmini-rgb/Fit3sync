import Foundation
import HealthKit
import Testing
@testable import Fit3HealthSyncKit

final class MockHealthStoreProvider: HealthStoreProviding, @unchecked Sendable {
    var isHealthDataAvailable: Bool = true
    var requestedShareTypes: Set<HKSampleType> = []
    var requestedReadTypes: Set<HKObjectType> = []
    var savedSamples: [HKSample] = []
    var savedWorkouts: [WorkoutRecord] = []
    var preExistingRemoteSyncIDs: Set<String> = []

    func requestAuthorization(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>) async throws {
        requestedShareTypes = typesToShare
        requestedReadTypes = typesToRead
    }

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        .sharingAuthorized
    }

    func saveSamples(_ samples: [HKSample]) async throws {
        savedSamples.append(contentsOf: samples)
    }

    func saveWorkout(_ workout: WorkoutRecord, syncVersion: Int) async throws {
        savedWorkouts.append(workout)
    }

    func existingSyncIdentifiers(for sampleType: HKSampleType, candidates: [String]) async throws -> Set<String> {
        preExistingRemoteSyncIDs.intersection(Set(candidates))
    }
}

@Suite("HealthKit Sync Tests")
@MainActor
struct HealthKitSyncTests {
    @Test("Permission request includes all required HealthKit types")
    func permissionRequestIncludesAllRequiredMetrics() async {
        let mockHK = MockHealthStoreProvider()
        let service = HealthKitSyncService(healthStore: mockHK)

        await service.requestPermissions()

        #expect(mockHK.requestedShareTypes.contains(HKObjectType.workoutType()))
        #expect(mockHK.requestedShareTypes.contains(HKQuantityType.quantityType(forIdentifier: .stepCount)!))
        #expect(mockHK.requestedShareTypes.contains(HKQuantityType.quantityType(forIdentifier: .heartRate)!))
        #expect(mockHK.requestedShareTypes.contains(HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned)!))
        #expect(mockHK.requestedShareTypes.contains(HKQuantityType.quantityType(forIdentifier: .oxygenSaturation)!))
        #expect(mockHK.requestedShareTypes.contains(HKCategoryType.categoryType(forIdentifier: .sleepAnalysis)!))
        #expect(service.permissionStatuses.count == 6)
    }

    @Test("Sync writes all metrics with sync identifiers and deduplicates repeated runs")
    func syncWritesAllMetricsWithSyncIdentifierAndDeduplicatesRepeatedRuns() async throws {
        let store = try HealthDataStore(inMemory: true)
        let mockHK = MockHealthStoreProvider()
        let service = HealthKitSyncService(healthStore: mockHK)

        let now = Date()
        let sleepSessionID = UUID()
        let sleepStart = now.addingTimeInterval(-8 * 3600)
        try store.ingest([
            .steps(StepsRecord(periodStart: now.addingTimeInterval(-3600), periodEnd: now, stepCount: 3_200)),
            .heartRate(HeartRateSample(timestamp: now.addingTimeInterval(-1800), bpm: 75)),
            .calories(CalorieRecord(periodStart: now.addingTimeInterval(-3600), periodEnd: now, activeKilocalories: 185)),
            .bloodOxygen(BloodOxygenSample(timestamp: now.addingTimeInterval(-1200), percentage: 98.4)),
            .sleepSession(SleepSession(
                id: sleepSessionID,
                startDate: sleepStart,
                endDate: now.addingTimeInterval(-3600),
                segments: [
                    SleepSegment(startDate: sleepStart, endDate: sleepStart.addingTimeInterval(3600), stage: .deep, sessionID: sleepSessionID),
                    SleepSegment(startDate: sleepStart.addingTimeInterval(3600), endDate: sleepStart.addingTimeInterval(5400), stage: .rem, sessionID: sleepSessionID)
                ]
            )),
            .workout(WorkoutRecord(
                kind: .cycling,
                startDate: now.addingTimeInterval(-2400),
                endDate: now.addingTimeInterval(-600),
                activeCalories: 220,
                distanceMeters: 8_500
            ))
        ])

        let firstReport = await service.syncAllPending(from: store)
        #expect(firstReport.uploadedSteps == 1)
        #expect(firstReport.uploadedHeartRate == 1)
        #expect(firstReport.uploadedSleepSegments == 2)
        #expect(firstReport.uploadedActiveEnergy == 1)
        #expect(firstReport.uploadedBloodOxygen == 1)
        #expect(firstReport.uploadedWorkouts == 1)
        #expect(firstReport.skippedDuplicates == 0)
        #expect(mockHK.savedSamples.count == 6)
        #expect(mockHK.savedWorkouts.count == 1)

        let spo2Type = HKQuantityType.quantityType(forIdentifier: .oxygenSaturation)!
        let spo2Sample = mockHK.savedSamples.compactMap { $0 as? HKQuantitySample }.first { $0.quantityType == spo2Type }
        #expect(spo2Sample != nil)
        #expect(abs(spo2Sample!.quantity.doubleValue(for: .percent()) - 0.984) < 0.001)
        #expect(spo2Sample!.metadata?[HKMetadataKeySyncIdentifier] != nil)

        let secondReport = await service.syncAllPending(from: store)
        #expect(secondReport.totalUploaded == 0)
        #expect(secondReport.skippedDuplicates == 7)
        #expect(mockHK.savedSamples.count == 6)
        #expect(mockHK.savedWorkouts.count == 1)
    }

    @Test("Remote HealthKit sync identifier deduplication prevents duplicate upload")
    func remoteHealthKitSyncIdentifierDeduplicationPreventsDuplicateUpload() async throws {
        let store = try HealthDataStore(inMemory: true)
        let mockHK = MockHealthStoreProvider()
        let service = HealthKitSyncService(healthStore: mockHK)

        let start = Date().addingTimeInterval(-3600)
        let end = Date()
        let stepRecord = StepsRecord(periodStart: start, periodEnd: end, stepCount: 5_000)
        try store.ingest([.steps(stepRecord)])

        mockHK.preExistingRemoteSyncIDs = [stepRecord.dedupeKey]

        let report = await service.syncAllPending(from: store)
        #expect(report.uploadedSteps == 0)
        #expect(report.skippedDuplicates == 1)
        #expect(mockHK.savedSamples.isEmpty)
    }
}
