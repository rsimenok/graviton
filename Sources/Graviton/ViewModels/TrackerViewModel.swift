import Foundation
import SwiftUI
import AppKit
import Combine

public enum StatusDisplayMode: String, CaseIterable, Identifiable {
    case tokens = "Tokens"
    case cost = "Cost ($)"
    case compact = "Icon Only"

    public var id: String { rawValue }
}

public enum AppViewTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case models = "Models"
    case sessions = "Sessions"
    case history = "History"

    public var id: String { rawValue }
}

public typealias DashboardTab = AppViewTab

public struct ComputedMetrics: Sendable {
    public var inputTokens: Int = 0
    public var cacheReadTokens: Int = 0
    public var outputTokens: Int = 0
    public var totalTokens: Int = 0
    public var totalCost: Double = 0.0
    public var cacheHitPercentage: Double = 0.0

    public init(
        inputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        outputTokens: Int = 0,
        totalTokens: Int = 0,
        totalCost: Double = 0.0,
        cacheHitPercentage: Double = 0.0
    ) {
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.totalCost = totalCost
        self.cacheHitPercentage = cacheHitPercentage
    }
}

@MainActor
public final class TrackerViewModel: ObservableObject {
    let updates: AppUpdates

    @Published public var selectedPeriod: TimePeriod = .today {
        didSet {
            UserDefaults.standard.set(selectedPeriod.rawValue, forKey: "agy_selected_period")
            recomputeMetrics()
        }
    }

    @Published public var selectedSurface: AppSurface = .all {
        didSet {
            UserDefaults.standard.set(selectedSurface.rawValue, forKey: "agy_selected_surface")
            recomputeMetrics()
        }
    }

