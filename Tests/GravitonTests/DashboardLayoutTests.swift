import AppKit
import SwiftUI
import Testing
@testable import Graviton

@MainActor
struct DashboardLayoutTests {
    @Test("Dashboard controls stay inside the menu bar window")
    func dashboard() {
        for tab in AppViewTab.allCases {
            checkLayout(tab: tab)
        }
    }

    @Test("Settings display mode stays inside its card with large usage totals")
    func settings() throws {
        let tracker = TrackerViewModel(startBackgroundServices: false)
        let now = Date()
        let date = tracker.selectedPeriod.dateInterval(now: now)?.start ?? now
        tracker.allSteps = [TokenStep(
            stepIndex: 1, sessionId: "test", date: date, inputTokens: 123_456_789,
            cacheReadTokens: 0, outputTokens: 0, cost: 12345.67,
            surface: tracker.selectedSurface == .all ? .desktop : tracker.selectedSurface
        )]
        tracker.recomputeMetrics(now: now)
        #expect(tracker.totalTokens == 123_456_789)
        tracker.isShowingSettings = true
        let host = layout(tracker)
        let picker = try #require(segmentedControls(in: host).first)
        let frame = picker.convert(picker.bounds, to: host)
        #expect(host.bounds.insetBy(dx: 14, dy: 0).contains(frame))
    }

    private func checkLayout(tab: AppViewTab) {
        let tracker = TrackerViewModel(startBackgroundServices: false)
        tracker.currentView = tab
        let host = layout(tracker)

        let controls = segmentedControls(in: host)
        #expect(controls.map(\.segmentCount).sorted() == (tab == .history ? [4, 4] : [4, 4, 5]))
        for control in controls {
            let frame = control.convert(control.bounds, to: host)
            // Older AppKit versions draw a two-point bezel outside the 14-point content inset.
            #expect(host.bounds.insetBy(dx: 12, dy: 0).contains(frame), "\(tab) control exceeds the dashboard margins")
        }
    }

    private func layout(_ tracker: TrackerViewModel) -> NSView {
        let host = NSHostingView(rootView: DashboardView(tracker: tracker))
        host.frame = NSRect(x: 0, y: 0, width: 380, height: 620)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func segmentedControls(in view: NSView) -> [NSSegmentedControl] {
        if let control = view as? NSSegmentedControl { return [control] }
        return view.subviews.flatMap { segmentedControls(in: $0) }
    }
}
