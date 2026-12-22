import SwiftUI
import AppKit

extension View {
    @ViewBuilder
    func dashboardPicker() -> some View {
        let picker = self.pickerStyle(.segmented).labelsHidden()
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            picker.buttonSizing(.flexible)
        } else {
            picker
        }
        #else
        picker
        #endif
    }
}

/// SwiftUI's equal-width segments would size every period for the longest label.
/// AppKit can divide the available width according to the individual labels.
private struct PeriodPicker: NSViewRepresentable {
    @Binding var selection: TimePeriod

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: TimePeriod.allCases.map(\.rawValue),
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.selectPeriod(_:))
        )
        control.segmentDistribution = .fill
        control.setAccessibilityLabel("Period")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        control.selectedSegment = TimePeriod.allCases.firstIndex(of: selection) ?? -1
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let size = nsView.intrinsicContentSize
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<TimePeriod>

        init(selection: Binding<TimePeriod>) {
            self.selection = selection
        }

        @objc func selectPeriod(_ control: NSSegmentedControl) {
            let index = control.selectedSegment
            guard TimePeriod.allCases.indices.contains(index) else { return }
            selection.wrappedValue = TimePeriod.allCases[index]
        }
    }
}

public struct DashboardView: View {
    @ObservedObject var tracker: TrackerViewModel

    public init(tracker: TrackerViewModel) {
        self.tracker = tracker
    }