    @Published public var displayMode: StatusDisplayMode = .tokens {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: "agy_display_mode")
        }
    }

    @Published public var currentView: AppViewTab = .overview
    public var selectedTab: DashboardTab {
        get { currentView }
        set { currentView = newValue }
    }
    @Published public var selectedModelFilter: String? = nil {
        didSet {
            recomputeFilteredSessions()
        }
    }

    @Published public var allSteps: [TokenStep] = []
    @Published public var allSessions: [SessionSummary] = []
    @Published public var isScanning: Bool = false
    @Published public var isPulsing: Bool = false
    @Published public var lastRefreshDate: Date = Date()
    @Published public var pricingSyncDate: Date?
    @Published public var quotaSnapshot: QuotaSnapshot?
    @Published public private(set) var weeklyUsageToday: [String: WeeklyQuotaUsage] = [:]
    @Published public var isFetchingQuota: Bool = false
    @Published public private(set) var isSyncingPricing: Bool = false
    @Published public var isShowingSettings: Bool = false

    @Published public var historyData: MonthlyHistoryData = HistoryStore.shared.currentData
    @Published public var selectedHistoryYear: Int = Calendar.current.component(.year, from: Date())

    @Published public var isLaunchAtLoginEnabled: Bool = false
    @Published public var isLaunchAtLoginAvailable: Bool = false
    @Published public var launchAtLoginError: String? = nil
    @Published public private(set) var isWeeklyResetNotificationsEnabled: Bool
    @Published public private(set) var isFiveHourResetNotificationsEnabled: Bool
    @Published public private(set) var notificationAuthorizationState: NotificationAuthorizationState

    @Published public private(set) var currentMetrics = ComputedMetrics()
    @Published public private(set) var filteredSessions: [SessionSummary] = []
    @Published public private(set) var modelUsages: [ModelUsage] = []
    @Published public private(set) var breakdownMap: [AppSurface: (tokens: Int, cost: Double, sessionsCount: Int)] = [:]

    private let unifiedScanner = UnifiedScanner.shared
    private let pricing: PricingSyncing
    private let watcher = FolderWatcher()
    private let quotaService: QuotaFetching
    private let weeklyResetStore: QuotaResetStore
    private let fiveHourResetStore: QuotaResetStore
    private let notificationManager: QuotaResetNotificationManaging
    private let userDefaults: UserDefaults
    private let wakeRetryDelays: [TimeInterval]
    private let wakeCoalesceInterval: TimeInterval
    private let periodicResetCheckInterval: TimeInterval
    private let weeklyUsageStore: WeeklyQuotaUsageStore
    private let launchAtLoginManager: LaunchAtLoginManaging

    private var cancellables = Set<AnyCancellable>()
    private var lastComputedDayStart: Date = Calendar.current.startOfDay(for: Date())
    private var lastQuotaFetchDate: Date?
    private var lastLiveQuotaFetchDate: Date?
    private var lastPostResetCheckAttemptDates: [QuotaResetWindow: Date] = [:]
    private var resetNotificationPreferenceGenerations: [QuotaResetWindow: UInt] = [:]
    private var quotaFetchTask: Task<QuotaFetchOutcome, Never>?
    private var wakeRetryTask: Task<Void, Never>?
    private var lastWakeEventDate: Date?
    private var pendingRefreshIncludesQuota = false
    private let quotaRefreshCooldown: TimeInterval = 60.0
    private var lastPricingAttemptDate: Date = .distantPast
    private let pricingAutoSyncInterval: TimeInterval = PricingService.defaultAutoSyncInterval
    private let pricingRetryCooldown: TimeInterval = 3600.0
    private var lastWindowOpenRefreshDate: Date = .distantPast
    private var pendingRefresh: Bool = false

    public init(
        startBackgroundServices: Bool = true,
        launchAtLoginManager: LaunchAtLoginManaging = LaunchAtLoginManager.shared,
        pricing: PricingSyncing = PricingService.shared,
        weeklyUsageStore: WeeklyQuotaUsageStore = .shared,
        quotaService: QuotaFetching = QuotaService.shared,
        weeklyResetStore: QuotaResetStore = .shared,
        notificationManager: QuotaResetNotificationManaging = QuotaResetNotificationManager.shared,
        fiveHourResetStore: QuotaResetStore = .fiveHour,
        userDefaults: UserDefaults = .standard,
        wakeRetryDelays: [TimeInterval] = [5, 15, 30],
        wakeCoalesceInterval: TimeInterval = 2,
        periodicResetCheckInterval: TimeInterval = 1800,
        installedVersion: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    ) {
        self.launchAtLoginManager = launchAtLoginManager
        self.pricing = pricing
        self.weeklyUsageStore = weeklyUsageStore
        self.quotaService = quotaService
        self.weeklyResetStore = weeklyResetStore
        self.fiveHourResetStore = fiveHourResetStore
        self.notificationManager = notificationManager
        self.userDefaults = userDefaults
        self.updates = AppUpdates(installed: installedVersion, defaults: userDefaults)
        self.wakeRetryDelays = wakeRetryDelays
        self.wakeCoalesceInterval = wakeCoalesceInterval
        self.periodicResetCheckInterval = periodicResetCheckInterval
        self.isWeeklyResetNotificationsEnabled = userDefaults.object(forKey: "agy_weekly_reset_notifications_enabled") as? Bool ?? true
        self.isFiveHourResetNotificationsEnabled = userDefaults.object(forKey: "agy_five_hour_reset_notifications_enabled") as? Bool ?? true
        self.notificationAuthorizationState = notificationManager.isAvailable ? .notDetermined : .unavailable
        if let savedPeriod = UserDefaults.standard.string(forKey: "agy_selected_period") ?? UserDefaults.standard.string(forKey: "agv_selected_period"),
           let period = TimePeriod(rawValue: savedPeriod) {
            self.selectedPeriod = period
        }

        if let savedSurface = UserDefaults.standard.string(forKey: "agy_selected_surface") ?? UserDefaults.standard.string(forKey: "agv_selected_surface"),
           let surface = AppSurface(rawValue: savedSurface) {
            self.selectedSurface = surface
        }

        if let savedMode = UserDefaults.standard.string(forKey: "agy_display_mode") ?? UserDefaults.standard.string(forKey: "agv_display_mode"),
           let mode = StatusDisplayMode(rawValue: savedMode) {
            self.displayMode = mode
        }

        self.pricingSyncDate = pricing.lastSyncDate
        self.quotaSnapshot = quotaService.currentSnapshot
        updateWeeklyUsage()
        if let latestYear = HistoryStore.shared.availableYears.first {
            self.selectedHistoryYear = latestYear
        }

        refreshLaunchAtLoginStatus()

        guard startBackgroundServices else { return }

        updateNotificationAuthorization(requestIfNeeded: isWeeklyResetNotificationsEnabled || isFiveHourResetNotificationsEnabled)
        refresh(forceQuota: true)
        startWatcher()
        setupLifecycleObservers()
        updates.check()
        syncPricing(force: true)
    }

    deinit {
        wakeRetryTask?.cancel()
    }

    static func observeCalendarChanges(
        in center: NotificationCenter,
        perform action: @escaping @MainActor () -> Void
    ) -> AnyCancellable {
        // macOS posts the midnight notification on a background queue.
        // Keep main-actor closures downstream of receive(on:).
        Publishers.Merge3(
            center.publisher(for: .NSCalendarDayChanged),
            center.publisher(for: .NSSystemClockDidChange),
            center.publisher(for: .NSSystemTimeZoneDidChange)
        )
            .receive(on: RunLoop.main)
            .sink { _ in action() }
    }

    private func setupLifecycleObservers() {
        Self.observeCalendarChanges(in: .default) { [weak self] in
            guard let self else { return }
            self.recomputeMetrics()
            self.refresh()
        }
        .store(in: &cancellables)

        let systemWoke = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        let screenWoke = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification)
        let unlocked = DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsUnlocked"))
        Publishers.Merge3(systemWoke, screenWoke, unlocked)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.recomputeMetrics()
                self.refresh(includeQuota: false)
                self.handleWakeOrUnlockEvent()
            }
            .store(in: &cancellables)

        Timer.publish(every: 60, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] now in self?.handlePeriodicTick(now: now) }
            .store(in: &cancellables)
    }

    public func handlePeriodicTick(now: Date = Date()) {
        if !Calendar.current.isDate(now, inSameDayAs: lastComputedDayStart) {
            recomputeMetrics(now: now)
            refresh(includeQuota: false)
        }
        syncPricing(now: now)
        updates.check(now: now)
        guard !isFetchingQuota else { return }
        let enabledStores: [(window: QuotaResetWindow, store: QuotaResetStore)] = [
            (window: .weekly, store: weeklyResetStore),
            (window: .fiveHour, store: fiveHourResetStore)
        ].filter { $0.window == .weekly ? isWeeklyResetNotificationsEnabled : isFiveHourResetNotificationsEnabled }
        let expiredStores = enabledStores.filter {
            guard let resetTime = $0.store.earliestKnownResetTime() else { return false }
            return now >= resetTime.addingTimeInterval(60)
        }
        let dueStores = expiredStores.filter {
            now.timeIntervalSince(lastPostResetCheckAttemptDates[$0.window] ?? .distantPast) >= 300
        }
        if !dueStores.isEmpty {
            for entry in dueStores { lastPostResetCheckAttemptDates[entry.window] = now }
            _ = startQuotaFetch(force: true, now: now)
        } else if expiredStores.isEmpty, !enabledStores.isEmpty,
                  now.timeIntervalSince(max(lastLiveQuotaFetchDate ?? .distantPast, lastQuotaFetchDate ?? .distantPast)) >= periodicResetCheckInterval {
            _ = startQuotaFetch(force: true, now: now)
        }
    }

    public func handleWakeOrUnlockEvent(now: Date = Date()) {
        if let lastWakeEventDate, (0..<wakeCoalesceInterval).contains(now.timeIntervalSince(lastWakeEventDate)) { return }
        lastWakeEventDate = now
        wakeRetryTask?.cancel()
        let delays = [0] + wakeRetryDelays
        wakeRetryTask = Task { [weak self] in
            // A wake must not be lost behind a popover/watcher request already in progress.
            if let existing = self?.quotaFetchTask { _ = await existing.value }
            for delay in delays {
                if delay > 0 {
                    do { try await Task.sleep(for: .seconds(delay)) }
                    catch { return }
                }
                guard !Task.isCancelled else { return }
                guard let fetch = self?.startQuotaFetch(force: true) else { return }
                let outcome = await fetch.value
                if outcome.isLive { return }
            }
        }
    }

    /// Triggered when the MenuBarExtra popup window opens or becomes key.
    public func handleWindowOpened() {
        let now = Date()
        if !Calendar.current.isDate(now, inSameDayAs: lastComputedDayStart) {
            recomputeMetrics(now: now)
        }
        guard now.timeIntervalSince(lastWindowOpenRefreshDate) >= 1.5 else { return }
        lastWindowOpenRefreshDate = now
        refresh()
    }

    public func startWatcher() {
        let watchDirs: [URL] = [
            AppSurface.desktop.defaultDirectoryURL.appendingPathComponent("brain", isDirectory: true),
            AppSurface.cli.defaultDirectoryURL.appendingPathComponent("brain", isDirectory: true),
            AppSurface.cli.defaultDirectoryURL.appendingPathComponent("conversations", isDirectory: true),
            AppSurface.ide.defaultDirectoryURL.appendingPathComponent("brain", isDirectory: true),
            AppSurface.ide.defaultDirectoryURL.appendingPathComponent("conversations", isDirectory: true)
        ]

        watcher.start(watching: watchDirs) { [weak self] in
            Task { @MainActor [weak self] in
                self?.triggerPulse()
                self?.refresh()
            }
        }
    }

    public func refresh(forceQuota: Bool = false, includeQuota: Bool = true) {
        let now = Date()
        if !Calendar.current.isDate(now, inSameDayAs: lastComputedDayStart) {
            recomputeMetrics(now: now)
        }

        if includeQuota { refreshQuota(force: forceQuota) }
        syncPricing(now: now)

        guard !isScanning else {
            pendingRefresh = true
            pendingRefreshIncludesQuota = pendingRefreshIncludesQuota || includeQuota
            return
        }
        isScanning = true
        pendingRefresh = false

        Task.detached(priority: .userInitiated) { [unifiedScanner] in
            let (steps, sessions) = unifiedScanner.scanAllSurfaces()
            let updatedHistory = HistoryStore.shared.aggregateAndSave(steps: steps)
            await MainActor.run {
                self.allSteps = steps
                self.allSessions = sessions
                self.historyData = updatedHistory
                self.lastRefreshDate = Date()
                self.recomputeMetrics()
                self.isScanning = false
                if self.pendingRefresh {
                    self.pendingRefresh = false
                    let includeQuota = self.pendingRefreshIncludesQuota
                    self.pendingRefreshIncludesQuota = false
                    self.refresh(includeQuota: includeQuota)
                }
            }
        }
    }

    /// Fetches fresh LiteLLM pricing rates once every 24 hours (or immediately when `force` is true),
    /// invalidates cached step costs, and refreshes computed metrics when new rates are applied.
    public func syncPricing(force: Bool = false, now: Date = Date()) {
        guard !isSyncingPricing else { return }
        if !force {
            guard pricing.shouldAutoSync(now: now, maxAge: pricingAutoSyncInterval) else { return }
            guard now.timeIntervalSince(lastPricingAttemptDate) >= pricingRetryCooldown else { return }
        }

        isSyncingPricing = true
        lastPricingAttemptDate = now

        Task { [weak self] in
            guard let self = self else { return }
            let didUpdate = await self.pricing.fetchRemotePricing()
            await MainActor.run {
                self.isSyncingPricing = false
                self.pricingSyncDate = self.pricing.lastSyncDate
                if didUpdate {
                    self.unifiedScanner.clearCaches()
                    self.refresh()
                }
            }
        }
    }

    public func refreshQuota(force: Bool = false) {
        _ = startQuotaFetch(force: force)
    }

    private func startQuotaFetch(force: Bool, now: Date = Date()) -> Task<QuotaFetchOutcome, Never>? {
        if let quotaFetchTask { return quotaFetchTask }
        if !force, let lastFetch = lastQuotaFetchDate, now.timeIntervalSince(lastFetch) < quotaRefreshCooldown { return nil }
        isFetchingQuota = true
        lastQuotaFetchDate = now
        let task = Task { [weak self, quotaService] in
            let outcome = await quotaService.fetchLiveQuotaOutcome()
            guard let self else { return outcome }
            self.quotaSnapshot = outcome.snapshot
            if outcome.isLive, let snapshot = outcome.snapshot {
                self.lastLiveQuotaFetchDate = now
                let weeklyEvents = self.weeklyResetStore.evaluate(snapshot)
                let fiveHourEvents = self.fiveHourResetStore.evaluate(snapshot)
                let preferenceGenerations = self.resetNotificationPreferenceGenerations
                for (window, events) in [(QuotaResetWindow.weekly, weeklyEvents), (.fiveHour, fiveHourEvents)] {
                    let enabled = window == .weekly ? self.isWeeklyResetNotificationsEnabled : self.isFiveHourResetNotificationsEnabled
                    // Another window's async delivery can overlap a Settings toggle. A
                    // pending event belongs to the preference that accepted its observation.
                    guard enabled, !events.isEmpty,
                          preferenceGenerations[window, default: 0] == self.resetNotificationPreferenceGenerations[window, default: 0] else { continue }
                    await self.notificationManager.deliverResetNotification(for: events, window: window)
                }
            }
            self.recomputeMetrics()
            self.isFetchingQuota = false
            self.quotaFetchTask = nil
            return outcome
        }
        quotaFetchTask = task
        return task
    }

    public func setWeeklyResetNotifications(enabled: Bool) {
        if enabled != isWeeklyResetNotificationsEnabled { resetNotificationPreferenceGenerations[.weekly, default: 0] += 1 }
        if enabled && !isWeeklyResetNotificationsEnabled { weeklyResetStore.beginSilentBaseline() }
        isWeeklyResetNotificationsEnabled = enabled
        userDefaults.set(enabled, forKey: "agy_weekly_reset_notifications_enabled")
        updateNotificationAuthorization(requestIfNeeded: enabled)
    }

    public func setFiveHourResetNotifications(enabled: Bool) {
        if enabled != isFiveHourResetNotificationsEnabled { resetNotificationPreferenceGenerations[.fiveHour, default: 0] += 1 }
        if enabled && !isFiveHourResetNotificationsEnabled { fiveHourResetStore.beginSilentBaseline() }
        isFiveHourResetNotificationsEnabled = enabled
        userDefaults.set(enabled, forKey: "agy_five_hour_reset_notifications_enabled")
        updateNotificationAuthorization(requestIfNeeded: enabled)
    }

    public func refreshNotificationAuthorizationStatus() {
        updateNotificationAuthorization(requestIfNeeded: false)
    }

    private func updateNotificationAuthorization(requestIfNeeded: Bool) {
        Task { [weak self, notificationManager] in
            let state = requestIfNeeded ? await notificationManager.requestAuthorizationIfNeeded()
                : await notificationManager.authorizationState()
            self?.notificationAuthorizationState = state
        }
    }

    public func openNotificationSettings() {
        notificationManager.openSystemNotificationSettings()
    }

    private func triggerPulse() {
        isPulsing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.isPulsing = false
        }
    }

    // MARK: - Fast Precomputed Metrics (Single Pass, Zero Blocking)

    private func updateWeeklyUsage(now: Date = Date(), calendar: Calendar = .current) {
        weeklyUsageToday = Dictionary((quotaSnapshot?.groups ?? []).compactMap { group in
            guard let usage = weeklyUsageStore.usage(for: group.id, now: now, calendar: calendar) else { return nil }
            return (group.id, usage)
        }, uniquingKeysWith: { first, _ in first })
    }

    public func recomputeMetrics(now: Date = Date(), calendar: Calendar = .current) {
        lastComputedDayStart = calendar.startOfDay(for: now)
        updateWeeklyUsage(now: now, calendar: calendar)
        let interval = selectedPeriod.dateInterval(now: now, calendar: calendar)
        let surface = selectedSurface

        var inTok = 0
        var cacheTok = 0
        var outTok = 0
        var cost = 0.0

        var desktopTok = 0
        var desktopCost = 0.0
        var cliTok = 0
        var cliCost = 0.0
        var ideTok = 0
        var ideCost = 0.0

        struct ModelAccumulator {
            let displayName: String
            let provider: String
            let color: Color
            let rate: ModelRate
            var inputTokens: Int = 0
            var cacheReadTokens: Int = 0
            var outputTokens: Int = 0
            var cost: Double = 0.0
            var stepCount: Int = 0
            var sessionIds = Set<String>()
        }

        var modelMap: [String: ModelAccumulator] = [:]

        // Single pass over allSteps for metrics, model breakdown, and surface breakdown
        for step in allSteps {
            guard selectedPeriod.matches(date: step.date, interval: interval) else { continue }

            // Surface breakdown counters
            switch step.surface {
            case .desktop:
                desktopTok += step.totalTokens
                desktopCost += step.cost
            case .cli:
                cliTok += step.totalTokens
                cliCost += step.cost
            case .ide:
                ideTok += step.totalTokens
                ideCost += step.cost
            case .all:
                break
            }

            // Surface filter for main cards
            guard surface == .all || step.surface == surface else { continue }

            inTok += step.inputTokens
            cacheTok += step.cacheReadTokens
            outTok += step.outputTokens
            cost += step.cost

            let canonicalId = step.canonicalModelId
            if modelMap[canonicalId] == nil {
                let displayName = ModelFormatter.displayName(for: step.modelName)
                let color = ModelFormatter.color(for: displayName)
                let provider = ModelFormatter.provider(for: displayName)
                let rate = pricing.rateFor(modelName: step.modelName)
                modelMap[canonicalId] = ModelAccumulator(
                    displayName: displayName,
                    provider: provider,
                    color: color,
                    rate: rate
                )
            }
            modelMap[canonicalId]!.inputTokens += step.inputTokens
            modelMap[canonicalId]!.cacheReadTokens += step.cacheReadTokens
            modelMap[canonicalId]!.outputTokens += step.outputTokens
            modelMap[canonicalId]!.cost += step.cost
            modelMap[canonicalId]!.stepCount += 1
            modelMap[canonicalId]!.sessionIds.insert(step.sessionId)
        }

        let total = inTok + cacheTok + outTok
        let prompt = inTok + cacheTok
        let hitPct = prompt > 0 ? (Double(cacheTok) / Double(prompt)) * 100.0 : 0.0

        self.currentMetrics = ComputedMetrics(
            inputTokens: inTok,
            cacheReadTokens: cacheTok,
            outputTokens: outTok,
            totalTokens: total,
            totalCost: cost,
            cacheHitPercentage: hitPct
        )

        var usages: [ModelUsage] = []
        for (id, acc) in modelMap {
            let mTotal = acc.inputTokens + acc.cacheReadTokens + acc.outputTokens
            let pct = total > 0 ? (Double(mTotal) / Double(total)) * 100.0 : 0.0
            let mPrompt = acc.inputTokens + acc.cacheReadTokens
            let mHitPct = mPrompt > 0 ? (Double(acc.cacheReadTokens) / Double(mPrompt)) * 100.0 : 0.0

            let group = quotaSnapshot?.group(for: acc.displayName)
            usages.append(ModelUsage(
                id: id,
                displayName: acc.displayName,
                provider: acc.provider,
                inputTokens: acc.inputTokens,
                cacheReadTokens: acc.cacheReadTokens,
                outputTokens: acc.outputTokens,
                totalTokens: mTotal,
                estimatedCost: acc.cost,
                stepCount: acc.stepCount,
                sessionCount: acc.sessionIds.count,
                percentageOfTotal: pct,
                cacheHitPercentage: mHitPct,
                rate: acc.rate,
                color: acc.color,
                quotaGroup: group
            ))
        }
        usages.sort { ($0.estimatedCost, $0.totalTokens) > ($1.estimatedCost, $1.totalTokens) }
        self.modelUsages = usages

        // Single pass over allSessions for filtering and session counts
        var desktopSessions = 0
        var cliSessions = 0
        var ideSessions = 0
        var filtered: [SessionSummary] = []

        for session in allSessions {
            guard selectedPeriod.matches(date: session.lastUpdated, interval: interval) else { continue }
            switch session.surface {
            case .desktop: desktopSessions += 1
            case .cli: cliSessions += 1
            case .ide: ideSessions += 1
            case .all: break
            }

            guard surface == .all || session.surface == surface else { continue }
            if let modelFilter = selectedModelFilter {
                let sessionModelId = ModelFormatter.canonicalId(for: session.modelName)
                guard sessionModelId == modelFilter else { continue }
            }
            filtered.append(session)
        }
        self.filteredSessions = filtered

        self.breakdownMap = [
            .desktop: (desktopTok, desktopCost, desktopSessions),
            .cli: (cliTok, cliCost, cliSessions),
            .ide: (ideTok, ideCost, ideSessions)
        ]
    }

    public func recomputeFilteredSessions(now: Date = Date(), calendar: Calendar = .current) {
        if !calendar.isDate(now, inSameDayAs: lastComputedDayStart) {
            recomputeMetrics(now: now, calendar: calendar)
            return
        }

        let interval = selectedPeriod.dateInterval(now: now, calendar: calendar)
        let surface = selectedSurface

        self.filteredSessions = allSessions.filter { session in
            let surfaceMatch = (surface == .all || session.surface == surface)
            let periodMatch = selectedPeriod.matches(date: session.lastUpdated, interval: interval)
            guard surfaceMatch && periodMatch else { return false }

            if let modelFilter = selectedModelFilter {
                let sessionModelId = ModelFormatter.canonicalId(for: session.modelName)
                return sessionModelId == modelFilter
            }
            return true
        }
    }

    public var totalInputTokens: Int { currentMetrics.inputTokens }
    public var totalCacheReadTokens: Int { currentMetrics.cacheReadTokens }
    public var totalOutputTokens: Int { currentMetrics.outputTokens }
    public var totalTokens: Int { currentMetrics.totalTokens }
    public var totalCost: Double { currentMetrics.totalCost }
    public var cacheHitPercentage: Double { currentMetrics.cacheHitPercentage }

    public func surfaceMetrics(for surface: AppSurface) -> (tokens: Int, cost: Double, sessionsCount: Int) {
        breakdownMap[surface] ?? (0, 0.0, 0)
    }

    // MARK: - History Accessors

    public var availableHistoryYears: [Int] {
        let years = Set(historyData.records.values.map(\.year))
        if years.isEmpty {
            return [Calendar.current.component(.year, from: Date())]
        }
        return years.sorted(by: >)
    }

    public func historyRecords(for year: Int) -> [MonthlyRecord] {
        historyData.records.values
            .filter { $0.year == year }
            .sorted { $0.month > $1.month }
    }

    public func annualHistoryMetrics(for year: Int) -> (tokens: Int, cost: Double, sessions: Int, activeMonths: Int, cacheHitRatio: Double) {
        HistoryStore.shared.annualMetrics(year: year, surface: selectedSurface)
    }

    public var menuBarTitle: String {
        switch displayMode {
        case .tokens:
            return Self.formatCompact(totalTokens)
        case .cost:
            return Self.formatMenuBarCurrency(totalCost)
        case .compact:
            return ""
        }
    }

    // MARK: - Launch at Login

    public func refreshLaunchAtLoginStatus() {
        isLaunchAtLoginAvailable = launchAtLoginManager.isAvailable
        isLaunchAtLoginEnabled = launchAtLoginManager.isEnabled
    }

    public func setLaunchAtLogin(enabled: Bool) {
        do {
            try launchAtLoginManager.setEnabled(enabled)
            isLaunchAtLoginEnabled = launchAtLoginManager.isEnabled
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
            isLaunchAtLoginEnabled = launchAtLoginManager.isEnabled
        }
    }

    // MARK: - Formatters

    nonisolated public static func formatNumber(_ num: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: num)) ?? "\(num)"
    }

    nonisolated public static func formatCompact(_ num: Int) -> String {
        let d = Double(num)
        if d >= 1_000_000_000_000 {
            return String(format: "%.2fT", d / 1_000_000_000_000)
        } else if d >= 1_000_000_000 {
            return String(format: "%.2fB", d / 1_000_000_000)
        } else if d >= 1_000_000 {
            return String(format: "%.2fM", d / 1_000_000)
        } else if d >= 1_000 {
            return String(format: "%.1fk", d / 1_000)
        } else {
            return "\(num)"
        }
    }

    nonisolated public static func formatCurrency(_ amount: Double) -> String {
        if amount == 0 {
            return "$0.00"
        } else if amount < 0.01 {
            return String(format: "$%.4f", amount)
        } else if amount < 10.0 {
            return String(format: "$%.3f", amount)
        } else {
            return String(format: "$%.2f", amount)
        }
    }

    nonisolated public static func formatMenuBarCurrency(_ amount: Double) -> String {
        if amount <= 0 {
            return "$0.00"
        } else if amount < 0.01 {
            return "<$0.01"
        } else {
            return String(format: "$%.2f", amount)
        }
    }
}
