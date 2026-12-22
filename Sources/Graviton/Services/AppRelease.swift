import Foundation

struct AppRelease: Equatable, Sendable {
    let tag: String
    private let components: [UInt]

    init?(tag: String) {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt($0) }
        guard numbers.count == 3, numbers.map(String.init).joined(separator: ".") == version else { return nil }
        self.tag = tag
        self.components = numbers
    }

    var url: URL {
        URL(string: "https://github.com/rsimenok/graviton/releases/tag/")!.appendingPathComponent(tag)
    }

    func isNewer(than installed: String) -> Bool {
        guard let current = AppRelease(tag: installed) else { return false }
        return current.components.lexicographicallyPrecedes(components)
    }

    static func decode(_ data: Data) throws -> AppRelease? {
        struct Release: Decodable {
            let tag_name: String
            let draft: Bool
            let prerelease: Bool
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard !release.draft, !release.prerelease else { return nil }
        return AppRelease(tag: release.tag_name)
    }

    static func latest() async throws -> AppRelease? {
        let url = URL(string: "https://api.github.com/repos/rsimenok/graviton/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Graviton", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try decode(data)
    }
}
