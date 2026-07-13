//
//  SpecialDateCalculatorTests.swift
//  HWClockTests
//

import Foundation
import Testing
@testable import HWClock

struct SpecialDateCalculatorTests {

    @Test func lastSaturdayOfMonthIsSaturday() {
        let reminder = Reminder(title: "月末打扫", kind: .lastSaturdayOfMonth, hour: 9, minute: 0)
        let dates = SpecialDateCalculator.nextOccurrenceDates(for: reminder, after: Date(), limit: 3)
        #expect(dates.count == 3)

        let calendar = Calendar.current
        for date in dates {
            #expect(calendar.component(.weekday, from: date) == 7)
            let month = calendar.component(.month, from: date)
            let nextDay = calendar.date(byAdding: .day, value: 1, to: date)!
            // 次日应进入下一月，或至少不是同一个月的另一个周六之后还有本周六
            let nextMonth = calendar.component(.month, from: nextDay)
            let day = calendar.component(.day, from: date)
            #expect(nextMonth != month || day >= 22)
        }
    }

    @Test func advanceOneDayAndOneWeekProduceEarlierFireDates() {
        let reminder = Reminder(title: "公历生日", kind: .solarBirthday, hour: 10, minute: 0)
        reminder.month = 12
        reminder.day = 25
        reminder.remindOnDay = true
        reminder.advanceOneDay = true
        reminder.advanceOneWeek = true

        let after = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let fires = SpecialDateCalculator.fireDates(for: reminder, after: after, limit: 6)
        #expect(fires.count >= 3)

        let calendar = Calendar.current
        let christmas = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10, minute: 0))!
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: christmas)!
        let weekBefore = calendar.date(byAdding: .day, value: -7, to: christmas)!

        #expect(fires.contains(where: { abs($0.timeIntervalSince(christmas)) < 1 }))
        #expect(fires.contains(where: { abs($0.timeIntervalSince(dayBefore)) < 1 }))
        #expect(fires.contains(where: { abs($0.timeIntervalSince(weekBefore)) < 1 }))
    }

    @Test func repeatingWeekdayAlarmFindsFutureWeekdays() {
        let reminder = Reminder(title: "晨跑", kind: .alarm, hour: 7, minute: 30)
        reminder.weekdays = [2, 4, 6] // 一、三、五

        let fires = SpecialDateCalculator.fireDates(for: reminder, after: Date(), limit: 6)
        #expect(fires.count == 6)

        let calendar = Calendar.current
        for fire in fires {
            let weekday = calendar.component(.weekday, from: fire)
            #expect([2, 4, 6].contains(weekday))
            #expect(calendar.component(.hour, from: fire) == 7)
            #expect(calendar.component(.minute, from: fire) == 30)
        }
    }

    @Test func oneShotPastTimeDoesNotFallThroughToTomorrow() {
        let calendar = Calendar.current
        let after = calendar.date(from: DateComponents(year: 2026, month: 7, day: 22, hour: 12, minute: 0))!
        let reminder = Reminder(title: "一次性", kind: .alarm, hour: 8, minute: 0)
        reminder.weekdays = []
        reminder.oneShotDate = calendar.startOfDay(for: after)

        let fires = SpecialDateCalculator.fireDates(for: reminder, after: after, limit: 5)
        #expect(fires.isEmpty)
    }

    @Test func allAdvanceFlagsOffStillFiresOnDay() {
        let calendar = Calendar.current
        let after = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1, hour: 0, minute: 0))!
        let reminder = Reminder(title: "公历生日", kind: .solarBirthday, hour: 10, minute: 0)
        reminder.month = 12
        reminder.day = 25
        reminder.remindOnDay = false
        reminder.advanceOneDay = false
        reminder.advanceOneWeek = false

        let fires = SpecialDateCalculator.fireDates(for: reminder, after: after, limit: 3)
        #expect(!fires.isEmpty)

        let christmas = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10, minute: 0))!
        #expect(fires.contains(where: { abs($0.timeIntervalSince(christmas)) < 1 }))
    }

    @Test func oneShotFutureDateSchedulesCorrectly() {
        let calendar = Calendar.current
        let after = calendar.date(from: DateComponents(year: 2026, month: 7, day: 22, hour: 8, minute: 0))!
        let reminder = Reminder(title: "未来一次", kind: .alarm, hour: 9, minute: 30)
        reminder.weekdays = []
        reminder.oneShotDate = calendar.date(from: DateComponents(year: 2026, month: 7, day: 25))!

        let fires = SpecialDateCalculator.fireDates(for: reminder, after: after, limit: 3)
        #expect(fires.count == 1)

        let expected = calendar.date(from: DateComponents(year: 2026, month: 7, day: 25, hour: 9, minute: 30))!
        #expect(abs(fires[0].timeIntervalSince(expected)) < 1)
    }
}
