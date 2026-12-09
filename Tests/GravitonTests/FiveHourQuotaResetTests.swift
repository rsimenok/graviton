//
//  FiveHourQuotaResetTests.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import Testing
@testable import Graviton

@Suite("Five-hour quota resets")
struct FiveHourQuotaResetTests {
    private let at = Date(timeIntervalSince1970: 1_797_246_000)
    private func withFiles(_ body: (URL, URL) throws -> Void) rethrows {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("weekly.json"), dir.appendingPathComponent("five-hour.json"))
    }
    private func snapshot(_ time: Date, fiveHourReset: Date?, fraction: Double = 1) -> QuotaSnapshot {
        QuotaSnapshot(fetchedAt: time, groups: [QuotaGroup(name: "Gemini Models", buckets: [
            QuotaBucket(id: "weekly", name: "Weekly", window: "weekly", remainingFraction: 0.4, resetTime: at.addingTimeInterval(7 * 86400)),
            QuotaBucket(id: "5h", name: "5-Hour", window: "5h", remainingFraction: fraction, resetTime: fiveHourReset)
        ])])
    }

    @Test func fiveHourRolloverIsIndependentAndPersistsAcrossRestart() {
        withFiles { weeklyURL, fiveHourURL in
            let weekly = QuotaResetStore(customFileURL: weeklyURL)
            let fiveHour = QuotaResetStore(customFileURL: fiveHourURL, window: .fiveHour)
            let initial = snapshot(at, fiveHourReset: at.addingTimeInterval(3600), fraction: 0.2)
            #expect(weekly.evaluate(initial).isEmpty)
            #expect(fiveHour.evaluate(initial).isEmpty)
            #expect(fiveHour.earliestKnownResetTime() == at.addingTimeInterval(3600))
            #expect(weekly.earliestKnownResetTime() == at.addingTimeInterval(7 * 86400))
            let reset = snapshot(at.addingTimeInterval(3660), fiveHourReset: Date(timeIntervalSince1970: 0))
            #expect(weekly.evaluate(reset).isEmpty)
            #expect(fiveHour.evaluate(reset).map(\.groupName) == ["Gemini Models"])
            let restored = QuotaResetStore(customFileURL: fiveHourURL, window: .fiveHour)
            #expect(restored.earliestKnownResetTime() == nil)
            #expect(restored.evaluate(snapshot(at.addingTimeInterval(3700), fiveHourReset: nil)).isEmpty)
            let active = snapshot(at.addingTimeInterval(3800), fiveHourReset: at.addingTimeInterval(21800), fraction: 0.95)
            #expect(restored.evaluate(active).isEmpty)
            #expect(restored.earliestKnownResetTime() == at.addingTimeInterval(21800))
            #expect(QuotaResetStore(customFileURL: weeklyURL).earliestKnownResetTime() == at.addingTimeInterval(7 * 86400))
        }
    }

    @Test func weeklyBucketCannotSeedFiveHourDetector() {
        withFiles { _, url in
            let store = QuotaResetStore(customFileURL: url, window: .fiveHour)
            let weeklyOnly = QuotaSnapshot(fetchedAt: at, groups: [QuotaGroup(name: "Gemini Models", buckets: [
                QuotaBucket(id: "weekly", name: "Weekly", window: "weekly", remainingFraction: 0.2, resetTime: at)
            ])])
            #expect(store.evaluate(weeklyOnly).isEmpty)
            #expect(store.earliestKnownResetTime() == nil)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(1), fiveHourReset: nil)).isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func earlyFiveHourResetAndConsumedMetadataDoNotRepeat(_ idle: Bool) {
        withFiles { _, url in
            let store = QuotaResetStore(customFileURL: url, window: .fiveHour)
            let old = at.addingTimeInterval(7200)
            _ = store.evaluate(snapshot(at, fiveHourReset: old, fraction: 0.2))
            let next = idle ? nil : at.addingTimeInterval(18060)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(60), fiveHourReset: next, fraction: idle ? 1 : 0.9)).count == 1)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(120), fiveHourReset: old, fraction: 0.2)).isEmpty)
            #expect(store.evaluate(snapshot(at.addingTimeInterval(180), fiveHourReset: next, fraction: idle ? 1 : 0.9)).isEmpty)
        }
    }

    @Test func fiveHourReenableBaselineSurvivesDelayedMetadataAndRestart() {
        withFiles { _, url in
            let store = QuotaResetStore(customFileURL: url, window: .fiveHour)
            _ = store.evaluate(snapshot(at, fiveHourReset: at.addingTimeInterval(60), fraction: 0.2))
            store.beginSilentBaseline()
            let restored = QuotaResetStore(customFileURL: url, window: .fiveHour)
            #expect(restored.evaluate(snapshot(at.addingTimeInterval(120), fiveHourReset: at.addingTimeInterval(60), fraction: 0.2)).isEmpty)
            #expect(restored.evaluate(snapshot(at.addingTimeInterval(180), fiveHourReset: nil)).isEmpty)
            #expect(restored.evaluate(snapshot(at.addingTimeInterval(240), fiveHourReset: at.addingTimeInterval(18240), fraction: 0.95)).isEmpty)
            #expect(restored.evaluate(snapshot(at.addingTimeInterval(18300), fiveHourReset: nil)).count == 1)
        }
    }

    @Test func fiveHourContentIdentifiesWindowAndGroups() {
        let gemini = WeeklyResetEvent(groupID: "Gemini Models", groupName: "Gemini Models", remainingFraction: 1, resetTime: nil)
        let claude = WeeklyResetEvent(groupID: "Claude and GPT models", groupName: "Claude and GPT models", remainingFraction: 0.95, resetTime: nil)
        #expect(QuotaResetNotificationContent.title(for: .fiveHour) == "5-Hour Quota Reset")
        #expect(QuotaResetNotificationContent.body(for: [gemini], window: .fiveHour) == "Gemini Models 5-hour limit has reset (100% remaining).")
        #expect(QuotaResetNotificationContent.body(for: [gemini, claude], window: .fiveHour) == "Gemini Models (100%) and Claude and GPT models (95%) 5-hour limits have reset.")
    }

    @Test func fiveHourDeliveryIsSafeOutsideAppBundle() async {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        let manager = QuotaResetNotificationManager.shared
        #expect(await manager.requestAuthorizationIfNeeded() == .unavailable)
        await manager.deliverResetNotification(for: [WeeklyResetEvent(groupID: "Gemini Models", groupName: "Gemini Models", remainingFraction: 1, resetTime: nil)], window: .fiveHour)
    }
}
