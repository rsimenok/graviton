//
//  WeeklyQuotaResetStoreTests.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import Testing
@testable import Graviton

@Suite("Weekly quota reset store")
struct WeeklyQuotaResetStoreTests {
    private let reset = Date(timeIntervalSince1970: 1_797_246_000) // 2026-12-14 11:00 UTC
    private let week: TimeInterval = 7 * 86400
    private func withFile(_ body: (URL) throws -> Void) rethrows {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("state.json"))
    }
    private func snapshot(_ at: Date, _ fraction: Double, _ resetTime: Date?, names: [String] = ["Gemini Models"]) -> QuotaSnapshot {
        QuotaSnapshot(fetchedAt: at, groups: names.map { name in
            QuotaGroup(name: name, buckets: [QuotaBucket(id: "weekly", name: "Weekly", window: "weekly", remainingFraction: fraction, resetTime: resetTime)])
        })
    }
    @Test func firstObservationIsSilent() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(-86400), 0.43, reset)).isEmpty)
            #expect(store.earliestKnownResetTime() == reset)
        }
    }
    @Test func scheduledRolloverIntoIdleFull() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-86400), 0.43, reset))
            let events = store.evaluate(snapshot(reset.addingTimeInterval(3600), 1, Date(timeIntervalSince1970: 0)))
            #expect(events == [WeeklyResetEvent(groupID: "Gemini Models", groupName: "Gemini Models", remainingFraction: 1, resetTime: nil)])
            #expect(store.earliestKnownResetTime() == nil)
        }
    }
    @Test func idleFullToActiveCycleDoesNotDoubleNotify() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-86400), 0.43, reset))
            #expect(store.evaluate(snapshot(reset, 1, nil)).count == 1)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(60), 1, nil)).isEmpty)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(120), 0.95, reset.addingTimeInterval(week))).isEmpty)
            #expect(store.earliestKnownResetTime() == reset.addingTimeInterval(week))
        }
    }
    @Test func scheduledRolloverIntoActiveCycle() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-86400), 0.20, reset))
            let next = reset.addingTimeInterval(week)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(10800), 0.92, next)) == [WeeklyResetEvent(groupID: "Gemini Models", groupName: "Gemini Models", remainingFraction: 0.92, resetTime: next)])
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(10900), 0.85, next)).isEmpty)
        }
    }
    @Test func earlyUnscheduledResetToIdleFull() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-4 * 86400), 0.4, reset))
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(-3 * 86400), 0.999, Date(timeIntervalSince1970: 1))).count == 1)
        }
    }
    @Test func earlyUnscheduledResetWithResetTimeJump() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-4 * 86400), 0.4, reset))
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(-3 * 86400), 0.98, reset.addingTimeInterval(4 * 86400))).count == 1)
        }
    }
    @Test func minorBalanceFluctuationOrSmallDriftDoesNotNotify() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-86400), 0.4, reset))
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(-86000), 0.45, reset)).isEmpty)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(-85000), 0.50, reset.addingTimeInterval(3600))).isEmpty)
        }
    }
    @Test func delayedBackendMetadataAcrossResetBoundary() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-86400), 0.4, reset))
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(120), 0.4, reset.addingTimeInterval(-60))).isEmpty)
            #expect(store.earliestKnownResetTime() == reset)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(300), 1, nil)).count == 1)
        }
    }
    @Test func persistsAcrossDaysAndRestartsAndCombinesMultiGroupReset() {
        withFile { url in
            let groups = ["Gemini Models", "Claude and GPT models"]
            _ = WeeklyQuotaResetStore(customFileURL: url).evaluate(snapshot(reset.addingTimeInterval(-4 * 86400), 0.4, reset, names: groups))
            let store = WeeklyQuotaResetStore(customFileURL: url)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(2 * 86400), 1, nil, names: groups)).map(\.groupName) == groups)
            #expect(WeeklyQuotaResetStore(customFileURL: url).evaluate(snapshot(reset.addingTimeInterval(3 * 86400), 1, nil, names: groups)).isEmpty)
        }
    }
    @Test func outOfOrderSnapshotsAndDuplicateGroupIDsIgnored() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            let at = reset.addingTimeInterval(-1000)
            _ = store.evaluate(snapshot(at, 0.4, reset))
            #expect(store.evaluate(snapshot(at, 1, nil)).isEmpty)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(-1), 1, nil)).isEmpty)
            #expect(store.evaluate(snapshot(reset, 1, nil, names: ["Gemini Models", "Gemini Models"])).isEmpty)
            #expect(store.earliestKnownResetTime() == reset)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(1), 1, nil)).count == 1)
        }
    }
    @Test func corruptStateFileRecoversSilently() throws {
        try withFile { url in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not valid json".utf8).write(to: url)
            let store = WeeklyQuotaResetStore(customFileURL: url)
            #expect(store.evaluate(snapshot(reset, 1, nil)).isEmpty)
            #expect(store.earliestKnownResetTime() == nil)
        }
    }
    @Test(arguments: [false, true])
    func expiredCycleEchoDoesNotRepeatConfirmedReset(_ idle: Bool) {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-60), 0.4, reset))
            let next = idle ? nil : reset.addingTimeInterval(week)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(60), idle ? 1 : 0.9, next)).count == 1)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(120), 0.4, reset)).isEmpty)
            #expect(store.earliestKnownResetTime() == next)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(180), idle ? 1 : 0.9, next)).isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func earlyResetDoesNotRepeatWhenPreviousFutureCycleIsEchoed(_ idle: Bool) {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            let at = reset.addingTimeInterval(-86400)
            _ = store.evaluate(snapshot(at, 0.4, reset))
            let next = idle ? nil : reset.addingTimeInterval(week)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(60), idle ? 1 : 0.9, next)).count == 1)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(120), 0.4, reset)).isEmpty)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(180), idle ? 1 : 0.9, next)).isEmpty)
        }
    }

    @Test func silentBaselineSurvivesRestartAndDelayedMetadata() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-60), 0.4, reset))
            store.beginSilentBaseline()
            let reloaded = WeeklyQuotaResetStore(customFileURL: url)
            #expect(reloaded.evaluate(snapshot(reset.addingTimeInterval(60), 0.4, reset)).isEmpty)
            #expect(WeeklyQuotaResetStore(customFileURL: url).evaluate(snapshot(reset.addingTimeInterval(120), 1, nil)).isEmpty)
            let next = WeeklyQuotaResetStore(customFileURL: url)
            #expect(next.evaluate(snapshot(reset.addingTimeInterval(180), 0.95, reset.addingTimeInterval(week))).isEmpty)
            #expect(next.evaluate(snapshot(reset.addingTimeInterval(week + 60), 1, nil)).count == 1)
        }
    }

    @Test func retiredGroupsKeepHistoryWithoutSchedulingExpiredChecks() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-60), 0.4, reset, names: ["Gemini Models", "Gemini 4 Argon"]))
            let next = reset.addingTimeInterval(week)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(60), 0.9, next))
            #expect(store.earliestKnownResetTime() == next)
            let reloaded = WeeklyQuotaResetStore(customFileURL: url)
            #expect(reloaded.earliestKnownResetTime() == next)
            // An out-of-order response containing only the retired group cannot restore scheduling.
            _ = reloaded.evaluate(snapshot(reset.addingTimeInterval(-30), 0.4, reset, names: ["Gemini 4 Argon"]))
            #expect(reloaded.earliestKnownResetTime() == next)
            #expect(reloaded.evaluate(snapshot(reset.addingTimeInterval(120), 1, nil, names: ["Gemini 4 Argon"])).map(\.groupName) == ["Gemini 4 Argon"])
            #expect(reloaded.earliestKnownResetTime() == nil)
        }
    }

    @Test func fiveHourBucketsAndMissingWeeklyMetadataDoNotInventResets() {
        withFile { url in
            let store = WeeklyQuotaResetStore(customFileURL: url)
            _ = store.evaluate(snapshot(reset.addingTimeInterval(-1000), 0.4, reset))
            #expect(store.evaluate(snapshot(reset, 0.5, nil)).isEmpty)
            #expect(store.earliestKnownResetTime() == reset)
            let fiveHour = QuotaSnapshot(fetchedAt: reset, groups: [QuotaGroup(name: "Other", buckets: [QuotaBucket(id: "5h", name: "5h", window: "5h", remainingFraction: 1)])])
            #expect(store.evaluate(fiveHour).isEmpty)
            #expect(store.evaluate(snapshot(reset.addingTimeInterval(60), 1, nil)).count == 1)
        }
    }
}
