//
//  WeeklyResetNotificationManager.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation
import AppKit
import UserNotifications

public enum NotificationAuthorizationState: Equatable, Sendable {
    case unavailable, notDetermined, authorized, denied
}

public enum WeeklyResetNotificationContent {
    public static func title() -> String { "Weekly Quota Reset" }

    public static func body(for events: [WeeklyResetEvent]) -> String {
        guard let first = events.first else { return "" }
        func percent(_ event: WeeklyResetEvent) -> Int {
            Int((max(0, min(1, event.remainingFraction)) * 100).rounded())
        }
        if events.count == 1 {
            return "\(first.groupName) weekly limit has reset (\(percent(first))% remaining)."
        }
        let groups = events.map { "\($0.groupName) (\(percent($0))%)" }
        let names = groups.count == 2 ? groups.joined(separator: " and ")
            : groups.dropLast().joined(separator: ", ") + ", and " + groups[groups.count - 1]
        return "\(names) weekly limits have reset."
    }
}

public protocol WeeklyResetNotificationManaging: Sendable {
    var isAvailable: Bool { get }
    func authorizationState() async -> NotificationAuthorizationState
    func requestAuthorizationIfNeeded() async -> NotificationAuthorizationState
    func deliverResetNotification(for events: [WeeklyResetEvent]) async
    func openSystemNotificationSettings()
}

public final class WeeklyResetNotificationManager: NSObject, WeeklyResetNotificationManaging, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = WeeklyResetNotificationManager()
    public var isAvailable: Bool { center != nil }
    private let center: UNUserNotificationCenter?

    public override init() {
        // Calling current() outside an app bundle raises an uncatchable ObjC exception.
        if Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" {
            center = UNUserNotificationCenter.current()
        } else {
            center = nil
        }
        super.init()
        center?.delegate = self
    }

    public func authorizationState() async -> NotificationAuthorizationState {
        guard let center else { return .unavailable }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return .authorized
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    public func requestAuthorizationIfNeeded() async -> NotificationAuthorizationState {
        let state = await authorizationState()
        guard let center, state == .notDetermined else { return state }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            NSLog("Weekly reset notification authorization failed: %@", error.localizedDescription)
        }
        return await authorizationState()
    }

    public func deliverResetNotification(for events: [WeeklyResetEvent]) async {
        guard let center, !events.isEmpty, await authorizationState() == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = WeeklyResetNotificationContent.title()
        content.body = WeeklyResetNotificationContent.body(for: events)
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        } catch {
            NSLog("Weekly reset notification delivery failed: %@", error.localizedDescription)
        }
    }

    public func openSystemNotificationSettings() {
        Task { @MainActor in
            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                       willPresent notification: UNNotification,
                                       withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
