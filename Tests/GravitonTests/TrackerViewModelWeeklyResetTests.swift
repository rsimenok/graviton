//
//  TrackerViewModelWeeklyResetTests.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import Testing
@testable import Graviton

final class MockWeeklyResetNotificationManager: WeeklyResetNotificationManaging, @unchecked Sendable {
    let isAvailable: Bool
    private let lock = NSLock()
    private var state: NotificationAuthorizationState
    private var requests = 0
    private var batches: [(QuotaResetWindow, [WeeklyResetEvent])] = []
    private var settingsOpens = 0
    var requestAuthorizationCallCount: Int { lock.withLock { requests } }
    var deliveredEventBatches: [[WeeklyResetEvent]] { lock.withLock { batches.filter { $0.0 == .weekly }.map { $0.1 } } }
    var deliveredFiveHourBatches: [[WeeklyResetEvent]] { lock.withLock { batches.filter { $0.0 == .fiveHour }.map { $0.1 } } }
    var deliveredWindows: [QuotaResetWindow] { lock.withLock { batches.map { $0.0 } } }
    var openSettingsCallCount: Int { lock.withLock { settingsOpens } }
    init(state: NotificationAuthorizationState = .authorized) {
        self.state = state
        isAvailable = state != .unavailable
    }
    func authorizationState() async -> NotificationAuthorizationState { lock.withLock { state } }
    func requestAuthorizationIfNeeded() async -> NotificationAuthorizationState {
        lock.withLock {
            requests += 1
            if state == .notDetermined { state = .authorized }
            return state
        }
    }
    func deliverResetNotification(for events: [WeeklyResetEvent], window: QuotaResetWindow) async { lock.withLock { batches.append((window, events)) } }
    func openSystemNotificationSettings() { lock.withLock { settingsOpens += 1 } }
}

final class MockQuotaFetcher: QuotaFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [QuotaFetchOutcome] = []
    private var calls = 0
    private var concurrent = 0
    private var maxConcurrent = 0
    private let delay: TimeInterval
    var currentSnapshot: QuotaSnapshot? { nil }
    var callCount: Int { lock.withLock { calls } }
    var maximumConcurrent: Int { lock.withLock { maxConcurrent } }
    init(delay: TimeInterval = 0) { self.delay = delay }
    func enqueue(_ snapshot: QuotaSnapshot?, live: Bool = true) {
        lock.withLock { outcomes.append(QuotaFetchOutcome(snapshot: snapshot, isLive: live)) }
    }
    func fetchLiveQuotaOutcome() async -> QuotaFetchOutcome {
        let outcome = lock.withLock {
            calls += 1
            concurrent += 1
            maxConcurrent = max(maxConcurrent, concurrent)
            return outcomes.isEmpty ? QuotaFetchOutcome(snapshot: nil, isLive: false) : outcomes.removeFirst()
        }
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        lock.withLock { concurrent -= 1 }
        return outcome
    }
}

struct NoNetworkPricing: PricingSyncing {
    var lastSyncDate: Date? { Date() }
    func shouldAutoSync(now: Date, maxAge: TimeInterval) -> Bool { false }
    func rateFor(modelName: String?) -> ModelRate { PricingService.shared.rateFor(modelName: modelName) }
    func fetchRemotePricing() async -> Bool { false }
}

