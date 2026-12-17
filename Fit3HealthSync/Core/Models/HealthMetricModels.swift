import Foundation

public enum MetricCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case steps
    case heartRate
    case sleep
    case workout
    case calories
    case bloodOxygen
    case battery

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .steps: return "Steps"
        case .heartRate: return "Heart Rate"
        case .sleep: return "Sleep"
        case .workout: return "Workouts"
        case .calories: return "Calories"
        case .bloodOxygen: return "Blood Oxygen"
        case .battery: return "Battery"
        }
    }
}

public struct StepsRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let periodStart: Date
    public let periodEnd: Date
    public let stepCount: Int
    public let distanceMeters: Double?
    public let sourcePacketID: UUID?
    public let dedupeKey: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        periodStart: Date,
        periodEnd: Date,
        stepCount: Int,
        distanceMeters: Double? = nil,
        sourcePacketID: UUID? = nil,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.stepCount = max(0, stepCount)
        self.distanceMeters = distanceMeters
        self.sourcePacketID = sourcePacketID
        self.dedupeKey = dedupeKey ?? Self.makeDedupeKey(periodStart: periodStart, periodEnd: periodEnd, stepCount: self.stepCount)
    }

    public static func makeDedupeKey(periodStart: Date, periodEnd: Date, stepCount: Int) -> String {
        "steps_\(Int(periodStart.timeIntervalSince1970))_\(Int(periodEnd.timeIntervalSince1970))_\(stepCount)"
    }
}

public struct HeartRateSample: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let bpm: Int
    public let restingBPM: Int?
    public let sensorContact: Bool?
    public let energyExpendedKJ: Int?
    public let rrIntervalsMS: [Double]
    public let sourcePacketID: UUID?
    public let dedupeKey: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        bpm: Int,
        restingBPM: Int? = nil,
        sensorContact: Bool? = nil,
        energyExpendedKJ: Int? = nil,
        rrIntervalsMS: [Double] = [],
        sourcePacketID: UUID? = nil,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.bpm = max(0, bpm)
        self.restingBPM = restingBPM
        self.sensorContact = sensorContact
        self.energyExpendedKJ = energyExpendedKJ
        self.rrIntervalsMS = rrIntervalsMS
        self.sourcePacketID = sourcePacketID
        self.dedupeKey = dedupeKey ?? Self.makeDedupeKey(timestamp: timestamp, bpm: self.bpm)
    }

    public static func makeDedupeKey(timestamp: Date, bpm: Int) -> String {
        "hr_\(Int(timestamp.timeIntervalSince1970))_\(bpm)"
    }
}

public enum SleepStage: String, Codable, CaseIterable, Sendable {
    case awake
    case light
    case deep
    case rem
    case inBed

    public var displayName: String {
        switch self {
        case .awake: return "Awake"
        case .light: return "Light"
        case .deep: return "Deep"
        case .rem: return "REM"
        case .inBed: return "In Bed"
        }
    }

    public var isAsleep: Bool {
        switch self {
        case .light, .deep, .rem:
            return true
        case .awake, .inBed:
            return false
        }
    }
}

public struct SleepSegment: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let startDate: Date
    public let endDate: Date
    public let stage: SleepStage
    public let sessionID: UUID

    public var durationMinutes: Double {
        max(0, endDate.timeIntervalSince(startDate) / 60.0)
    }

    public var dedupeKey: String {
        "sleepseg_\(stage.rawValue)_\(Int(startDate.timeIntervalSince1970))_\(Int(endDate.timeIntervalSince1970))"
    }

    public init(
        id: UUID = UUID(),
        startDate: Date,
        endDate: Date,
        stage: SleepStage,
        sessionID: UUID
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.stage = stage
        self.sessionID = sessionID
    }
}