    public var body: some View {
        ZStack {
            if tracker.isShowingSettings {
                SettingsSheet(tracker: tracker, onClose: {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        tracker.isShowingSettings = false
                    }
                })
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)
                ))
            } else {
                mainDashboardContent
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
            }
        }
        .frame(width: 380, height: 620)
        .background(DashboardTheme.panel)
        .background(FocusRingCleaner())
        .focusEffectDisabled()
        .animation(.easeInOut(duration: 0.18), value: tracker.isShowingSettings)
        .onAppear {
            tracker.handleWindowOpened()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            tracker.handleWindowOpened()
            if let window = notification.object as? NSWindow {
                DispatchQueue.main.async {
                    FocusRingCleanerHelper.cleanFocusRings(in: window)
                }
            }
        }
    }

    @ViewBuilder
    private var mainDashboardContent: some View {
        VStack(spacing: 0) {
            // Pinned Top Controls
            VStack(spacing: 7) {
                // Header Bar
                HStack {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("Graviton")
                            .font(.system(size: 14, weight: .bold))
                        Text("Antigravity Token & Cost Monitor")
                            .font(.system(size: 10))
                            .foregroundColor(DashboardTheme.detail)
                    }

                    Spacer()

                    // Quick Toggle for Menu Bar display mode (Tokens vs Cost)
                    Button(action: {
                        if tracker.displayMode == .tokens {
                            tracker.displayMode = .cost
                        } else {
                            tracker.displayMode = .tokens
                        }
                    }) {
                        HStack(spacing: 3) {
                            Image(systemName: "brain.fill")
                                .font(.system(size: 8))
                            Text(tracker.displayMode == .cost ? "Cost" : "Tokens")
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.08))
                        .cornerRadius(5)
                        .foregroundColor(.primary)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help("Toggle menu bar title between Tokens and Cost")

                    if tracker.isScanning {
                        ProgressView()
                            .scaleEffect(0.6)
                            .frame(width: 16, height: 16)
                    } else {
                        Button(action: { tracker.refresh(forceQuota: true) }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(DashboardTheme.detail)
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .help("Refresh now")
                    }

                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            tracker.isShowingSettings = true
                        }
                    }) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(DashboardTheme.detail)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help("Settings")
                }

                if let release = tracker.updates.banner {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.up.circle.fill")
                            .foregroundColor(DashboardTheme.positive)
                        Text("Graviton \(release.tag) is available")
                            .foregroundColor(DashboardTheme.heading)
                            .lineLimit(1)
                        Spacer()
                        Link("View ↗", destination: release.url)
                            .foregroundColor(DashboardTheme.link)
                            .help("View release on GitHub")
                        Button(action: tracker.updates.dismiss) {
                            Image(systemName: "xmark")
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                                .foregroundColor(DashboardTheme.detail)
                        }
                        .accessibilityLabel("Dismiss this update")
                        .help("Dismiss this update")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.leading, 9)
                    .padding(.trailing, 4)
                    .padding(.vertical, 3)
                    .dashboardCard(cornerRadius: 7)
                }

                // 1. Top-Level Lens Switcher (Overview | Models | Sessions)
                Picker("Lens", selection: $tracker.currentView) {
                    ForEach(AppViewTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .dashboardPicker()
                .focusable(false)

                // 2. Surface Selector (All | 2.0 | CLI | IDE)
                Picker("Surface", selection: $tracker.selectedSurface) {
                    ForEach(AppSurface.allCases) { surface in
                        Text(surface.shortLabel).tag(surface)
                    }
                }
                .dashboardPicker()
                .focusable(false)

                // 3. Period Selector (Today | Yesterday | This Week | This Month | All Time)
                if tracker.currentView != .history {
                    PeriodPicker(selection: $tracker.selectedPeriod)
                        .focusable(false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(.easeInOut(duration: 0.16), value: tracker.currentView)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)

            Divider()

            // Active View Lens (Fills middle area, pinned to top)
            Group {
                switch tracker.currentView {
                case .overview:
                    overviewView
                case .models:
                    ModelsView(tracker: tracker)
                        .padding(.top, 8)
                case .sessions:
                    SessionsListView(tracker: tracker)
                        .padding(.top, 8)
                case .history:
                    HistoryView(tracker: tracker)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()

            // Pinned Footer Bar
            HStack(spacing: 8) {
                Circle()
                    .fill(tracker.isPulsing ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)

                Text("Live file watcher active")
                    .font(.system(size: 10))
                    .foregroundColor(DashboardTheme.detail)

                Spacer()

                Button(action: {
                    NSApplication.shared.terminate(nil)
                }) {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DashboardTheme.detail)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Quit App")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Overview View
    @ViewBuilder
    private var overviewView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                // Surface Breakdown (Visible when "All" is active)
                if tracker.selectedSurface == .all {
                    SurfaceBreakdownView(tracker: tracker)
                }

                // Main Hero Card
                HeroStatsCard(
                    totalTokens: tracker.totalTokens,
                    totalCost: tracker.totalCost,
                    periodName: tracker.selectedPeriod.rawValue
                )
                .padding(.horizontal, 14)

                // Model Distribution Bar (Visible if model usage data exists)
                if !tracker.modelUsages.isEmpty {
                    ModelDistributionBar(tracker: tracker)
                        .padding(.horizontal, 14)
                }

                // 2x2 Metric Breakdown Cards
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        MetricCardView(
                            title: "Input Tokens",
                            value: TrackerViewModel.formatNumber(tracker.totalInputTokens),
                            subtitle: "Fresh context & prompt",
                            icon: "arrow.down.circle.fill",
                            iconColor: .blue
                        )

                        MetricCardView(
                            title: "Cache Read",
                            value: TrackerViewModel.formatNumber(tracker.totalCacheReadTokens),
                            subtitle: "Context cache hit",
                            icon: "sparkles",
                            iconColor: .purple,
                            badgeText: "75% off",
                            badgeTextColor: DashboardTheme.cache
                        )
                    }

                    HStack(spacing: 8) {
                        MetricCardView(
                            title: "Output Tokens",
                            value: TrackerViewModel.formatNumber(tracker.totalOutputTokens),
                            subtitle: "Reasoning & response",
                            icon: "arrow.up.circle.fill",
                            iconColor: .orange
                        )

                        MetricCardView(
                            title: "Cache Efficiency",
                            value: String(format: "%.1f%%", tracker.cacheHitPercentage),
                            subtitle: "Cached / prompt ratio",
                            icon: "leaf.fill",
                            iconColor: DashboardTheme.positive
                        )
                    }
                }
                .padding(.horizontal, 14)

                // Active Model Quota & Limits
                ActiveQuotaSummaryView(tracker: tracker)

                // Recent Sessions Section Preview
                RecentSessionsSection(tracker: tracker)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ActiveQuotaSummaryView: View {
    @ObservedObject var tracker: TrackerViewModel

    public init(tracker: TrackerViewModel) {
        self.tracker = tracker
    }

    public var body: some View {
        if let snapshot = tracker.quotaSnapshot, !snapshot.groups.isEmpty {
            Button(action: {
                tracker.currentView = .models
            }) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.blue)
                            Text("ACTIVE QUOTA & LIMITS")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(DashboardTheme.heading)
                                .tracking(0.5)
                        }

                        Spacer()

                        HStack(spacing: 3) {
                            Text("View all limits")
                                .font(.system(size: 9, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 7, weight: .bold))
                        }
                        .foregroundColor(DashboardTheme.link)
                    }

                    HStack(spacing: 12) {
                        ForEach(snapshot.groups) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(group.tintColor)
                                        .frame(width: 5, height: 5)
                                    Text(group.shortLabel)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.primary)
                                }

                                if let fiveH = group.fiveHourBucket, let wk = group.weeklyBucket {
                                    HStack(spacing: 3) {
                                        Text("5h: \(Int(fiveH.remainingPercent.rounded()))%")
                                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                                            .foregroundColor(fiveH.labelColor)

                                        Text("• Wk: \(Int(wk.remainingPercent.rounded()))%")
                                            .font(.system(size: 9, weight: .medium, design: .rounded))
                                            .foregroundColor(wk.labelColor)
                                    }
                                } else if let fiveH = group.fiveHourBucket {
                                    HStack(spacing: 3) {
                                        Text("5h: \(Int(fiveH.remainingPercent.rounded()))%")
                                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                                            .foregroundColor(fiveH.labelColor)
                                    }
                                } else if let wk = group.weeklyBucket {
                                    HStack(spacing: 3) {
                                        Text("Wk: \(Int(wk.remainingPercent.rounded()))%")
                                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                                            .foregroundColor(wk.labelColor)
                                    }
                                } else if let first = group.buckets.first {
                                    HStack(spacing: 3) {
                                        let prefix = first.window.isEmpty ? "" : "\(first.window): "
                                        Text("\(prefix)\(Int(first.remainingPercent.rounded()))%")
                                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                                            .foregroundColor(first.labelColor)
                                    }
                                }
                            }
                        }
                        Spacer()
                    }
                }
                .padding(9)
                .dashboardCard(cornerRadius: 8)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
        }
    }
}