@Suite("TrackerViewModel weekly reset alerts")
@MainActor
struct TrackerViewModelWeeklyResetTests {
    private final class Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "WeeklyResetTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let fetcher: MockQuotaFetcher
        let manager: MockWeeklyResetNotificationManager
        let store: WeeklyQuotaResetStore
        init(delay: TimeInterval = 0, state: NotificationAuthorizationState = .authorized) {
            defaults = UserDefaults(suiteName: suite)!
            defaults.set(false, forKey: "agy_five_hour_reset_notifications_enabled")
            fetcher = MockQuotaFetcher(delay: delay)
            manager = MockWeeklyResetNotificationManager(state: state)
            store = WeeklyQuotaResetStore(customFileURL: dir.appendingPathComponent("reset.json"))
        }
        deinit {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        @MainActor func model(retries: [TimeInterval] = [0.02, 0.02]) -> TrackerViewModel {
            TrackerViewModel(startBackgroundServices: false, pricing: NoNetworkPricing(),
                             weeklyUsageStore: WeeklyQuotaUsageStore(customFileURL: dir.appendingPathComponent("daily.json")),
                             quotaService: fetcher, weeklyResetStore: store, notificationManager: manager,
                             fiveHourResetStore: QuotaResetStore(customFileURL: dir.appendingPathComponent("five-hour.json"), window: .fiveHour),
                             userDefaults: defaults, wakeRetryDelays: retries, wakeCoalesceInterval: 0.05)
        }
    }
    private func snapshot(_ at: Date, fraction: Double, reset: Date?) -> QuotaSnapshot {
        QuotaSnapshot(fetchedAt: at, groups: ["Gemini Models", "Claude and GPT models"].map {
            QuotaGroup(name: $0, buckets: [QuotaBucket(id: "weekly", name: "Weekly", window: "weekly", remainingFraction: fraction, resetTime: reset)])
        })
    }
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition(), "Timed out waiting for asynchronous work")
    }
    private func fetch(_ vm: TrackerViewModel) async throws {
        vm.refreshQuota(force: true)
        try await waitUntil { !vm.isFetchingQuota }
    }

    @Test func defaultEnabledPreferenceAndPersistence() async throws {
        let f = Fixture(state: .notDetermined)
        let vm = f.model()
        #expect(vm.isWeeklyResetNotificationsEnabled)
        #expect(f.manager.requestAuthorizationCallCount == 0)
        #expect(f.fetcher.callCount == 0)
        vm.setWeeklyResetNotifications(enabled: false)
        #expect(f.defaults.object(forKey: "agy_weekly_reset_notifications_enabled") as? Bool == false)
        let reloaded = f.model()
        #expect(!reloaded.isWeeklyResetNotificationsEnabled)
        reloaded.setWeeklyResetNotifications(enabled: true)
        try await waitUntil { reloaded.notificationAuthorizationState == .authorized }
        #expect(f.manager.requestAuthorizationCallCount == 1)
        #expect(f.model().isWeeklyResetNotificationsEnabled)
        reloaded.openNotificationSettings()
        #expect(f.manager.openSettingsCallCount == 1)
    }

    @Test func liveResetDeliversGroupedNotificationAndCachedFallbackDoesNot() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), fraction: 0.4, reset: now.addingTimeInterval(-60)))
        try await fetch(vm)
        let reset = snapshot(now, fraction: 1, reset: nil)
        f.fetcher.enqueue(reset, live: false)
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.isEmpty)
        f.fetcher.enqueue(reset)
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.map { $0.map(\.groupName) } == [["Gemini Models", "Claude and GPT models"]])
    }

    @Test func disabledNotificationsStillAdvanceBaselineWithoutStaleAlert() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), fraction: 0.4, reset: now.addingTimeInterval(-60)))
        try await fetch(vm)
        vm.setWeeklyResetNotifications(enabled: false)
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil))
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.isEmpty)
        vm.setWeeklyResetNotifications(enabled: true)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1), fraction: 0.95, reset: now.addingTimeInterval(7 * 86400)))
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.isEmpty)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(8 * 86400), fraction: 1, reset: nil))
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.count == 1)
    }

    @Test func reenableAfterOfflineResetWaitsThroughCacheAndDelayedMetadata() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        let expired = now.addingTimeInterval(-60)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), fraction: 0.4, reset: expired))
        try await fetch(vm)
        vm.setWeeklyResetNotifications(enabled: false)
        // No successful live response while disabled: Wi-Fi was down across reset.
        f.fetcher.enqueue(nil, live: false)
        try await fetch(vm)
        vm.setWeeklyResetNotifications(enabled: true)
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil), live: false)
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1), fraction: 0.4, reset: expired))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(2), fraction: 1, reset: nil))
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.isEmpty)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(3), fraction: 0.95, reset: now.addingTimeInterval(7 * 86400)))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(8 * 86400), fraction: 1, reset: nil))
        try await fetch(vm)
        #expect(f.manager.deliveredEventBatches.count == 1)
    }

    @Test func wakeBurstCoalescesAndRetriesThroughWiFiFailure() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        _ = f.store.evaluate(snapshot(now.addingTimeInterval(-120), fraction: 0.4, reset: now.addingTimeInterval(-60)))
        f.fetcher.enqueue(nil, live: false)
        f.fetcher.enqueue(nil, live: false)
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil))
        vm.handleWakeOrUnlockEvent(now: now)
        vm.handleWakeOrUnlockEvent(now: now.addingTimeInterval(0.01))
        vm.handleWakeOrUnlockEvent(now: now.addingTimeInterval(0.02))
        try await waitUntil { f.manager.deliveredEventBatches.count == 1 }
        try await Task.sleep(for: .milliseconds(80))
        #expect(f.fetcher.callCount == 3)
        #expect(f.fetcher.maximumConcurrent == 1)
        #expect(f.manager.deliveredEventBatches.count == 1)
    }

    @Test func periodicTickTriggersAfterKnownResetTimeWithThrottle() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        let reset = now.addingTimeInterval(120)
        f.fetcher.enqueue(snapshot(now, fraction: 0.4, reset: reset))
        try await fetch(vm)
        vm.handlePeriodicTick(now: reset.addingTimeInterval(30))
        #expect(f.fetcher.callCount == 1)
        f.fetcher.enqueue(snapshot(reset.addingTimeInterval(65), fraction: 0.4, reset: reset))
        vm.handlePeriodicTick(now: reset.addingTimeInterval(65))
        try await waitUntil { f.fetcher.callCount == 2 && !vm.isFetchingQuota }
        vm.handlePeriodicTick(now: reset.addingTimeInterval(125))
        #expect(f.fetcher.callCount == 2)
        f.fetcher.enqueue(snapshot(reset.addingTimeInterval(370), fraction: 1, reset: nil))
        vm.handlePeriodicTick(now: reset.addingTimeInterval(370))
        try await waitUntil { f.manager.deliveredEventBatches.count == 1 }
        #expect(f.fetcher.callCount == 3)
    }

    @Test func periodicTickTriggersEvery30MinutesWhileEnabledAndNotWhenDisabled() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        vm.recomputeMetrics(now: now)
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil))
        try await fetch(vm)
        vm.handlePeriodicTick(now: now.addingTimeInterval(1790))
        #expect(f.fetcher.callCount == 1)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1801), fraction: 1, reset: nil))
        vm.handlePeriodicTick(now: now.addingTimeInterval(1801))
        try await waitUntil { f.fetcher.callCount == 2 && !vm.isFetchingQuota }
        vm.setWeeklyResetNotifications(enabled: false)
        vm.handlePeriodicTick(now: now.addingTimeInterval(3602))
        try await Task.sleep(for: .milliseconds(30))
        #expect(f.fetcher.callCount == 2)
    }

    @Test func wakeDuringAnotherFetchWaitsThenForcesFreshAttempt() async throws {
        let f = Fixture(delay: 0.03)
        let vm = f.model()
        let now = Date()
        _ = f.store.evaluate(snapshot(now.addingTimeInterval(-120), fraction: 0.4, reset: now.addingTimeInterval(-60)))
        f.fetcher.enqueue(nil, live: false)
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil))
        vm.refreshQuota(force: true)
        try await waitUntil { f.fetcher.callCount == 1 }
        vm.handleWakeOrUnlockEvent()
        try await waitUntil { f.manager.deliveredEventBatches.count == 1 }
        #expect(f.fetcher.callCount == 2)
        #expect(f.fetcher.maximumConcurrent == 1)
    }

    @Test func wakeRetriesAreBoundedAndNewWakeCancelsOldSequence() async throws {
        let f = Fixture()
        let vm = f.model(retries: [0.04, 0.04])
        let now = Date()
        vm.handleWakeOrUnlockEvent(now: now)
        try await waitUntil { f.fetcher.callCount == 1 && !vm.isFetchingQuota }
        vm.handleWakeOrUnlockEvent(now: now.addingTimeInterval(1))
        try await waitUntil { f.fetcher.callCount >= 4 }
        try await Task.sleep(for: .milliseconds(120))
        #expect(f.fetcher.callCount == 4) // one old attempt + three new attempts
        #expect(f.fetcher.maximumConcurrent == 1)
    }

    @Test func wakeBurstAfterImmediateSuccessStillCoalesces() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil))
        vm.handleWakeOrUnlockEvent(now: now)
        try await waitUntil { f.fetcher.callCount == 1 && !vm.isFetchingQuota }
        vm.handleWakeOrUnlockEvent(now: now.addingTimeInterval(0.02))
        try await Task.sleep(for: .milliseconds(80))
        #expect(f.fetcher.callCount == 1)
    }

    @Test func failedPeriodicFetchWaitsThirtyMinutesBeforeRetry() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        f.fetcher.enqueue(snapshot(now, fraction: 1, reset: nil))
        try await fetch(vm)
        vm.handlePeriodicTick(now: now.addingTimeInterval(1801))
        try await waitUntil { f.fetcher.callCount == 2 && !vm.isFetchingQuota }
        vm.handlePeriodicTick(now: now.addingTimeInterval(1861))
        try await Task.sleep(for: .milliseconds(20))
        #expect(f.fetcher.callCount == 2)
        vm.handlePeriodicTick(now: now.addingTimeInterval(3602))
        try await waitUntil { f.fetcher.callCount == 3 && !vm.isFetchingQuota }
    }

    @Test func disposingViewModelCancelsSleepingWakeRetry() async throws {
        let f = Fixture()
        var vm: TrackerViewModel? = f.model(retries: [0.1, 0.1])
        weak var released = vm
        vm?.handleWakeOrUnlockEvent()
        try await waitUntil { f.fetcher.callCount == 1 && vm?.isFetchingQuota == false }
        vm = nil
        #expect(released == nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(f.fetcher.callCount == 1)
    }

    @Test func permissionDeniedAndUnavailableAreExposedToSettings() async throws {
        for state in [NotificationAuthorizationState.denied, .unavailable] {
            let f = Fixture(state: state)
            let vm = f.model()
            vm.refreshNotificationAuthorizationStatus()
            try await waitUntil { vm.notificationAuthorizationState == state }
        }
    }
}
