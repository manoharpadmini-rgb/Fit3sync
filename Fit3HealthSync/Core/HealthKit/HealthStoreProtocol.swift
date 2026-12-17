import Foundation
import HealthKit

public protocol HealthStoreProviding: Sendable {
    var isHealthDataAvailable: Bool { get }
    func requestAuthorization(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>) async throws
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func saveSamples(_ samples: [HKSample]) async throws
    func saveWorkout(_ workout: WorkoutRecord, syncVersion: Int) async throws
    func existingSyncIdentifiers(for sampleType: HKSampleType, candidates: [String]) async throws -> Set<String>
}

public final class SystemHealthStoreProvider: HealthStoreProviding, @unchecked Sendable {
    private let store: HKHealthStore

    public init(store: HKHealthStore = HKHealthStore()) {
        self.store = store
    }

    public var isHealthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    public func requestAuthorization(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>) async throws {
        try await store.requestAuthorization(toShare: typesToShare, read: typesToRead)
    }

    public func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        store.authorizationStatus(for: type)
    }

    public func saveSamples(_ samples: [HKSample]) async throws {
        guard !samples.isEmpty else { return }
        try await store.save(samples)
    }

    public func saveWorkout(_ workout: WorkoutRecord, syncVersion: Int) async throws {
        let config = HKWorkoutConfiguration()
        config.activityType = workout.kind.hkActivityType
        config.locationType = (workout.kind == .swimming || workout.kind == .yoga || workout.kind == .strengthTraining || workout.kind == .elliptical)
            ? .indoor
            : .outdoor

        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        try await builder.beginCollection(at: workout.startDate)

        var attachedSamples: [HKSample] = []
        if workout.activeCalories > 0,
           let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            let energySample = HKQuantitySample(
                type: energyType,
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: workout.activeCalories),
                start: workout.startDate,
                end: workout.endDate,
                metadata: [
                    HKMetadataKeySyncIdentifier: "\(workout.dedupeKey)_energy",
                    HKMetadataKeySyncVersion: syncVersion
                ]
            )
            attachedSamples.append(energySample)
        }

        if let distance = workout.distanceMeters, distance > 0 {
            let distanceID: HKQuantityTypeIdentifier = workout.kind == .cycling
                ? .distanceCycling
                : (workout.kind == .swimming ? .distanceSwimming : .distanceWalkingRunning)
            if let distType = HKQuantityType.quantityType(forIdentifier: distanceID) {
                let distSample = HKQuantitySample(
                    type: distType,
                    quantity: HKQuantity(unit: .meter(), doubleValue: distance),
                    start: workout.startDate,
                    end: workout.endDate,
                    metadata: [
                        HKMetadataKeySyncIdentifier: "\(workout.dedupeKey)_dist",
                        HKMetadataKeySyncVersion: syncVersion
                    ]
                )
                attachedSamples.append(distSample)
            }
        }

        if !attachedSamples.isEmpty {
            try await builder.addSamples(attachedSamples)
        }

        try await builder.addMetadata([
            HKMetadataKeySyncIdentifier: workout.dedupeKey,
            HKMetadataKeySyncVersion: syncVersion,
            HKMetadataKeyExternalUUID: workout.id.uuidString
        ])
        try await builder.endCollection(at: workout.endDate)
        _ = try await builder.finishWorkout()
    }

    public func existingSyncIdentifiers(for sampleType: HKSampleType, candidates: [String]) async throws -> Set<String> {
        guard !candidates.isEmpty else { return [] }
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier,
            allowedValues: candidates
        )
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: sampleType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let ids = (samples ?? []).compactMap { $0.metadata?[HKMetadataKeySyncIdentifier] as? String }
                continuation.resume(returning: Set(ids))
            }
            store.execute(query)
        }
    }
}

public extension WorkoutKind {
    var hkActivityType: HKWorkoutActivityType {
        switch self {
        case .walking: return .walking
        case .running: return .running
        case .cycling: return .cycling
        case .swimming: return .swimming
        case .strengthTraining: return .traditionalStrengthTraining
        case .yoga: return .yoga
        case .hiking: return .hiking
        case .elliptical: return .elliptical
        case .other: return .other
        }
    }
}

public extension SleepStage {
    var hkSleepValue: HKCategoryValueSleepAnalysis {
        switch self {
        case .awake: return .awake
        case .light: return .asleepCore
        case .deep: return .asleepDeep
        case .rem: return .asleepREM
        case .inBed: return .inBed
        }
    }
}
