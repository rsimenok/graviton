//
//  QuotaServiceOutcomeTests.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import Testing
@testable import Graviton

@Suite("QuotaService live outcome")
struct QuotaServiceOutcomeTests {
    private let json = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly","window":"weekly","remaining_fraction":0.8,"reset_time":"2026-12-14T11:00:00Z"}]}]}}}"#

    @Test func missingBinaryReturnsCachedFallback() async throws {
        let suite = "QuotaServiceOutcomeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = QuotaService(usageStore: WeeklyQuotaUsageStore(customFileURL: dir.appendingPathComponent("usage.json")), defaults: defaults, agyBinaryPathOverride: "")
        let baseline = try service.acceptLiveQuota(data: Data(json.utf8))
        let outcome = await service.fetchLiveQuotaOutcome()
        #expect(!outcome.isLive)
        #expect(outcome.snapshot?.fetchedAt == baseline.fetchedAt)
        #expect(outcome.snapshot?.groups.first?.name == "Gemini Models")
    }

    @Test(arguments: ["success", "invalid", "exitFailure", "launchFailure"])
    func onlySuccessfulLiveResponseIsMarkedLive(_ mode: String) async throws {
        let suite = "QuotaServiceOutcomeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let binary = dir.appendingPathComponent("agy")
        if mode != "launchFailure" {
            let script = mode == "success" ? "#!/bin/sh\ncat <<'JSON'\n\(json)\nJSON\n" : "#!/bin/sh\necho invalid\nexit \(mode == "exitFailure" ? 1 : 0)\n"
            try Data(script.utf8).write(to: binary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        }
        let service = QuotaService(usageStore: WeeklyQuotaUsageStore(customFileURL: dir.appendingPathComponent("usage.json")), defaults: defaults, agyBinaryPathOverride: binary.path)
        let baseline = try service.acceptLiveQuota(data: Data(json.utf8))
        let outcome = await service.fetchLiveQuotaOutcome()
        #expect(outcome.isLive == (mode == "success"))
        #expect(outcome.snapshot?.groups.first?.weeklyBucket?.remainingFraction == 0.8)
        if mode != "success" { #expect(outcome.snapshot?.fetchedAt == baseline.fetchedAt) }
    }
}
