import Foundation

public struct IngestResult: Equatable, Sendable {
    public var insertedCount: Int = 0
    public var updatedCount: Int = 0
    public var latestBatteryLevel: Int?
}

private struct PersistedHealthSnapshot: Codable {
    var steps: [StepsRecord] = []
    var heartRates: [HeartRateSample] = []
    var sleepSessions: [SleepSession] = []
    var workouts: [WorkoutRecord] = []
    var calories: [CalorieRecord] = []
    var bloodOxygen: [BloodOxygenSample] = []
    var latestBatteryLevel: Int?
}

@MainActor
public final class HealthDataStore {
    public let syncWatermarkStore: SyncWatermarkStore
    public private(set) var latestBatteryLevel: Int?

    private var stepsByKey: [String: StepsRecord] = [:]
    private var heartRatesByKey: [String: HeartRateSample] = [:]
    private var sleepSessionsByKey: [String: SleepSession] = [:]
    private var workoutsByKey: [String: WorkoutRecord] = [:]
    private var caloriesByKey: [String: CalorieRecord] = [:]
    private var bloodOxygenByKey: [String: BloodOxygenSample] = [:]

    private let storageURL: URL?

    public init(inMemory: Bool = false, directoryURL: URL? = nil) throws {
        if inMemory {
            self.storageURL = nil
            self.syncWatermarkStore = SyncWatermarkStore(storageURL: nil)
        } else {
            let baseDir: URL
            if let directoryURL {
                baseDir = directoryURL
            } else {
                let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                baseDir = appSupport.appendingPathComponent("Fit3HealthSync", isDirectory: true)
            }
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            self.storageURL = baseDir.appendingPathComponent("health_metrics.json")
            let syncURL = baseDir.appendingPathComponent("sync_watermarks.json")
            self.syncWatermarkStore = SyncWatermarkStore(storageURL: syncURL)
            load()
        }
    }

    @discardableResult
    public func ingest(_ events: [ParsedTelemetryEvent]) throws -> IngestResult {
        var result = IngestResult()
        let flat = events.flatMap(\.flattened)

        for event in flat {
            switch event {
            case .steps(let record):
                if let existing = stepsByKey[record.dedupeKey] {
                    stepsByKey[record.dedupeKey] = StepsRecord(
                        id: existing.id,
                        timestamp: max(existing.timestamp, record.timestamp),
                        periodStart: existing.periodStart,
                        periodEnd: max(existing.periodEnd, record.periodEnd),
                        stepCount: max(existing.stepCount, record.stepCount),
                        distanceMeters: record.distanceMeters ?? existing.distanceMeters,
                        sourcePacketID: record.sourcePacketID ?? existing.sourcePacketID,
                        dedupeKey: existing.dedupeKey
                    )
                    result.updatedCount += 1
                } else {
                    stepsByKey[record.dedupeKey] = record
                    result.insertedCount += 1
                }

            case .heartRate(let sample):
                if let existing = heartRatesByKey[sample.dedupeKey] {
                    heartRatesByKey[sample.dedupeKey] = HeartRateSample(
                        id: existing.id,
                        timestamp: existing.timestamp,
                        bpm: existing.bpm,
                        restingBPM: sample.restingBPM ?? existing.restingBPM,
                        sensorContact: sample.sensorContact ?? existing.sensorContact,
                        energyExpendedKJ: sample.energyExpendedKJ ?? existing.energyExpendedKJ,
                        rrIntervalsMS: existing.rrIntervalsMS.isEmpty ? sample.rrIntervalsMS : existing.rrIntervalsMS,
                        sourcePacketID: existing.sourcePacketID,
                        dedupeKey: existing.dedupeKey
                    )
                    result.updatedCount += 1
                } else {
                    heartRatesByKey[sample.dedupeKey] = sample
                    result.insertedCount += 1
                }

            case .sleepSession(let session):
                if let existing = sleepSessionsByKey[session.dedupeKey] {
                    sleepSessionsByKey[session.dedupeKey] = SleepSession(
                        id: existing.id,
                        startDate: existing.startDate,
                        endDate: max(existing.endDate, session.endDate),
                        segments: session.segments.isEmpty ? existing.segments : session.segments,
                        sleepScore: session.sleepScore ?? existing.sleepScore,
                        dedupeKey: existing.dedupeKey
                    )
                    result.updatedCount += 1
                } else {
                    sleepSessionsByKey[session.dedupeKey] = session
                    result.insertedCount += 1
                }

            case .workout(let workout):
                if let existing = workoutsByKey[workout.dedupeKey] {
                    workoutsByKey[workout.dedupeKey] = WorkoutRecord(
                        id: existing.id,
                        kind: existing.kind,
                        startDate: existing.startDate,
                        endDate: existing.endDate,
                        activeCalories: max(existing.activeCalories, workout.activeCalories),
                        totalCalories: workout.totalCalories ?? existing.totalCalories,
                        distanceMeters: workout.distanceMeters ?? existing.distanceMeters,
                        averageHeartRate: workout.averageHeartRate ?? existing.averageHeartRate,
                        maxHeartRate: workout.maxHeartRate ?? existing.maxHeartRate,
                        dedupeKey: existing.dedupeKey
                    )
                    result.updatedCount += 1
                } else {
                    workoutsByKey[workout.dedupeKey] = workout
                    result.insertedCount += 1
                }

            case .calories(let calorie):
                if let existing = caloriesByKey[calorie.dedupeKey] {
                    caloriesByKey[calorie.dedupeKey] = CalorieRecord(
                        id: existing.id,
                        timestamp: max(existing.timestamp, calorie.timestamp),
                        periodStart: existing.periodStart,
                        periodEnd: max(existing.periodEnd, calorie.periodEnd),
                        activeKilocalories: max(existing.activeKilocalories, calorie.activeKilocalories),
                        basalKilocalories: calorie.basalKilocalories ?? existing.basalKilocalories,
                        dedupeKey: existing.dedupeKey
                    )
                    result.updatedCount += 1
                } else {
                    caloriesByKey[calorie.dedupeKey] = calorie
                    result.insertedCount += 1
                }

            case .bloodOxygen(let spo2):
                if bloodOxygenByKey[spo2.dedupeKey] != nil {
                    result.updatedCount += 1
                } else {
                    bloodOxygenByKey[spo2.dedupeKey] = spo2
                    result.insertedCount += 1
                }

            case .batteryLevel(let level, _):
                latestBatteryLevel = level
                result.latestBatteryLevel = level

            case .batch:
                break
            }
        }

        try persist()
        return result
    }