public struct RecentSessionsSection: View {
    @ObservedObject var tracker: TrackerViewModel

    public init(tracker: TrackerViewModel) {
        self.tracker = tracker
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RECENT SESSIONS")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DashboardTheme.heading)
                    .tracking(0.5)

                Spacer()

                Button(action: {
                    tracker.currentView = .sessions
                }) {
                    Text("View all (\(tracker.filteredSessions.count)) →")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DashboardTheme.link)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)

            if tracker.filteredSessions.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 18))
                        .foregroundColor(.secondary.opacity(0.4))
                        .padding(.top, 4)
                    Text("No sessions recorded for \(tracker.selectedPeriod.rawValue.lowercased())")
                        .font(.system(size: 10))
                        .foregroundColor(DashboardTheme.detail)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 60)
            } else {
                VStack(spacing: 5) {
                    ForEach(tracker.filteredSessions.prefix(4)) { session in
                        SessionRowView(session: session)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }
}

public struct SessionsListView: View {
    @ObservedObject var tracker: TrackerViewModel

    public init(tracker: TrackerViewModel) {
        self.tracker = tracker
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let filter = tracker.selectedModelFilter {
                    HStack(spacing: 4) {
                        Text("Model filter:")
                            .font(.system(size: 10))
                            .foregroundColor(DashboardTheme.heading)

                        Button(action: { tracker.selectedModelFilter = nil }) {
                            HStack(spacing: 3) {
                                Text(filter)
                                    .font(.system(size: 9, weight: .semibold))
                                Image(systemName: "xmark")
                                    .font(.system(size: 7, weight: .bold))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.15))
                            .foregroundColor(DashboardTheme.link)
                            .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                        .help("Clear model filter")
                    }
                } else {
                    Text("SESSIONS IN THIS PERIOD")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(DashboardTheme.heading)
                        .tracking(0.5)
                }

                Spacer()

                Text("\(tracker.filteredSessions.count) active")
                    .font(.system(size: 10))
                    .foregroundColor(DashboardTheme.detail)
            }
            .padding(.horizontal, 14)

            if tracker.filteredSessions.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 26))
                        .foregroundColor(.secondary.opacity(0.4))
                    Text("No sessions recorded for \(tracker.selectedPeriod.rawValue.lowercased())")
                        .font(.system(size: 11))
                        .foregroundColor(DashboardTheme.detail)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(tracker.filteredSessions) { session in
                            SessionRowView(session: session)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

public struct SurfaceBreakdownView: View {
    @ObservedObject var tracker: TrackerViewModel

    private let surfaces: [AppSurface] = [.desktop, .cli, .ide]

    public init(tracker: TrackerViewModel) {
        self.tracker = tracker
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(surfaces) { surface in
                let metrics = tracker.surfaceMetrics(for: surface)

                Button(action: {
                    tracker.selectedSurface = surface
                }) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Image(systemName: surface.iconName)
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(surface.badgeColor)
                                .frame(width: 14, height: 14)
                                .background(surface.badgeColor.opacity(0.18))
                                .clipShape(RoundedRectangle(cornerRadius: 3))

                            Text(surface.shortLabel)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.primary)

                            Spacer()

                            Text("\(metrics.sessionsCount) ses")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundColor(DashboardTheme.detail)
                        }

                        Text(TrackerViewModel.formatCompact(metrics.tokens))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)

                        HStack {
                            Text(TrackerViewModel.formatCurrency(metrics.cost))
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundColor(DashboardTheme.positive)

                            Spacer()
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .dashboardCard(cornerRadius: 8, border: surface.badgeColor.opacity(0.35))
                }
                .buttonStyle(.plain)
                .help("Filter to \(surface.rawValue)")
            }
        }
        .padding(.horizontal, 14)
    }
}
