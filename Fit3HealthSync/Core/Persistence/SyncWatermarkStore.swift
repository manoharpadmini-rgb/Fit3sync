import Foundation

public struct StoredSyncRecord: Codable, Equatable, Sendable {
    public var dedupeKey: String
    public var metricCategoryRaw: String
    public var syncIdentifier: String
    public var syncVersion: Int
    public var syncedAt: Date

    public init(
        dedupeKey: String,
        metricCategoryRaw: String,
        syncIdentifier: String,
        syncVersion: Int = 1,
        syncedAt: Date = Date()
    ) {
        self.dedupeKey = dedupeKey
        self.metricCategoryRaw = metricCategoryRaw
        self.syncIdentifier = syncIdentifier
        self.syncVersion = syncVersion
        self.syncedAt = syncedAt
    }
}

public struct SyncLedgerSummary: Equatable, Sendable {
    public let totalSyncedCount: Int
    public let countsByCategory: [MetricCategory: Int]
    public let lastSyncedAt: Date?

    public init(
        totalSyncedCount: Int = 0,
        countsByCategory: [MetricCategory: Int] = [:],
        lastSyncedAt: Date? = nil
    ) {
        self.totalSyncedCount = totalSyncedCount
        self.countsByCategory = countsByCategory
        self.lastSyncedAt = lastSyncedAt
    }
}

@MainActor
public final class SyncWatermarkStore {
    private var recordsByKey: [String: StoredSyncRecord] = [:]
    private let storageURL: URL?

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL
        load()
    }

    public func isSynced(dedupeKey: String) -> Bool {
        recordsByKey[dedupeKey] != nil
    }

    public func syncedDedupeKeys(for category: MetricCategory) -> Set<String> {
        let raw = category.rawValue
        return Set(recordsByKey.values.filter { $0.metricCategoryRaw == raw }.map(\.dedupeKey))
    }

    public func markSynced(
        dedupeKey: String,
        category: MetricCategory,
        syncIdentifier: String,
        syncVersion: Int = 1,
        syncedAt: Date = Date()
    ) throws {
        if var existing = recordsByKey[dedupeKey] {
            existing.syncVersion = max(existing.syncVersion, syncVersion)
            existing.syncedAt = syncedAt
            recordsByKey[dedupeKey] = existing
        } else {
            recordsByKey[dedupeKey] = StoredSyncRecord(
                dedupeKey: dedupeKey,
                metricCategoryRaw: category.rawValue,
                syncIdentifier: syncIdentifier,
                syncVersion: syncVersion,
                syncedAt: syncedAt
            )
        }
        try persist()
    }

    public func markBatchSynced(
        _ items: [(dedupeKey: String, category: MetricCategory, syncIdentifier: String)],
        syncedAt: Date = Date()
    ) throws {
        guard !items.isEmpty else { return }
        for item in items {
            if var existing = recordsByKey[item.dedupeKey] {
                existing.syncedAt = syncedAt
                recordsByKey[item.dedupeKey] = existing
            } else {
                recordsByKey[item.dedupeKey] = StoredSyncRecord(
                    dedupeKey: item.dedupeKey,
                    metricCategoryRaw: item.category.rawValue,
                    syncIdentifier: item.syncIdentifier,
                    syncedAt: syncedAt
                )
            }
        }
        try persist()
    }

    public func summary() -> SyncLedgerSummary {
        var counts: [MetricCategory: Int] = [:]
        var latestDate: Date?
        for record in recordsByKey.values {
            if let cat = MetricCategory(rawValue: record.metricCategoryRaw) {
                counts[cat, default: 0] += 1
            }
            if let currentLatest = latestDate {
                if record.syncedAt > currentLatest { latestDate = record.syncedAt }
            } else {
                latestDate = record.syncedAt
            }
        }
        return SyncLedgerSummary(
            totalSyncedCount: recordsByKey.count,
            countsByCategory: counts,
            lastSyncedAt: latestDate
        )
    }

    public func clearAll() throws {
        recordsByKey.removeAll()
        try persist()
    }

    private func load() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([StoredSyncRecord].self, from: data) else {
            return
        }
        recordsByKey = Dictionary(uniqueKeysWithValues: decoded.map { ($0.dedupeKey, $0) })
    }

    private func persist() throws {
        guard let url = storageURL else { return }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Array(recordsByKey.values))
        try data.write(to: url, options: .atomic)
    }
}
