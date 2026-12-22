import Foundation
import Testing
@testable import Graviton

@Suite("TrackerViewModel lifecycle notifications")
@MainActor
struct TrackerViewModelLifecycleTests {
    @Test("Background calendar changes reach the main actor", arguments: [
        Notification.Name.NSCalendarDayChanged,
        Notification.Name.NSSystemClockDidChange,
        Notification.Name.NSSystemTimeZoneDidChange
    ])
    func backgroundCalendarChange(_ name: Notification.Name) async throws {
        let center = NotificationCenter()
        var received = false
        let observation = TrackerViewModel.observeCalendarChanges(in: center) {
            MainActor.preconditionIsolated()
            received = true
        }
        defer { observation.cancel() }

        // Match the background delivery of macOS's midnight notification.
        DispatchQueue.global().async {
            #expect(!Thread.isMainThread)
            center.post(name: name, object: nil)
        }

        for _ in 0..<400 {
            if received { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(received)
    }
}
