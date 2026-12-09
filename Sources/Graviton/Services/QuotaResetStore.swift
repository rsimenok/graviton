//
//  QuotaResetStore.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation

public struct QuotaResetEvent: Equatable, Sendable {
    public let groupID: String
    public let groupName: String
    public let remainingFraction: Double
    public let resetTime: Date?
}

/// Cross-day cycle history. Only fresh live responses belong here; daily usage has its own store.
public final class QuotaResetStore: @unchecked Sendable {
    public static let shared = QuotaResetStore()
    public static let fiveHour = QuotaResetStore(window: .fiveHour)
    private static let fullRemainingThreshold = 0.999
    private static let earlyResetJumpThreshold: TimeInterval = 3600

    private struct GroupState: Codable {
        var lastObservedAt: Date
        var lastKnownResetTime: Date?
        var isIdleFull: Bool
        var lastRemainingFraction: Double
        var silentBaselinePending: Bool?
        var lastConsumedResetTime: Date?
    }
    private struct State: Codable {
        var version = 1
        var groups: [String: GroupState] = [:]
        var scheduledGroupIDs: Set<String>?
        var latestSnapshotAt: Date?
    }
    private let lock = NSLock()
    private let fileURL: URL
    private let window: QuotaResetWindow
    private var state: State

    public init(customFileURL: URL? = nil, window: QuotaResetWindow = .weekly) {
        self.window = window
        fileURL = customFileURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Graviton")
            .appendingPathComponent(window.stateFileName)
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

    public func evaluate(_ snapshot: QuotaSnapshot) -> [QuotaResetEvent] {
        lock.lock()
        defer { lock.unlock() }
        guard Set(snapshot.groups.map(\.id)).count == snapshot.groups.count else { return [] }
        var events: [QuotaResetEvent] = []
        var changed = false
        if snapshot.fetchedAt > (state.latestSnapshotAt ?? state.groups.values.map(\.lastObservedAt).max() ?? .distantPast) {
            state.scheduledGroupIDs = Set(snapshot.groups.filter { window.bucket(in: $0) != nil }.map(\.id))
            state.latestSnapshotAt = snapshot.fetchedAt
            changed = true
        }
        for group in snapshot.groups {
            guard let bucket = window.bucket(in: group) else { continue }
            let previous = state.groups[group.id]
            if let previous, snapshot.fetchedAt <= previous.lastObservedAt { continue }
            let nextReset = Self.isPlaceholderResetTime(bucket.resetTime) ? nil : bucket.resetTime
            let idleFull = nextReset == nil && bucket.remainingFraction >= Self.fullRemainingThreshold
            // A fresh CLI response can echo a consumed cycle, including a future timer
            // after an early reset. Never leave a confirmed idle/new cycle for that echo.
            if var previous, let nextReset,
               (previous.lastConsumedResetTime.map { nextReset <= $0 } ?? false)
                || (nextReset <= snapshot.fetchedAt
                    && (previous.isIdleFull || previous.lastKnownResetTime.map { $0 > nextReset } == true)) {
                previous.lastObservedAt = snapshot.fetchedAt
                state.groups[group.id] = previous
                changed = true
                continue
            }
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
                lastRemainingFraction: bucket.remainingFraction,
                silentBaselinePending: previous?.silentBaselinePending == true
                    && !idleFull && !(nextReset.map { $0 > snapshot.fetchedAt } ?? false),
                lastConsumedResetTime: didReset ? previous?.lastKnownResetTime : previous?.lastConsumedResetTime
            )
            changed = true
            if didReset && previous?.silentBaselinePending != true {
                events.append(QuotaResetEvent(groupID: group.id, groupName: group.name,
                                               remainingFraction: bucket.remainingFraction, resetTime: nextReset))
            }
        }
        if changed { saveState() }
        return events
    }

    /// Re-enabling alerts starts with a fresh baseline, including after an offline reset.
    /// Expired backend echoes cannot resolve it; wait for an idle or active current cycle.
    public func beginSilentBaseline() {
        lock.lock()
        defer { lock.unlock() }
        for id in Array(state.groups.keys) { state.groups[id]?.silentBaselinePending = true }
        saveState()
    }

    // Call with lock held.
    private func saveState() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Quota reset state could not be saved: %@", error.localizedDescription)
        }
    }

    public func earliestKnownResetTime() -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return state.groups.filter { id, group in
            !group.isIdleFull && (state.scheduledGroupIDs?.contains(id) ?? true)
        }.compactMap { $0.value.lastKnownResetTime }.min()
    }
}

// Preserve existing weekly callers and on-disk state while sharing the detector.
public typealias WeeklyQuotaResetStore = QuotaResetStore
public typealias WeeklyResetEvent = QuotaResetEvent