public struct SleepSession: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let startDate: Date
    public let endDate: Date
    public let segments: [SleepSegment]
    public let sleepScore: Int?
    public let dedupeKey: String

    public var totalAsleepMinutes: Double {
        segments.filter { $0.stage.isAsleep }.reduce(0) { $0 + $1.durationMinutes }
    }

    public var totalDurationMinutes: Double {
        max(0, endDate.timeIntervalSince(startDate) / 60.0)
    }

    public func minutes(for stage: SleepStage) -> Double {
        segments.filter { $0.stage == stage }.reduce(0) { $0 + $1.durationMinutes }
    }

    public init(
        id: UUID = UUID(),
        startDate: Date,
        endDate: Date,
        segments: [SleepSegment],
        sleepScore: Int? = nil,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.segments = segments.sorted { $0.startDate < $1.startDate }
        self.sleepScore = sleepScore
        self.dedupeKey = dedupeKey ?? Self.makeDedupeKey(startDate: startDate, endDate: endDate)
    }

    public static func makeDedupeKey(startDate: Date, endDate: Date) -> String {
        "sleep_\(Int(startDate.timeIntervalSince1970))_\(Int(endDate.timeIntervalSince1970))"
    }
}

public enum WorkoutKind: String, Codable, CaseIterable, Sendable {
    case walking
    case running
    case cycling
    case swimming
    case strengthTraining
    case yoga
    case hiking
    case elliptical
    case other

    public var displayName: String {
        switch self {
        case .walking: return "Walking"
        case .running: return "Running"
        case .cycling: return "Cycling"
        case .swimming: return "Swimming"
        case .strengthTraining: return "Strength Training"
        case .yoga: return "Yoga"
        case .hiking: return "Hiking"
        case .elliptical: return "Elliptical"
        case .other: return "Workout"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .walking: return "figure.walk"
        case .running: return "figure.run"
        case .cycling: return "figure.outdoor.cycle"
        case .swimming: return "figure.pool.swim"
        case .strengthTraining: return "dumbbell.fill"
        case .yoga: return "figure.mind.and.body"
        case .hiking: return "figure.hiking"
        case .elliptical: return "figure.elliptical"
        case .other: return "flame.fill"
        }
    }
}

public struct WorkoutRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: WorkoutKind
    public let startDate: Date
    public let endDate: Date
    public let activeCalories: Double
    public let totalCalories: Double?
    public let distanceMeters: Double?
    public let averageHeartRate: Int?
    public let maxHeartRate: Int?
    public let dedupeKey: String

    public var durationSeconds: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    public init(
        id: UUID = UUID(),
        kind: WorkoutKind,
        startDate: Date,
        endDate: Date,
        activeCalories: Double,
        totalCalories: Double? = nil,
        distanceMeters: Double? = nil,
        averageHeartRate: Int? = nil,
        maxHeartRate: Int? = nil,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.activeCalories = max(0, activeCalories)
        self.totalCalories = totalCalories
        self.distanceMeters = distanceMeters
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
        self.dedupeKey = dedupeKey ?? Self.makeDedupeKey(kind: kind, startDate: startDate, endDate: endDate)
    }

    public static func makeDedupeKey(kind: WorkoutKind, startDate: Date, endDate: Date) -> String {
        "workout_\(kind.rawValue)_\(Int(startDate.timeIntervalSince1970))_\(Int(endDate.timeIntervalSince1970))"
    }
}

public struct CalorieRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let periodStart: Date
    public let periodEnd: Date
    public let activeKilocalories: Double
    public let basalKilocalories: Double?
    public let dedupeKey: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        periodStart: Date,
        periodEnd: Date,
        activeKilocalories: Double,
        basalKilocalories: Double? = nil,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.periodStart = periodStart
        self.periodEnd = max(periodStart, periodEnd)
        self.activeKilocalories = max(0, activeKilocalories)
        self.basalKilocalories = basalKilocalories
        self.dedupeKey = dedupeKey ?? Self.makeDedupeKey(periodStart: periodStart, periodEnd: periodEnd, activeKilocalories: self.activeKilocalories)
    }

    public static func makeDedupeKey(periodStart: Date, periodEnd: Date, activeKilocalories: Double) -> String {
        "cal_\(Int(periodStart.timeIntervalSince1970))_\(Int(periodEnd.timeIntervalSince1970))_\(Int(activeKilocalories.rounded()))"
    }
}

public struct BloodOxygenSample: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let percentage: Double
    public let pulseRateBPM: Int?
    public let isSpotCheck: Bool
    public let dedupeKey: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        percentage: Double,
        pulseRateBPM: Int? = nil,
        isSpotCheck: Bool = true,
        dedupeKey: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.percentage = min(100.0, max(0.0, percentage))
        self.pulseRateBPM = pulseRateBPM
        self.isSpotCheck = isSpotCheck
        self.dedupeKey = dedupeKey ?? Self.makeDedupeKey(timestamp: timestamp, percentage: self.percentage)
    }

    public static func makeDedupeKey(timestamp: Date, percentage: Double) -> String {
        "spo2_\(Int(timestamp.timeIntervalSince1970))_\(Int((percentage * 10).rounded()))"
    }
}

