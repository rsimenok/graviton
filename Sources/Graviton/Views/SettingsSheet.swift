import SwiftUI
import AppKit

public struct SettingsSheet: View {
    @ObservedObject var tracker: TrackerViewModel
    var onClose: () -> Void = {}

    public init(tracker: TrackerViewModel, onClose: @escaping () -> Void = {}) {
        self.tracker = tracker
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Button(action: {
                    tracker.isShowingSettings = false
                    onClose()
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("Back")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(DashboardTheme.heading)
                }
                .buttonStyle(.plain)
                .frame(width: 50, alignment: .leading)

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(DashboardTheme.detail)
                    Text("Settings")
                        .font(.system(size: 13, weight: .bold))
                }

                Spacer()

                // Balance the Back button so title remains perfectly centered
                Color.clear
                    .frame(width: 50, height: 1)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Menu Bar Display Mode
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("MENU BAR DISPLAY")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(DashboardTheme.heading)
                                .tracking(0.5)

                            Spacer()

                            // Live preview of menu bar
                            HStack(spacing: 4) {
                                if tracker.displayMode == .compact || tracker.menuBarTitle.isEmpty {
                                    let menuIcon: NSImage? = {
                                        #if SWIFT_PACKAGE
                                        return Bundle.main.image(forResource: "MenuBarIcon") ?? Bundle.module.image(forResource: "MenuBarIcon")
                                        #else
                                        return Bundle.main.image(forResource: "MenuBarIcon")
                                        #endif
                                    }()

                                    if let icon = menuIcon {
                                        Image(nsImage: icon)
                                            .renderingMode(.template)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: 12, height: 12)
                                            .foregroundColor(.primary)
                                    } else {
                                        Image(systemName: "bolt.fill")
                                            .font(.system(size: 10))
                                            .foregroundColor(.primary)
                                    }
                                } else {
                                    Text(tracker.menuBarTitle)
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundColor(.primary)
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06))
                            .cornerRadius(5)
                        }

                        ViewThatFits(in: .horizontal) {
                            displayModePicker(showTotals: true)
                            displayModePicker(showTotals: false)
                        }

                        Text("Choose whether the top menu bar shows token count, estimated cost in USD, or only the app icon.")
                            .font(.system(size: 9.5))
                            .foregroundColor(DashboardTheme.detail)
                    }
                    .padding(10)
                    .dashboardCard(cornerRadius: 8)

                    // 2. System
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SYSTEM")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(DashboardTheme.heading)
                            .tracking(0.5)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: "power")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.accentColor)
                                    .frame(width: 16)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Launch at Login")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Start Graviton automatically when you log in to your Mac.")
                                        .font(.system(size: 9.5))
                                        .foregroundColor(DashboardTheme.detail)
                                }

                                Spacer()

                                Toggle("", isOn: Binding(
                                    get: { tracker.isLaunchAtLoginEnabled },
                                    set: { tracker.setLaunchAtLogin(enabled: $0) }
                                ))
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .disabled(!tracker.isLaunchAtLoginAvailable)
                            }

                            if !tracker.isLaunchAtLoginAvailable {
                                Text("Available when running from an installed application bundle.")
                                    .font(.system(size: 9))
                                    .foregroundColor(DashboardTheme.detail)
                                    .padding(.leading, 24)
                            } else if let error = tracker.launchAtLoginError {
                                Text(error)
                                    .font(.system(size: 9))
                                    .foregroundColor(DashboardTheme.critical)
                                    .padding(.leading, 24)
                            }
                        }

                        Divider()

                        systemToggleRow(
                            icon: "arrow.down.circle",
                            title: "Automatically check for updates",
                            subtitle: "Check GitHub at launch and once a day.",
                            isOn: Binding(
                                get: { tracker.updates.automatic },
                                set: { tracker.updates.automatic = $0 }
                            )
                        )

                        Divider()

                        systemToggleRow(
                            title: "Weekly Reset Alerts",
                            subtitle: "Notify when Google resets your weekly quota limit.",
                            isOn: Binding(
                                get: { tracker.isWeeklyResetNotificationsEnabled },
                                set: { tracker.setWeeklyResetNotifications(enabled: $0) }
                            )
                        )
                        .disabled(tracker.notificationAuthorizationState == .unavailable)

                        Divider()

                        systemToggleRow(
                            title: "5-Hour Reset Alerts",
                            subtitle: "Notify when Google resets your 5-hour quota limit.",
                            isOn: Binding(
                                get: { tracker.isFiveHourResetNotificationsEnabled },
                                set: { tracker.setFiveHourResetNotifications(enabled: $0) }
                            )
                        )
                        .disabled(tracker.notificationAuthorizationState == .unavailable)

                        if tracker.notificationAuthorizationState == .unavailable {
                            Text("Available when running from an installed application bundle.")
                                .font(.system(size: 9))
                                .foregroundColor(DashboardTheme.detail)
                                .padding(.leading, 24)
                        } else if (tracker.isWeeklyResetNotificationsEnabled || tracker.isFiveHourResetNotificationsEnabled)
                                    && tracker.notificationAuthorizationState == .denied {
                            HStack(spacing: 6) {
                                Text("Notifications are disabled in macOS System Settings.")
                                    .font(.system(size: 9))
                                    .foregroundColor(DashboardTheme.warning)
                                Spacer(minLength: 0)
                                Button("Open Settings") { tracker.openNotificationSettings() }
                                    .font(.system(size: 9))
                                    .buttonStyle(.bordered)
                            }
                            .padding(.leading, 24)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .dashboardCard(cornerRadius: 8)

                    // 3. Monitored Surfaces
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Monitored Surfaces & Storage")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DashboardTheme.heading)

                        VStack(spacing: 6) {
                            SurfaceStatusRow(
                                surface: .desktop,
                                path: "~/.gemini/antigravity/brain",
                                url: TranscriptScanner.shared.resolveBrainDirectory()
                            )

                            SurfaceStatusRow(
                                surface: .cli,
                                path: "~/.gemini/antigravity-cli",
                                url: AppSurface.cli.defaultDirectoryURL
                            )

                            SurfaceStatusRow(
                                surface: .ide,
                                path: "~/.gemini/antigravity-ide",
                                url: AppSurface.ide.defaultDirectoryURL
                            )
                        }
                    }

                    // 4. Pricing Engine
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pricing Engine")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DashboardTheme.heading)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Source: LiteLLM Open Database")
                                    .font(.system(size: 11, weight: .medium))
                                if let date = tracker.pricingSyncDate {
                                    Text("Last synced: \(date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.system(size: 10))
                                        .foregroundColor(DashboardTheme.detail)
                                } else {
                                    Text("Using built-in Gemini Flash/Pro offline rates")
                                        .font(.system(size: 10))
                                        .foregroundColor(DashboardTheme.detail)
                                }
                            }

                            Spacer()

                            if tracker.isSyncingPricing {
                                ProgressView()
                                    .scaleEffect(0.6)
                                    .frame(width: 16, height: 16)
                            } else {
                                Button("Sync Rates") {
                                    tracker.syncPricing(force: true)
                                }
                                .font(.system(size: 11))
                            }
                        }
                        .padding(8)
                        .dashboardCard(cornerRadius: 6)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()

            // Footer / Actions
            HStack(spacing: 8) {
                if let version = tracker.updates.installed {
                    Button("Graviton v\(version)") {
                        tracker.updates.check(manual: true)
                    }
                    .buttonStyle(.plain)
                    .help("Check for updates now")
                    .accessibilityHint("Check for updates now")
                    .disabled(tracker.updates.isChecking)
                    if tracker.updates.isChecking {
                        ProgressView().controlSize(.mini)
                    }
                } else {
                    Text("Graviton")
                }

                Text("•")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.4))

                if let release = tracker.updates.available {
                    Link("\(release.tag) available ↗", destination: release.url)
                        .buttonStyle(.plain)
                        .foregroundColor(DashboardTheme.link)
                        .help("View release on GitHub")
                } else {
                    Button(action: {
                        if let url = URL(string: "https://github.com/rsimenok/graviton") {
                            NSWorkspace.shared.open(url)
                            dismissWindow()
                        }
                    }) {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.right.square")
                                .font(.system(size: 9))
                            Text("GitHub")
                        }
                        .foregroundColor(DashboardTheme.link)
                    }
                    .buttonStyle(.plain)
                    .help("Open GitHub Repository")
                }

                Spacer()

                Button(action: {
                    NSApplication.shared.terminate(nil)
                }) {
                    Image(systemName: "power")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DashboardTheme.detail)
                }
                .buttonStyle(.plain)
                .help("Quit App")
            }
            .font(.system(size: 10))
            .foregroundColor(DashboardTheme.detail)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            tracker.refreshLaunchAtLoginStatus()
            tracker.refreshNotificationAuthorizationStatus()
        }
    }

    private func displayModePicker(showTotals: Bool) -> some View {
        Picker("Display Mode", selection: $tracker.displayMode) {
            Text(showTotals ? "Tokens (\(TrackerViewModel.formatCompact(tracker.totalTokens)))" : "Tokens")
                .tag(StatusDisplayMode.tokens)
            Text(showTotals ? "Cost (\(TrackerViewModel.formatMenuBarCurrency(tracker.totalCost)))" : "Cost")
                .tag(StatusDisplayMode.cost)
            Text("Icon Only").tag(StatusDisplayMode.compact)
        }
        .dashboardPicker()
    }

    private func systemToggleRow(icon: String = "bell.badge.fill", title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.accentColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundColor(DashboardTheme.detail)
            }

            Spacer()

            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private func dismissWindow() {
        (NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }))?.close()
        NSApp.deactivate()
    }
}

public struct SurfaceStatusRow: View {
    let surface: AppSurface
    let path: String
    let url: URL

    public init(surface: AppSurface, path: String, url: URL) {
        self.surface = surface
        self.path = path
        self.url = url
    }

    private var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: surface.iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(surface.badgeColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(surface.rawValue)
                        .font(.system(size: 11, weight: .semibold))

                    if exists {
                        Text("Active")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.15))
                            .foregroundColor(DashboardTheme.positive)
                            .cornerRadius(3)
                    } else {
                        Text("Not Found")
                            .font(.system(size: 8, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12))
                            .foregroundColor(DashboardTheme.detail)
                            .cornerRadius(3)
                    }
                }

                Text(path)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(DashboardTheme.detail)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if exists {
                Button(action: {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
                    (NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }))?.close()
                    NSApp.deactivate()
                }) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundColor(DashboardTheme.detail)
                }
                .buttonStyle(.plain)
                .help("Open in Finder")
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .dashboardCard(cornerRadius: 6)
    }
}
