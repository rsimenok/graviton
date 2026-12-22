import Foundation
import Observation

@MainActor
@Observable
final class AppUpdates {
    private enum Key {
        static let automatic = "agy_automatic_update_checks"
        static let latest = "agy_latest_release"
        static let dismissed = "agy_dismissed_release"
    }

    let installed: String?
    private let defaults: UserDefaults
    private let lookup: () async throws -> AppRelease?
    private var lastAttempt: Date?
    private var dismissed: String?
    private(set) var available: AppRelease?
    private(set) var isChecking = false

    var automatic: Bool {
        didSet {
            defaults.set(automatic, forKey: Key.automatic)
            if automatic { check() }
        }
    }

    var banner: AppRelease? {
        available?.tag == dismissed ? nil : available
    }

    init(
        installed: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        defaults: UserDefaults = .standard,
        lookup: @escaping () async throws -> AppRelease? = AppRelease.latest
    ) {
        self.installed = installed
        self.defaults = defaults
        self.lookup = lookup
        automatic = defaults.object(forKey: Key.automatic) as? Bool ?? true
        dismissed = defaults.string(forKey: Key.dismissed)
        if let installed, let tag = defaults.string(forKey: Key.latest),
           let cached = AppRelease(tag: tag), cached.isNewer(than: installed) {
            available = cached
        }
    }

    func dismiss() {
        guard let available else { return }
        dismissed = available.tag
        defaults.set(available.tag, forKey: Key.dismissed)
    }

    @discardableResult
    func check(now: Date = Date(), manual: Bool = false) -> Task<Void, Never>? {
        guard let installed, !isChecking, manual || automatic else { return nil }
        if !manual, let lastAttempt, now.timeIntervalSince(lastAttempt) < 86_400 { return nil }

        lastAttempt = now
        isChecking = true
        return Task {
            defer { isChecking = false }
            // Preserve the last known release when GitHub is unavailable.
            guard let release = try? await lookup() else { return }
            available = release.isNewer(than: installed) ? release : nil
            defaults.set(available?.tag, forKey: Key.latest)
        }
    }
}
