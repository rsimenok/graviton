//
//  QuotaResetWindow.swift
//  Graviton
//
//  Created by Roman Simenok on 09.12.2026.
//  Copyright © 2026 Roman Simenok. All rights reserved.
//

import Foundation

public enum QuotaResetWindow: String, CaseIterable, Sendable {
    case weekly
    case fiveHour

    var stateFileName: String {
        switch self {
        case .weekly: "weekly_reset_state.json"
        case .fiveHour: "five_hour_reset_state.json"
        }
    }

    var notificationTitle: String {
        switch self {
        case .weekly: "Weekly Quota Reset"
        case .fiveHour: "5-Hour Quota Reset"
        }
    }

    var limitDescription: String {
        switch self {
        case .weekly: "weekly"
        case .fiveHour: "5-hour"
        }
    }

    func bucket(in group: QuotaGroup) -> QuotaBucket? {
        switch self {
        case .weekly: group.weeklyBucket
        case .fiveHour: group.fiveHourBucket
        }
    }
}
