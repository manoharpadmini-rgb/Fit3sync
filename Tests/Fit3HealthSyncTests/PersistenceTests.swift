import Foundation
import Testing
@testable import Fit3HealthSyncKit

@Suite("Persistence Tests")
@MainActor
struct PersistenceTests {
    @Test("Ingest and cumulative steps deduplication")
    func ingestAndCumulativeStepsDeduplication() throws {
        let store = try HealthDataStore(inMemory: true)
        let cal = Calendar(identifier: .gregorian)
        let dayStart = cal.startOfDay(for: Date())

        let snapshot1 = StepsRecord(
            timestamp: dayStart.addingTimeInterval(3600),
            periodStart: dayStart,
            periodEnd: dayStart.addingTimeInterval(3600),
            stepCount: 2_500
        )
        let snapshot2 = StepsRecord(
            timestamp: dayStart.addingTimeInterval(7200),
            periodStart: dayStart,
            periodEnd: dayStart.addingTimeInterval(7200),
            stepCount: 4_100
        )
        let duplicate = StepsRecord(
            timestamp: dayStart.addingTimeInterval(7200),
            periodStart: dayStart,
            periodEnd: dayStart.addingTimeInterval(7200),
            stepCount: 4_100
        )

        let firstIngest = try store.ingest([.steps(snapshot1), .steps(snapshot2)])
        #expect(firstIngest.insertedCount == 2)

        let secondIngest = try store.ingest([.steps(duplicate)])
        #expect(secondIngest.insertedCount == 0)
        #expect(secondIngest.updatedCount == 1)

        let summary = store.dailySummary(for: dayStart, calendar: cal)
        #expect(summary.totalSteps == 4_100)
    }

    @Test("Daily summary aggregates all metrics")
    func dailySummaryAggregatesAllMetrics() throws {
        let store = try HealthDataStore(inMemory: true)
        let events = BLEMockDevice.generateSevenDayBaselineEvents()
        let result = try store.ingest(events)
        #expect(result.insertedCount > 10)
        #expect(result.latestBatteryLevel == 84)

        let weekly = store.weeklySummaries(days: 7)
        #expect(weekly.count == 7)

        let today = store.dailySummary(for: Date())
        #expect(today.totalSteps > 0)
        #expect(today.activeCalories > 0)
        #expect(today.latestHeartRate != nil)
        #expect(today.sleepMinutes > 0)
        #expect(today.latestSpO2 != nil)
        #expect(!today.workouts.isEmpty)
    }

    @Test("File-backed persistence round trip")
    func fileBackedPersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Fit3HealthSyncTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date()
        let store1 = try HealthDataStore(inMemory: false, directoryURL: tempDir)
        try store1.ingest([
            .heartRate(HeartRateSample(timestamp: now, bpm: 78)),
            .batteryLevel(91, now)
        ])
        try store1.syncWatermarkStore.markSynced(
            dedupeKey: "hr_test",
            category: .heartRate,
            syncIdentifier: "hr_test"
        )

        let store2 = try HealthDataStore(inMemory: false, directoryURL: tempDir)
        #expect(store2.fetchHeartRateSamples().first?.bpm == 78)
        #expect(store2.latestBatteryLevel == 91)
        #expect(store2.syncWatermarkStore.isSynced(dedupeKey: "hr_test"))
    }
}
