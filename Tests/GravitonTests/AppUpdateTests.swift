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