    // MARK: - Queries

    public func fetchSteps(from start: Date? = nil, to end: Date? = nil) -> [StepsRecord] {
        stepsByKey.values
            .sorted { $0.periodStart < $1.periodStart }
            .filter { item in
                let afterStart = start.map { item.periodEnd >= $0 } ?? true
                let beforeEnd = end.map { item.periodStart < $0 } ?? true
                return afterStart && beforeEnd
            }
    }

    public func fetchHeartRateSamples(from start: Date? = nil, to end: Date? = nil) -> [HeartRateSample] {
        heartRatesByKey.values
            .sorted { $0.timestamp < $1.timestamp }
            .filter { item in
                let afterStart = start.map { item.timestamp >= $0 } ?? true
                let beforeEnd = end.map { item.timestamp < $0 } ?? true
                return afterStart && beforeEnd
            }
    }

    public func fetchSleepSessions(from start: Date? = nil, to end: Date? = nil) -> [SleepSession] {
        sleepSessionsByKey.values
            .sorted { $0.endDate < $1.endDate }
            .filter { item in
                let afterStart = start.map { item.endDate >= $0 } ?? true
                let beforeEnd = end.map { item.endDate < $0 } ?? true
                return afterStart && beforeEnd
            }
    }

    public func fetchWorkouts(from start: Date? = nil, to end: Date? = nil) -> [WorkoutRecord] {
        workoutsByKey.values
            .sorted { $0.startDate > $1.startDate }
            .filter { item in
                let afterStart = start.map { item.startDate >= $0 } ?? true
                let beforeEnd = end.map { item.startDate < $0 } ?? true
                return afterStart && beforeEnd
            }
    }

    public func fetchCalorieRecords(from start: Date? = nil, to end: Date? = nil) -> [CalorieRecord] {
        caloriesByKey.values
            .sorted { $0.periodStart < $1.periodStart }
            .filter { item in
                let afterStart = start.map { item.periodEnd >= $0 } ?? true
                let beforeEnd = end.map { item.periodStart < $0 } ?? true
                return afterStart && beforeEnd
            }
    }

    public func fetchBloodOxygenSamples(from start: Date? = nil, to end: Date? = nil) -> [BloodOxygenSample] {
        bloodOxygenByKey.values
            .sorted { $0.timestamp < $1.timestamp }
            .filter { item in
                let afterStart = start.map { item.timestamp >= $0 } ?? true
                let beforeEnd = end.map { item.timestamp < $0 } ?? true
                return afterStart && beforeEnd
            }
    }

    // MARK: - Aggregation

