//
//  SpecialDateCalculator.swift
//  HWClock
//

import Foundation

enum SpecialDateCalculator {
    /// 生成事件发生日（不含提醒时分），从 `after` 起向后查找。
    static func nextOccurrenceDates(
        for reminder: Reminder,
        after: Date = Date(),
        limit: Int = 12
    ) -> [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: after)
        var results: [Date] = []

        switch reminder.kind {
        case .alarm:
            results = nextAlarmDates(for: reminder, after: after, limit: limit)

        case .lastSaturdayOfMonth:
            var monthCursor = calendar.date(from: calendar.dateComponents([.year, .month], from: start)) ?? start
            while results.count < limit {
                if let saturday = lastWeekday(7, inSameMonthAs: monthCursor, calendar: calendar) {
                    let day = calendar.startOfDay(for: saturday)
                    if day >= start {
                        results.append(day)
                    }
                }
                guard let next = calendar.date(byAdding: .month, value: 1, to: monthCursor) else { break }
                monthCursor = next
            }

        case .lunarBirthday:
            results = nextLunarDates(
                month: reminder.lunarMonth,
                day: reminder.lunarDay,
                after: start,
                limit: limit
            )

        case .solarBirthday, .customDate:
            results = nextAnnualGregorianDates(
                month: reminder.month,
                day: reminder.day,
                after: start,
                limit: reminder.kind == .customDate ? 1 : limit
            )
        }

        return results
    }

    /// 将事件日按提前提醒规则展开为实际触发时刻。
    static func fireDates(for reminder: Reminder, after: Date = Date(), limit: Int = 24) -> [Date] {
        let calendar = Calendar.current
        let eventDays = nextOccurrenceDates(for: reminder, after: after, limit: max(limit, 12))
        var fires: [Date] = []

        // 三个开关全关时无法产生任何触发点；回退为「当天提醒」以免闹钟静默失效
        let hasAnyNotice = reminder.remindOnDay || reminder.advanceOneDay || reminder.advanceOneWeek
        let offsets: [(Int, Bool)] = [
            (0, reminder.remindOnDay || !hasAnyNotice),
            (1, reminder.advanceOneDay),
            (7, reminder.advanceOneWeek)
        ]

        for eventDay in eventDays {
            for (daysBefore, enabled) in offsets where enabled {
                guard let fireDay = calendar.date(byAdding: .day, value: -daysBefore, to: eventDay) else { continue }
                var components = calendar.dateComponents([.year, .month, .day], from: fireDay)
                components.hour = reminder.hour
                components.minute = reminder.minute
                components.second = 0
                guard let fireDate = calendar.date(from: components), fireDate > after else { continue }
                fires.append(fireDate)
            }
        }

        return Array(fires.sorted().prefix(limit))
    }

    // MARK: - Alarm

    private static func nextAlarmDates(for reminder: Reminder, after: Date, limit: Int) -> [Date] {
        let calendar = Calendar.current

        if reminder.weekdays.isEmpty {
            if let oneShot = reminder.oneShotDate {
                var components = calendar.dateComponents([.year, .month, .day], from: oneShot)
                components.hour = reminder.hour
                components.minute = reminder.minute
                components.second = 0
                // 已明确指定一次性日期：时刻已过则不再调度，避免误落到「明天」
                if let date = calendar.date(from: components), date > after {
                    return [calendar.startOfDay(for: date)]
                }
                return []
            }

            // 未指定 oneShotDate：今天或明天该时刻作为一个事件日
            var components = calendar.dateComponents([.year, .month, .day], from: after)
            components.hour = reminder.hour
            components.minute = reminder.minute
            components.second = 0
            if let today = calendar.date(from: components) {
                let day = today > after ? today : calendar.date(byAdding: .day, value: 1, to: today)!
                return [calendar.startOfDay(for: day)]
            }
            return []
        }

        var results: [Date] = []
        var cursor = calendar.startOfDay(for: after)
        // 最多向后搜约一年
        for _ in 0..<400 where results.count < limit {
            let weekday = calendar.component(.weekday, from: cursor)
            if reminder.weekdays.contains(weekday) {
                var components = calendar.dateComponents([.year, .month, .day], from: cursor)
                components.hour = reminder.hour
                components.minute = reminder.minute
                components.second = 0
                if let fire = calendar.date(from: components), fire > after {
                    results.append(cursor)
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return results
    }

    // MARK: - Last Saturday

    /// `weekday`: 1=周日 … 7=周六（与 Calendar 一致）；周六为 7。注意用户说的周六是 Saturday = 7。
    private static func lastWeekday(_ weekday: Int, inSameMonthAs date: Date, calendar: Calendar) -> Date? {
        // Calendar: Saturday = 7
        guard let monthInterval = calendar.dateInterval(of: .month, for: date) else { return nil }
        var candidate = calendar.date(byAdding: .day, value: -1, to: monthInterval.end) ?? date
        for _ in 0..<31 {
            if calendar.component(.weekday, from: candidate) == weekday {
                return candidate
            }
            guard let prev = calendar.date(byAdding: .day, value: -1, to: candidate) else { return nil }
            if !calendar.isDate(prev, equalTo: date, toGranularity: .month) { return nil }
            candidate = prev
        }
        return nil
    }

    // MARK: - Lunar

    private static func nextLunarDates(month: Int, day: Int, after: Date, limit: Int) -> [Date] {
        let chinese = Calendar(identifier: .chinese)
        let gregorian = Calendar.current
        var results: [Date] = []

        // 中文农历历法：用 chinese calendar 的 year/month/day 匹配
        var yearOffset = 0
        while results.count < limit && yearOffset < 40 {
            // 以公历大致年份为线索，构造农历年月日再转公历
            let roughly = gregorian.date(byAdding: .year, value: yearOffset, to: after) ?? after
            var comps = chinese.dateComponents([.era, .year, .month, .day], from: roughly)
            comps.month = month
            comps.day = day
            // 优先非闰月
            comps.isLeapMonth = false

            if let lunarDate = chinese.date(from: comps) {
                let dayStart = gregorian.startOfDay(for: lunarDate)
                if dayStart >= after, !results.contains(where: { gregorian.isDate($0, inSameDayAs: dayStart) }) {
                    results.append(dayStart)
                }
            }
            yearOffset += 1
        }

        // 若仍不足，按日扫描（保底，较慢但准确）
        if results.count < limit {
            var cursor = after
            for _ in 0..<366 * 8 where results.count < limit {
                let comps = chinese.dateComponents([.month, .day, .isLeapMonth], from: cursor)
                if comps.month == month, comps.day == day, comps.isLeapMonth != true {
                    let dayStart = gregorian.startOfDay(for: cursor)
                    if !results.contains(where: { gregorian.isDate($0, inSameDayAs: dayStart) }) {
                        results.append(dayStart)
                    }
                }
                guard let next = gregorian.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
        }

        return Array(results.sorted().prefix(limit))
    }

    // MARK: - Gregorian annual

    private static func nextAnnualGregorianDates(month: Int, day: Int, after: Date, limit: Int) -> [Date] {
        let calendar = Calendar.current
        var results: [Date] = []
        var year = calendar.component(.year, from: after)

        while results.count < limit {
            var comps = DateComponents()
            comps.year = year
            comps.month = month
            comps.day = day
            if let date = calendar.date(from: comps) {
                let dayStart = calendar.startOfDay(for: date)
                if dayStart >= after {
                    results.append(dayStart)
                }
            }
            year += 1
            if year > calendar.component(.year, from: after) + 40 { break }
        }
        return results
    }
}
