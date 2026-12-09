//
//  TrackerViewModelFiveHourResetTests.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import Testing
@testable import Graviton

private actor SuspendedWeeklyNotificationManager: QuotaResetNotificationManaging {
    nonisolated let isAvailable = true
    private var weeklyWaiter: CheckedContinuation<Void, Never>?
    private var windows: [QuotaResetWindow] = []
    var hasSuspendedWeeklyDelivery: Bool { weeklyWaiter != nil }
    var deliveredWindows: [QuotaResetWindow] { windows }
    func authorizationState() async -> NotificationAuthorizationState { .authorized }
    func requestAuthorizationIfNeeded() async -> NotificationAuthorizationState { .authorized }
    nonisolated func openSystemNotificationSettings() {}
    func deliverResetNotification(for events: [QuotaResetEvent], window: QuotaResetWindow) async {
        windows.append(window)
        if window == .weekly {
            await withCheckedContinuation { weeklyWaiter = $0 }
        }
    }
    func resumeWeeklyDelivery() {
        weeklyWaiter?.resume()
        weeklyWaiter = nil
    }
}

@Suite("TrackerViewModel five-hour reset alerts")
@MainActor
struct TrackerViewModelFiveHourResetTests {
    private final class Fixture {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "FiveHourResetTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let fetcher = MockQuotaFetcher()
        let manager: MockWeeklyResetNotificationManager
        let weekly: QuotaResetStore
        let fiveHour: QuotaResetStore
        init(weeklyEnabled: Bool = true, fiveHourEnabled: Bool? = nil, state: NotificationAuthorizationState = .authorized) {
            defaults = UserDefaults(suiteName: suite)!
            defaults.set(weeklyEnabled, forKey: "agy_weekly_reset_notifications_enabled")
            if let fiveHourEnabled { defaults.set(fiveHourEnabled, forKey: "agy_five_hour_reset_notifications_enabled") }
            manager = MockWeeklyResetNotificationManager(state: state)
            weekly = QuotaResetStore(customFileURL: dir.appendingPathComponent("weekly.json"))
            fiveHour = QuotaResetStore(customFileURL: dir.appendingPathComponent("five-hour.json"), window: .fiveHour)
        }
        deinit {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        @MainActor func model(notificationManager: (any QuotaResetNotificationManaging)? = nil) -> TrackerViewModel {
            TrackerViewModel(startBackgroundServices: false, pricing: NoNetworkPricing(),
                             weeklyUsageStore: WeeklyQuotaUsageStore(customFileURL: dir.appendingPathComponent("usage.json")),
                             quotaService: fetcher, weeklyResetStore: weekly, notificationManager: notificationManager ?? manager,
                             fiveHourResetStore: fiveHour, userDefaults: defaults,
                             wakeRetryDelays: [0.01, 0.01], wakeCoalesceInterval: 0.05)
        }
    }
    private func snapshot(_ at: Date, weeklyReset: Date?, fiveHourReset: Date?, weeklyRemaining: Double = 0.4, fiveHourRemaining: Double = 0.2) -> QuotaSnapshot {
        QuotaSnapshot(fetchedAt: at, groups: ["Gemini Models", "Claude and GPT models"].map {
            QuotaGroup(name: $0, buckets: [
                QuotaBucket(id: "weekly", name: "Weekly", window: "weekly", remainingFraction: weeklyRemaining, resetTime: weeklyReset),
                QuotaBucket(id: "5h", name: "5-Hour", window: "5h", remainingFraction: fiveHourRemaining, resetTime: fiveHourReset)
            ])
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

    @Test func fiveHourPreferenceDefaultsOnAndPersistsIndependently() async throws {
        let f = Fixture(weeklyEnabled: false)
        let vm = f.model()
        #expect(vm.isFiveHourResetNotificationsEnabled)
        #expect(!vm.isWeeklyResetNotificationsEnabled)
        #expect(f.manager.requestAuthorizationCallCount == 0)
        #expect(f.fetcher.callCount == 0)
        vm.setFiveHourResetNotifications(enabled: false)
        #expect(f.defaults.object(forKey: "agy_five_hour_reset_notifications_enabled") as? Bool == false)
        #expect(!f.model().isFiveHourResetNotificationsEnabled)
        #expect(!vm.isWeeklyResetNotificationsEnabled)
        vm.setFiveHourResetNotifications(enabled: true)
        #expect(f.model().isFiveHourResetNotificationsEnabled)
        #expect(!vm.isWeeklyResetNotificationsEnabled)
    }

    @Test func enablingFiveHourRequestsPermissionWithWeeklyOff() async throws {
        let f = Fixture(weeklyEnabled: false, fiveHourEnabled: false, state: .notDetermined)
        let vm = f.model()
        vm.setFiveHourResetNotifications(enabled: true)
        try await waitUntil { vm.notificationAuthorizationState == .authorized }
        #expect(f.manager.requestAuthorizationCallCount == 1)
        #expect(!vm.isWeeklyResetNotificationsEnabled)
    }

    @Test func liveFiveHourResetGroupsEventsAndIgnoresCachedFallback() async throws {
        let f = Fixture(weeklyEnabled: false)
        let vm = f.model()
        let now = Date()
        let weekly = now.addingTimeInterval(7 * 86400)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), weeklyReset: weekly, fiveHourReset: now.addingTimeInterval(-60)))
        try await fetch(vm)
        let reset = snapshot(now, weeklyReset: weekly, fiveHourReset: nil, fiveHourRemaining: 1)
        f.fetcher.enqueue(reset, live: false)
        try await fetch(vm)
        #expect(f.manager.deliveredWindows.isEmpty)
        f.fetcher.enqueue(reset)
        try await fetch(vm)
        #expect(f.manager.deliveredFiveHourBatches.map { $0.map(\.groupName) } == [["Gemini Models", "Claude and GPT models"]])
        #expect(f.manager.deliveredEventBatches.isEmpty)
    }

