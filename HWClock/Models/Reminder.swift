//
//  Reminder.swift
//  HWClock
//

import Foundation
import SwiftData

enum ReminderKind: String, CaseIterable, Identifiable, Codable {
    case alarm
    case lastSaturdayOfMonth
    case lunarBirthday
    case solarBirthday
    case customDate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .alarm: return "普通闹钟"
        case .lastSaturdayOfMonth: return "月末周六"
        case .lunarBirthday: return "农历生日"
        case .solarBirthday: return "公历生日"
        case .customDate: return "特殊日期"
        }
    }

    var systemImage: String {
        switch self {
        case .alarm: return "alarm.fill"
        case .lastSaturdayOfMonth: return "calendar.badge.clock"
        case .lunarBirthday: return "moon.stars.fill"
        case .solarBirthday: return "gift.fill"
        case .customDate: return "star.fill"
        }
    }
}

enum AdvanceNotice: String, CaseIterable, Identifiable, Codable {
    case none
    case oneDay
    case oneWeek

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "不提前"
        case .oneDay: return "提前一天"
        case .oneWeek: return "提前一周"
        }
    }

    var dayOffset: Int {
        switch self {
        case .none: return 0
        case .oneDay: return 1
        case .oneWeek: return 7
        }
    }
}

@Model
final class Reminder {
    @Attribute(.unique) var reminderID: UUID
    var title: String
    var note: String
    var isEnabled: Bool
    var createdAt: Date

    var kindRaw: String

    /// 触发时刻（闹钟 / 节日当天提醒时间）
    var hour: Int
    var minute: Int

    /// 普通闹钟：1=周日 … 7=周六；空表示仅一次（使用 oneShotDate）
    var weekdaysData: Data
    var oneShotDate: Date?

    /// 农历月日
    var lunarMonth: Int
    var lunarDay: Int

    /// 公历月日 / 自定义日期的月日
    var month: Int
    var day: Int

    /// 是否在当天提醒；以及提前一天 / 一周
    var remindOnDay: Bool
    var advanceOneDay: Bool
    var advanceOneWeek: Bool

    var musicPersistentID: String?
    var musicTitle: String?
    var musicArtist: String?
    var customSoundFileName: String?

    /// 响铃页自定义背景图文件名（Application Support/AlarmBackgrounds）
    var backgroundImageFileName: String?

    var notificationIDs: [String]
    /// AlarmKit 系统闹钟 ID（uuid 字符串）；周循环普通闹钟也可能直接使用 reminderID。
    var alarmKitIDs: [String]

    init(
        title: String = "新提醒",
        kind: ReminderKind = .alarm,
        hour: Int = 8,
        minute: Int = 0
    ) {
        self.reminderID = UUID()
        self.title = title
        self.note = ""
        self.isEnabled = true
        self.createdAt = Date()
        self.kindRaw = kind.rawValue
        self.hour = hour
        self.minute = minute
        self.weekdaysData = (try? JSONEncoder().encode([Int]())) ?? Data()
        self.oneShotDate = nil
        self.lunarMonth = 1
        self.lunarDay = 1
        self.month = Calendar.current.component(.month, from: Date())
        self.day = Calendar.current.component(.day, from: Date())
        self.remindOnDay = true
        self.advanceOneDay = false
        self.advanceOneWeek = false
        self.musicPersistentID = nil
        self.musicTitle = nil
        self.musicArtist = nil
        self.customSoundFileName = nil
        self.backgroundImageFileName = nil
        self.notificationIDs = []
        self.alarmKitIDs = []
    }

    var hasCustomBackground: Bool {
        guard let backgroundImageFileName, !backgroundImageFileName.isEmpty else { return false }
        return true
    }

    var kind: ReminderKind {
        get { ReminderKind(rawValue: kindRaw) ?? .alarm }
        set { kindRaw = newValue.rawValue }
    }

    var weekdays: [Int] {
        get {
            (try? JSONDecoder().decode([Int].self, from: weekdaysData)) ?? []
        }
        set {
            weekdaysData = (try? JSONEncoder().encode(newValue.sorted())) ?? Data()
        }
    }

    var timeDisplay: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var scheduleSummary: String {
        switch kind {
        case .alarm:
            if weekdays.isEmpty {
                if let date = oneShotDate {
                    return date.formatted(date: .abbreviated, time: .omitted) + " " + timeDisplay
                }
                return "一次 · " + timeDisplay
            }
            return weekdaySummary + " · " + timeDisplay
        case .lastSaturdayOfMonth:
            return "每月最后一个周六 · " + timeDisplay
        case .lunarBirthday:
            return "农历\(lunarMonth)月\(lunarDay)日 · " + timeDisplay
        case .solarBirthday:
            return "每年\(month)月\(day)日 · " + timeDisplay
        case .customDate:
            return "\(month)月\(day)日 · " + timeDisplay
        }
    }

    var advanceSummary: String {
        var parts: [String] = []
        if remindOnDay { parts.append("当天") }
        if advanceOneDay { parts.append("提前一天") }
        if advanceOneWeek { parts.append("提前一周") }
        return parts.isEmpty ? "无提醒" : parts.joined(separator: "、")
    }

    var musicDisplayName: String {
        if let title = musicTitle, !title.isEmpty {
            if let artist = musicArtist, !artist.isEmpty {
                return "\(title) · \(artist)"
            }
            return title
        }
        return "系统默认铃声"
    }

    private var weekdaySummary: String {
        let names = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        if weekdays.count == 7 { return "每天" }
        if Set(weekdays) == Set([2, 3, 4, 5, 6]) { return "工作日" }
        if Set(weekdays) == Set([1, 7]) { return "周末" }
        return weekdays.compactMap { day in
            (day >= 1 && day <= 7) ? names[day] : nil
        }.joined(separator: "、")
    }
}