public struct DailyHealthSummary: Identifiable, Equatable, Sendable {
    public var id: Date { date }
    public let date: Date
    public let totalSteps: Int
    public let stepGoal: Int
    public let activeCalories: Double
    public let calorieGoal: Double
    public let activeMinutes: Int
    public let activeMinutesGoal: Int
    public let latestHeartRate: Int?
    public let restingHeartRate: Int?
    public let minHeartRate: Int?
    public let maxHeartRate: Int?
    public let sleepMinutes: Double
    public let deepSleepMinutes: Double
    public let remSleepMinutes: Double
    public let lightSleepMinutes: Double
    public let sleepScore: Int?
    public let latestSpO2: Double?
    public let workouts: [WorkoutRecord]
    public let batteryLevel: Int?

    public init(
        date: Date,
        totalSteps: Int = 0,
        stepGoal: Int = 10_000,
        activeCalories: Double = 0,
        calorieGoal: Double = 500,
        activeMinutes: Int = 0,
        activeMinutesGoal: Int = 60,
        latestHeartRate: Int? = nil,
        restingHeartRate: Int? = nil,
        minHeartRate: Int? = nil,
        maxHeartRate: Int? = nil,
        sleepMinutes: Double = 0,
        deepSleepMinutes: Double = 0,
        remSleepMinutes: Double = 0,
        lightSleepMinutes: Double = 0,
        sleepScore: Int? = nil,
        latestSpO2: Double? = nil,
        workouts: [WorkoutRecord] = [],
        batteryLevel: Int? = nil
    ) {
        self.date = date
        self.totalSteps = totalSteps
        self.stepGoal = stepGoal
        self.activeCalories = activeCalories
        self.calorieGoal = calorieGoal
        self.activeMinutes = activeMinutes
        self.activeMinutesGoal = activeMinutesGoal
        self.latestHeartRate = latestHeartRate
        self.restingHeartRate = restingHeartRate
        self.minHeartRate = minHeartRate
        self.maxHeartRate = maxHeartRate
        self.sleepMinutes = sleepMinutes
        self.deepSleepMinutes = deepSleepMinutes
        self.remSleepMinutes = remSleepMinutes
        self.lightSleepMinutes = lightSleepMinutes
        self.sleepScore = sleepScore
        self.latestSpO2 = latestSpO2
        self.workouts = workouts
        self.batteryLevel = batteryLevel
    }
}

public enum ParsedTelemetryEvent: Equatable, Sendable {
    case steps(StepsRecord)
    case heartRate(HeartRateSample)
    case sleepSession(SleepSession)
    case workout(WorkoutRecord)
    case calories(CalorieRecord)
    case bloodOxygen(BloodOxygenSample)
    case batteryLevel(Int, Date)
    case batch([ParsedTelemetryEvent])

    public var flattened: [ParsedTelemetryEvent] {
        switch self {
        case .batch(let items):
            return items.flatMap(\.flattened)
        default:
            return [self]
        }
    }

    public var summaryDescription: String {
        switch self {
        case .steps(let record):
            return "Steps: \(record.stepCount)"
        case .heartRate(let sample):
            return "Heart Rate: \(sample.bpm) bpm"
        case .sleepSession(let session):
            return "Sleep: \(Int(session.totalAsleepMinutes)) min (\(session.segments.count) stages)"
        case .workout(let workout):
            return "Workout: \(workout.kind.displayName) (\(Int(workout.durationSeconds / 60)) min, \(Int(workout.activeCalories)) kcal)"
        case .calories(let cal):
            return "Calories: \(Int(cal.activeKilocalories)) kcal"
        case .bloodOxygen(let spo2):
            return String(format: "SpO2: %.1f%%", spo2.percentage)
        case .batteryLevel(let level, _):
            return "Battery: \(level)%"
        case .batch(let items):
            return "Batch (\(items.count) metrics)"
        }
    }
}