    public func dailySummary(
        for date: Date,
        stepGoal: Int = 10_000,
        calorieGoal: Double = 500,
        activeMinutesGoal: Int = 60,
        calendar: Calendar = .current
    ) -> DailyHealthSummary {
        let dayStart = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        let steps = fetchSteps(from: dayStart, to: dayEnd)
        // Group by periodStart timestamp so cumulative snapshots from the same bucket take max rather than double-counting.
        let groupedSteps = Dictionary(grouping: steps) { Int($0.periodStart.timeIntervalSince1970) }
        let totalSteps = groupedSteps.values.reduce(0) { sum, records in
            sum + (records.map(\.stepCount).max() ?? 0)
        }

        let calories = fetchCalorieRecords(from: dayStart, to: dayEnd)
        let groupedCalories = Dictionary(grouping: calories) { Int($0.periodStart.timeIntervalSince1970) }
        let totalCalories = groupedCalories.values.reduce(0.0) { sum, records in
            sum + (records.map(\.activeKilocalories).max() ?? 0)
        }

        let hrSamples = fetchHeartRateSamples(from: dayStart, to: dayEnd)
        let latestHR = hrSamples.last?.bpm
        let minHR = hrSamples.map(\.bpm).min()
        let maxHR = hrSamples.map(\.bpm).max()
        let restingHR = hrSamples.compactMap(\.restingBPM).last ?? minHR

        let sleepSessions = fetchSleepSessions(from: dayStart, to: dayEnd)
        let totalSleepMin = sleepSessions.reduce(0.0) { $0 + $1.totalAsleepMinutes }
        let deepMin = sleepSessions.reduce(0.0) { $0 + $1.minutes(for: .deep) }
        let remMin = sleepSessions.reduce(0.0) { $0 + $1.minutes(for: .rem) }
        let lightMin = sleepSessions.reduce(0.0) { $0 + $1.minutes(for: .light) }
        let sleepScore = sleepSessions.compactMap(\.sleepScore).last

        let spo2Samples = fetchBloodOxygenSamples(from: dayStart, to: dayEnd)
        let latestSpO2 = spo2Samples.last?.percentage

        let workouts = fetchWorkouts(from: dayStart, to: dayEnd)
        let workoutMinutes = Int(workouts.reduce(0.0) { $0 + $1.durationSeconds } / 60.0)
        let estimatedActiveMinutes = max(workoutMinutes, totalSteps / 110)

        return DailyHealthSummary(
            date: dayStart,
            totalSteps: totalSteps,
            stepGoal: stepGoal,
            activeCalories: totalCalories,
            calorieGoal: calorieGoal,
            activeMinutes: estimatedActiveMinutes,
            activeMinutesGoal: activeMinutesGoal,
            latestHeartRate: latestHR,
            restingHeartRate: restingHR,
            minHeartRate: minHR,
            maxHeartRate: maxHR,
            sleepMinutes: totalSleepMin,
            deepSleepMinutes: deepMin,
            remSleepMinutes: remMin,
            lightSleepMinutes: lightMin,
            sleepScore: sleepScore,
            latestSpO2: latestSpO2,
            workouts: workouts,
            batteryLevel: latestBatteryLevel
        )
    }

    public func weeklySummaries(
        endingOn date: Date = Date(),
        days: Int = 7,
        calendar: Calendar = .current
    ) -> [DailyHealthSummary] {
        let todayStart = calendar.startOfDay(for: date)
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            return dailySummary(for: day, calendar: calendar)
        }
    }

    public func clearAllHealthData() throws {
        stepsByKey.removeAll()
        heartRatesByKey.removeAll()
        sleepSessionsByKey.removeAll()
        workoutsByKey.removeAll()
        caloriesByKey.removeAll()
        bloodOxygenByKey.removeAll()
        latestBatteryLevel = nil
        try syncWatermarkStore.clearAll()
        try persist()
    }

    private func load() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(PersistedHealthSnapshot.self, from: data) else {
            return
        }
        stepsByKey = Dictionary(uniqueKeysWithValues: snapshot.steps.map { ($0.dedupeKey, $0) })
        heartRatesByKey = Dictionary(uniqueKeysWithValues: snapshot.heartRates.map { ($0.dedupeKey, $0) })
        sleepSessionsByKey = Dictionary(uniqueKeysWithValues: snapshot.sleepSessions.map { ($0.dedupeKey, $0) })
        workoutsByKey = Dictionary(uniqueKeysWithValues: snapshot.workouts.map { ($0.dedupeKey, $0) })
        caloriesByKey = Dictionary(uniqueKeysWithValues: snapshot.calories.map { ($0.dedupeKey, $0) })
        bloodOxygenByKey = Dictionary(uniqueKeysWithValues: snapshot.bloodOxygen.map { ($0.dedupeKey, $0) })
        latestBatteryLevel = snapshot.latestBatteryLevel
    }

    private func persist() throws {
        guard let url = storageURL else { return }
        let snapshot = PersistedHealthSnapshot(
            steps: Array(stepsByKey.values),
            heartRates: Array(heartRatesByKey.values),
            sleepSessions: Array(sleepSessionsByKey.values),
            workouts: Array(workoutsByKey.values),
            calories: Array(caloriesByKey.values),
            bloodOxygen: Array(bloodOxygenByKey.values),
            latestBatteryLevel: latestBatteryLevel
        )
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: .atomic)
    }
}
