import Foundation
import Testing
@testable import Graviton

struct AppUpdateTests {
    @Test func comparesNumericVersions() throws {
        let release = try #require(AppRelease(tag: "v1.10.0"))
        #expect(release.isNewer(than: "1.9.9"))
        #expect(!release.isNewer(than: "1.10.0"))
        #expect(!release.isNewer(than: "2.0.0"))
        #expect(!release.isNewer(than: "unknown"))
        #expect(release.url.absoluteString == "https://github.com/rsimenok/graviton/releases/tag/v1.10.0")
    }

    @Test(arguments: ["v1.2", "v1..2", "v1.2.3-beta", "v1.2.3/other", "v-1.0.0", "v1.2.3.4"])
    func ignoresInvalidTags(_ tag: String) {
        #expect(AppRelease(tag: tag) == nil)
    }

    @Test func onlyPublishedStableReleases() throws {
        let stable = Data(#"{"tag_name":"v1.2.3","draft":false,"prerelease":false}"#.utf8)
        let draft = Data(#"{"tag_name":"v1.2.3","draft":true,"prerelease":false}"#.utf8)
        let preview = Data(#"{"tag_name":"v1.2.3","draft":false,"prerelease":true}"#.utf8)
        #expect(try AppRelease.decode(stable)?.tag == "v1.2.3")
        #expect(try AppRelease.decode(draft) == nil)
        #expect(try AppRelease.decode(preview) == nil)
    }
}

@MainActor
struct AppUpdateTestsForPreferences {
    private let suite = "AppUpdateTests.\(UUID())"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    @Test func dismissalSurvivesRestartButNotANewerRelease() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = AppUpdates(installed: "1.1.5", defaults: defaults) { AppRelease(tag: "v1.2.0") }
        await updates.check()?.value
        #expect(updates.banner?.tag == "v1.2.0")
        updates.dismiss()
        #expect(updates.banner == nil)
        #expect(updates.available?.tag == "v1.2.0")

        let restart = AppUpdates(installed: "1.1.5", defaults: defaults) { AppRelease(tag: "v1.2.1") }
        #expect(restart.banner == nil)
        #expect(restart.available?.tag == "v1.2.0")
        await restart.check()?.value
        #expect(restart.banner?.tag == "v1.2.1")
        #expect(AppUpdates(installed: "1.2.1", defaults: defaults).available == nil)
    }

    @Test func failedCheckKeepsLastKnownUpdate() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = AppUpdates(installed: "1.0.0", defaults: defaults) { AppRelease(tag: "v2.0.0") }
        await updates.check()?.value
        let offline = AppUpdates(installed: "1.0.0", defaults: defaults) { throw URLError(.timedOut) }
        await offline.check()?.value
        #expect(offline.banner?.tag == "v2.0.0")
        let current = AppUpdates(installed: "1.0.0", defaults: defaults) { AppRelease(tag: "v1.0.0") }
        await current.check()?.value
        #expect(current.available == nil)
    }

    @Test func automaticChecksRunOncePerDayWithoutOverlap() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = AppUpdates(installed: "1.0.0", defaults: defaults) { AppRelease(tag: "v1.0.1") }
        let now = Date()
        let first = try #require(updates.check(now: now))
        #expect(updates.check(manual: true) == nil)
        await first.value
        #expect(updates.check(now: now.addingTimeInterval(86_399)) == nil)
        let next = try #require(updates.check(now: now.addingTimeInterval(86_400)))
        await next.value
        #expect(!updates.isChecking)
    }

    @Test func disabledChecksStillAllowManualLookup() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = AppUpdates(installed: "1.0.0", defaults: defaults)
        updates.automatic = false
        let restart = AppUpdates(installed: "1.0.0", defaults: defaults) { AppRelease(tag: "v2.0.0") }
        #expect(restart.check() == nil)
        await restart.check(manual: true)?.value
        #expect(restart.available?.tag == "v2.0.0")
        #expect(!restart.automatic)
        #expect(AppUpdates(installed: nil, defaults: defaults).check(manual: true) == nil)
    }
}
