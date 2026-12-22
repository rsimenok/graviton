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

    @Test("Dismissing an update frees the banner space without removing the Settings link")
    func updateBanner() async throws {
        let suite = "DashboardLayoutTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = AppUpdates(installed: "1.0.0", defaults: defaults) { AppRelease(tag: "v1.10.0") }
        await updates.check()?.value
        let tracker = TrackerViewModel(startBackgroundServices: false, userDefaults: defaults, installedVersion: "1.0.0")
        #expect(tracker.updates.banner?.tag == "v1.10.0")
        func pickerOffset() throws -> CGFloat {
            let host = layout(tracker)
            let picker = try #require(segmentedControls(in: host).first)
            let frame = picker.convert(picker.bounds, to: host)
            #expect(host.bounds.insetBy(dx: 12, dy: 0).contains(frame))
            return host.isFlipped ? frame.minY : host.bounds.maxY - frame.maxY
        }
        let withBanner = try pickerOffset()
        tracker.updates.dismiss()
        let withoutBanner = try pickerOffset()
        #expect(withBanner > withoutBanner)
        tracker.isShowingSettings = true
        #expect(tracker.updates.available?.tag == "v1.10.0")
        _ = try pickerOffset()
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

    @Test("Each period segment updates the dashboard selection")
    func selectPeriod() throws {
        let tracker = TrackerViewModel(startBackgroundServices: false)
        let original = tracker.selectedPeriod
        defer { tracker.selectedPeriod = original }
        let host = layout(tracker)
        let picker = try #require(segmentedControls(in: host).first { $0.segmentCount == 5 })
        #expect(picker.label(forSegment: picker.selectedSegment) == original.rawValue)
        for (index, period) in TimePeriod.allCases.enumerated() {
            picker.selectedSegment = index
            picker.sendAction(picker.action, to: picker.target)
            #expect(tracker.selectedPeriod == period)
        }
    }

    private func checkLayout(tab: AppViewTab) {
        let tracker = TrackerViewModel(startBackgroundServices: false)
        tracker.currentView = tab
        let host = layout(tracker)

        let controls = segmentedControls(in: host)
        #expect(controls.map(\.segmentCount).sorted() == (tab == .history ? [4, 4] : [4, 4, 5]))
        if let period = controls.first(where: { $0.segmentCount == 5 }) {
            #expect(period.controlSize == .regular)
            #expect(period.bounds.height >= 22)
            #expect((0..<period.segmentCount).map { period.label(forSegment: $0) } == TimePeriod.allCases.map(\.rawValue))
        }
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