    @Test func simultaneousResetsHaveDistinctWindowNotificationsFromOneFetch() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        let old = now.addingTimeInterval(-60)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), weeklyReset: old, fiveHourReset: old))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now, weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        try await fetch(vm)
        #expect(f.fetcher.callCount == 2)
        #expect(f.manager.deliveredWindows == [.weekly, .fiveHour])
        #expect(f.manager.deliveredEventBatches.first?.count == 2)
        #expect(f.manager.deliveredFiveHourBatches.first?.count == 2)
    }

    @Test func disablingFiveHourKeepsWeeklyAlertsAndAdvancesFiveHourBaseline() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        let old = now.addingTimeInterval(-60)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), weeklyReset: old, fiveHourReset: old))
        try await fetch(vm)
        vm.setFiveHourResetNotifications(enabled: false)
        f.fetcher.enqueue(snapshot(now, weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        try await fetch(vm)
        #expect(f.manager.deliveredWindows == [.weekly])
        vm.setFiveHourResetNotifications(enabled: true)
        let next = now.addingTimeInterval(18000)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1), weeklyReset: nil, fiveHourReset: next, weeklyRemaining: 1))
        try await fetch(vm)
        #expect(f.manager.deliveredFiveHourBatches.isEmpty)
        f.fetcher.enqueue(snapshot(next.addingTimeInterval(1), weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        try await fetch(vm)
        #expect(f.manager.deliveredWindows == [.weekly, .fiveHour])
    }

    @Test func fiveHourReenableAfterOfflineGapSuppressesOldReset() async throws {
        let f = Fixture(weeklyEnabled: false)
        let vm = f.model()
        let now = Date()
        let old = now.addingTimeInterval(-60)
        let weekly = now.addingTimeInterval(7 * 86400)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), weeklyReset: weekly, fiveHourReset: old))
        try await fetch(vm)
        vm.setFiveHourResetNotifications(enabled: false)
        vm.setFiveHourResetNotifications(enabled: true)
        f.fetcher.enqueue(nil, live: false)
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now, weeklyReset: weekly, fiveHourReset: old))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1), weeklyReset: weekly, fiveHourReset: nil, fiveHourRemaining: 1))
        try await fetch(vm)
        #expect(f.manager.deliveredWindows.isEmpty)
    }

    @Test func periodicPollingWorksWithOnlyFiveHourEnabled() async throws {
        let f = Fixture(weeklyEnabled: false)
        let vm = f.model()
        let now = Date()
        f.fetcher.enqueue(snapshot(now, weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1801), weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        vm.handlePeriodicTick(now: now.addingTimeInterval(1801))
        try await waitUntil { f.fetcher.callCount == 2 && !vm.isFetchingQuota }
        vm.setFiveHourResetNotifications(enabled: false)
        vm.handlePeriodicTick(now: now.addingTimeInterval(3602))
        try await Task.sleep(for: .milliseconds(20))
        #expect(f.fetcher.callCount == 2)
    }

    @Test func bothDisabledSuppressTargetedAndPeriodicPolling() async throws {
        let f = Fixture(weeklyEnabled: false, fiveHourEnabled: false)
        let vm = f.model()
        let now = Date()
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), weeklyReset: now.addingTimeInterval(-60), fiveHourReset: now.addingTimeInterval(-60)))
        try await fetch(vm)
        vm.handlePeriodicTick(now: now)
        vm.handlePeriodicTick(now: now.addingTimeInterval(1801))
        try await Task.sleep(for: .milliseconds(20))
        #expect(f.fetcher.callCount == 1)
    }

    @Test func delayedWeeklyMetadataDoesNotBlockFiveHourTargetedCheck() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        let oldWeekly = now.addingTimeInterval(-60)
        let fiveHour = now.addingTimeInterval(120)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-1), weeklyReset: oldWeekly, fiveHourReset: fiveHour))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now, weeklyReset: oldWeekly, fiveHourReset: fiveHour))
        vm.handlePeriodicTick(now: now)
        try await waitUntil { f.fetcher.callCount == 2 && !vm.isFetchingQuota }
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(185), weeklyReset: oldWeekly, fiveHourReset: nil, fiveHourRemaining: 1))
        vm.handlePeriodicTick(now: now.addingTimeInterval(185))
        try await waitUntil { f.manager.deliveredFiveHourBatches.count == 1 }
        #expect(f.fetcher.callCount == 3)
        #expect(f.manager.deliveredEventBatches.isEmpty)
    }

    @Test(arguments: [false, true])
    func togglingFiveHourWhileWeeklyDeliveryWaitsDiscardsOldEvent(_ initiallyEnabled: Bool) async throws {
        let f = Fixture(fiveHourEnabled: initiallyEnabled)
        let manager = SuspendedWeeklyNotificationManager()
        let vm = f.model(notificationManager: manager)
        let now = Date()
        let old = now.addingTimeInterval(-60)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(-120), weeklyReset: old, fiveHourReset: old))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(now, weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        vm.refreshQuota(force: true)
        var suspended = false
        for _ in 0..<400 {
            if await manager.hasSuspendedWeeklyDelivery { suspended = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(suspended)
        if initiallyEnabled { vm.setFiveHourResetNotifications(enabled: false) }
        vm.setFiveHourResetNotifications(enabled: true)
        await manager.resumeWeeklyDelivery()
        try await waitUntil { !vm.isFetchingQuota }
        #expect(await manager.deliveredWindows == [.weekly])
        // Subsequent genuine cycles must still deliver after a silent current baseline.
        let next = now.addingTimeInterval(18000)
        f.fetcher.enqueue(snapshot(now.addingTimeInterval(1), weeklyReset: nil, fiveHourReset: next, weeklyRemaining: 1))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(next.addingTimeInterval(1), weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        try await fetch(vm)
        #expect(await manager.deliveredWindows == [.weekly, .fiveHour])
    }

    @Test func simultaneousTargetedChecksCoalesceIntoOneQuotaRequest() async throws {
        let f = Fixture()
        let vm = f.model()
        let now = Date()
        let reset = now.addingTimeInterval(120)
        f.fetcher.enqueue(snapshot(now, weeklyReset: reset, fiveHourReset: reset))
        try await fetch(vm)
        f.fetcher.enqueue(snapshot(reset.addingTimeInterval(65), weeklyReset: nil, fiveHourReset: nil, weeklyRemaining: 1, fiveHourRemaining: 1))
        vm.handlePeriodicTick(now: reset.addingTimeInterval(65))
        try await waitUntil { f.manager.deliveredWindows.count == 2 }
        #expect(f.fetcher.callCount == 2)
        #expect(f.fetcher.maximumConcurrent == 1)
        vm.handlePeriodicTick(now: reset.addingTimeInterval(125))
        #expect(f.fetcher.callCount == 2)
    }
}
