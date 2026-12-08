//
//  WeeklyResetNotificationManagerTests.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import Testing
@testable import Graviton

@Suite("Weekly reset notifications")
struct WeeklyResetNotificationManagerTests {
    private func event(_ name: String, _ fraction: Double) -> WeeklyResetEvent {
        WeeklyResetEvent(groupID: name, groupName: name, remainingFraction: fraction, resetTime: nil)
    }
    @Test func singleGroupCopyFormatting() {
        #expect(WeeklyResetNotificationContent.title() == "Weekly Quota Reset")
        #expect(WeeklyResetNotificationContent.body(for: [event("Gemini Models", 1)]) == "Gemini Models weekly limit has reset (100% remaining).")
        #expect(WeeklyResetNotificationContent.body(for: [event("Gemini Models", 0.924)]) == "Gemini Models weekly limit has reset (92% remaining).")
        #expect(WeeklyResetNotificationContent.body(for: []).isEmpty)
    }
    @Test func twoGroupsCopyFormatting() {
        #expect(WeeklyResetNotificationContent.body(for: [event("Gemini Models", 1), event("Claude and GPT models", 0.95)]) == "Gemini Models (100%) and Claude and GPT models (95%) weekly limits have reset.")
    }
    @Test func threeOrMoreGroupsCopyFormatting() {
        #expect(WeeklyResetNotificationContent.body(for: [event("Group A", 1), event("Group B", 0.9), event("Group C", 1)]) == "Group A (100%), Group B (90%), and Group C (100%) weekly limits have reset.")
    }
    @Test func productionManagerSafeWhenUnpackaged() async {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        let manager = WeeklyResetNotificationManager.shared
        #expect(!manager.isAvailable)
        #expect(await manager.authorizationState() == .unavailable)
        #expect(await manager.requestAuthorizationIfNeeded() == .unavailable)
        await manager.deliverResetNotification(for: [event("Gemini Models", 1)])
    }
}
