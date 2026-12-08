import Foundation

public struct WeeklyResetEvent: Equatable, Sendable {
    public let groupID: String
    public let groupName: String
    public let remainingFraction: Double
    public let resetTime: Date?
}

/// Cross-day cycle history. Only fresh live responses belong here; daily usage has its own store.
public final class WeeklyQuotaResetStore: @unchecked Sendable {
    public static let shared = WeeklyQuotaResetStore()
    private static let fullRemainingThreshold = 0.999
    private static let earlyResetJumpThreshold: TimeInterval = 3600

    private struct GroupState: Codable {
        var lastObservedAt: Date
        var lastKnownResetTime: Date?
        var isIdleFull: Bool
        var lastRemainingFraction: Double
    }
    private struct State: Codable {
        var version = 1
        var groups: [String: GroupState] = [:]
    }
    private let lock = NSLock()
    private let fileURL: URL
    private var state: State

    public init(customFileURL: URL? = nil) {
        fileURL = customFileURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Graviton/weekly_reset_state.json")
        if let data = try? Data(contentsOf: fileURL),
           let loaded = try? JSONDecoder().decode(State.self, from: data), loaded.version == 1 {
            state = loaded
        } else {
            state = State()
        }
    }

    public static func isPlaceholderResetTime(_ date: Date?) -> Bool {
        guard let date else { return true }
        return date.timeIntervalSince1970 <= 1
    }

    public func evaluate(_ snapshot: QuotaSnapshot) -> [WeeklyResetEvent] {
        lock.lock()
        defer { lock.unlock() }
        guard Set(snapshot.groups.map(\.id)).count == snapshot.groups.count else { return [] }
        var events: [WeeklyResetEvent] = []
        var changed = false
        for group in snapshot.groups {
            guard let bucket = group.weeklyBucket else { continue }
            let previous = state.groups[group.id]
            if let previous, snapshot.fetchedAt <= previous.lastObservedAt { continue }
            let nextReset = Self.isPlaceholderResetTime(bucket.resetTime) ? nil : bucket.resetTime
            let idleFull = nextReset == nil && bucket.remainingFraction >= Self.fullRemainingThreshold
            var didReset = false
            if let previous, !previous.isIdleFull, let prevReset = previous.lastKnownResetTime {
                if prevReset <= snapshot.fetchedAt {
                    didReset = idleFull || (nextReset.map { $0 > prevReset && $0 > snapshot.fetchedAt } ?? false)
                } else {
                    didReset = (idleFull && previous.lastRemainingFraction < Self.fullRemainingThreshold)
                        || (nextReset.map { $0.timeIntervalSince(prevReset) > Self.earlyResetJumpThreshold && $0 > snapshot.fetchedAt } ?? false)
                }
            }
            // Retain the cycle anchor for missing/late metadata until a new cycle is confirmed.
            var knownReset = nextReset
            if !idleFull, let previous {
                if nextReset == nil || (previous.lastKnownResetTime.map { $0 <= snapshot.fetchedAt } == true && !didReset) {
                    knownReset = previous.lastKnownResetTime
                }
            }
            state.groups[group.id] = GroupState(
                lastObservedAt: snapshot.fetchedAt,
                lastKnownResetTime: idleFull ? nil : knownReset,
                isIdleFull: idleFull,
                lastRemainingFraction: bucket.remainingFraction
            )
            changed = true
            if didReset {
                events.append(WeeklyResetEvent(groupID: group.id, groupName: group.name,
                                               remainingFraction: bucket.remainingFraction, resetTime: nextReset))
            }
        }
        if changed {
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
            } catch {
                // Keep the in-memory baseline if disk is temporarily unavailable.
                NSLog("Weekly quota reset state could not be saved: %@", error.localizedDescription)
            }
        }
        return events
    }

    public func earliestKnownResetTime() -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return state.groups.values.filter { !$0.isIdleFull }.compactMap(\.lastKnownResetTime).min()
    }
}
