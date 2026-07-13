//
//  AlarmKitService.swift
//  HWClock
//

import ActivityKit
import AlarmKit
import Foundation
import SwiftUI

/// 通过系统 AlarmKit 调度接近「时钟」App 的闹钟（可突破静音拨片与专注模式）。
@available(iOS 26.0, *)
enum AlarmKitService {
    private static let snoozeSeconds: TimeInterval = 5 * 60
    /// 特殊日期等无法用周循环表达时，预注册的固定触发点上限（避免触及系统上限）。
    private static let fixedFireLimit = 8

    /// alarmID → reminderID，供响铃态反查（调度时写入，并持久化以便冷启动）。
    private static var alarmIDToReminderID: [UUID: UUID] = loadMappings()
    private static let mappingDefaultsKey = "HWClock.AlarmKit.IDMap"

    private static func loadMappings() -> [UUID: UUID] {
        guard let raw = UserDefaults.standard.dictionary(forKey: mappingDefaultsKey) as? [String: String] else {
            return [:]
        }
        var result: [UUID: UUID] = [:]
        for (alarm, reminder) in raw {
            if let a = UUID(uuidString: alarm), let r = UUID(uuidString: reminder) {
                result[a] = r
            }
        }
        return result
    }

    private static func persistMappings() {
        var raw: [String: String] = [:]
        for (alarm, reminder) in alarmIDToReminderID {
            raw[alarm.uuidString] = reminder.uuidString
        }
        UserDefaults.standard.set(raw, forKey: mappingDefaultsKey)
    }

    static var isAuthorized: Bool {
        AlarmManager.shared.authorizationState == .authorized
    }

    static func mappedReminderID(forAlarmID alarmID: UUID) -> UUID? {
        alarmIDToReminderID[alarmID]
    }

    static func registerMapping(alarmID: UUID, reminderID: UUID) {
        alarmIDToReminderID[alarmID] = reminderID
        persistMappings()
    }

    static func stopAlertingAlarms(forReminderID reminderID: UUID) {
        let related = alarmIDToReminderID
            .filter { $0.value == reminderID }
            .map(\.key)
        var ids = Set(related)
        ids.insert(reminderID)
        if let alarms = try? AlarmManager.shared.alarms {
            for alarm in alarms where alarm.state == .alerting && ids.contains(alarm.id) {
                try? AlarmManager.shared.stop(id: alarm.id)
            }
            // 若映射丢失，停掉所有正在响的本 App 闹钟，避免残留
            if related.isEmpty {
                for alarm in alarms where alarm.state == .alerting {
                    try? AlarmManager.shared.stop(id: alarm.id)
                }
            }
        }
    }

    static func requestAuthorization() async -> Bool {
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                let state = try await manager.requestAuthorization()
                return state == .authorized
            } catch {
                return false
            }
        @unknown default:
            return false
        }
    }

    static func cancel(ids: [UUID]) {
        for id in ids {
            try? AlarmManager.shared.cancel(id: id)
            alarmIDToReminderID.removeValue(forKey: id)
        }
        persistMappings()
    }

    static func cancelAll(for reminder: Reminder) {
        var ids = reminder.alarmKitIDs.compactMap(UUID.init(uuidString:))
        // 普通周循环闹钟可能直接用 reminderID 作为系统闹钟 ID
        ids.append(reminder.reminderID)
        cancel(ids: Array(Set(ids)))
        reminder.alarmKitIDs = []
    }

    /// 调度成功返回 true；未授权或全部失败返回 false（调用方可回退本地通知）。
    @discardableResult
    static func schedule(reminder: Reminder) async -> Bool {
        cancelAll(for: reminder)
        guard reminder.isEnabled else { return true }
        guard await requestAuthorization() else { return false }

        do {
            if reminder.kind == .alarm, !reminder.weekdays.isEmpty {
                let id = reminder.reminderID
                try await scheduleRelative(
                    id: id,
                    reminder: reminder,
                    weekdays: reminder.weekdays
                )
                reminder.alarmKitIDs = [id.uuidString]
                registerMapping(alarmID: id, reminderID: reminder.reminderID)
                return true
            }

            // 一次性普通闹钟 / 特殊日期 / 提前提醒：按计算出的触发时刻注册 fixed 闹钟
            let fires = SpecialDateCalculator.fireDates(for: reminder, limit: fixedFireLimit)
            guard !fires.isEmpty else {
                reminder.alarmKitIDs = []
                return true
            }

            var scheduled: [String] = []
            for date in fires {
                let id = UUID()
                try await scheduleFixed(id: id, reminder: reminder, date: date)
                scheduled.append(id.uuidString)
                registerMapping(alarmID: id, reminderID: reminder.reminderID)
            }
            reminder.alarmKitIDs = scheduled
            return !scheduled.isEmpty
        } catch {
            reminder.alarmKitIDs = []
            return false
        }
    }

    // MARK: - Builders

    private static func scheduleRelative(
        id: UUID,
        reminder: Reminder,
        weekdays: [Int]
    ) async throws {
        let localeDays = weekdays.compactMap(localeWeekday(fromCalendarWeekday:))
        guard !localeDays.isEmpty else { return }

        let schedule = Alarm.Schedule.relative(
            .init(
                time: .init(hour: reminder.hour, minute: reminder.minute),
                repeats: .weekly(localeDays)
            )
        )
        let configuration = makeConfiguration(reminder: reminder, schedule: schedule)
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    private static func scheduleFixed(
        id: UUID,
        reminder: Reminder,
        date: Date
    ) async throws {
        let configuration = makeConfiguration(reminder: reminder, schedule: .fixed(date))
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }

    private static func makeConfiguration(
        reminder: Reminder,
        schedule: Alarm.Schedule
    ) -> AlarmManager.AlarmConfiguration<HWAlarmMetadata> {
        let title = LocalizedStringResource(stringLiteral: reminder.title.isEmpty ? "闹钟" : reminder.title)

        let stopButton = AlarmButton(
            text: "关闭",
            textColor: .white,
            systemImageName: "stop.circle"
        )
        let snoozeButton = AlarmButton(
            text: "贪睡",
            textColor: .white,
            systemImageName: "moon.zzz.fill"
        )
        let openButton = AlarmButton(
            text: "打开",
            textColor: .white,
            systemImageName: "arrow.up.forward.app"
        )

        // 有自定义铃声时优先提供「打开」，便于进入 App 长播完整曲目；否则提供系统贪睡。
        let hasCustomMusic = reminder.customSoundFileName != nil
            || reminder.musicTitle != nil
            || reminder.musicPersistentID != nil
        let alert = AlarmPresentation.Alert(
            title: title,
            stopButton: stopButton,
            secondaryButton: hasCustomMusic ? openButton : snoozeButton,
            secondaryButtonBehavior: hasCustomMusic ? .custom : .countdown
        )

        // 仅 alert：不依赖 Widget Extension 的 countdown Live Activity，避免未装扩展时被系统取消。
        let presentation = AlarmPresentation(alert: alert)
        let attributes = AlarmAttributes(
            presentation: presentation,
            metadata: HWAlarmMetadata(
                reminderID: reminder.reminderID.uuidString,
                title: reminder.title
            ),
            tintColor: .orange
        )

        let countdown = hasCustomMusic
            ? nil
            : Alarm.CountdownDuration(preAlert: nil, postAlert: snoozeSeconds)

        return AlarmManager.AlarmConfiguration(
            countdownDuration: countdown,
            schedule: schedule,
            attributes: attributes,
            stopIntent: StopHWAlarmIntent(reminderID: reminder.reminderID.uuidString),
            secondaryIntent: hasCustomMusic
                ? OpenHWAlarmIntent(reminderID: reminder.reminderID.uuidString)
                : nil,
            sound: alarmSound(for: reminder)
        )
    }

    private static func alarmSound(for reminder: Reminder) -> AlertConfiguration.AlertSound {
        if let fileName = reminder.customSoundFileName, !fileName.isEmpty {
            let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Sounds", isDirectory: true)
                .appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                return .named(fileName)
            }
        }
        // Bundle 内默认铃（与 App 内长播同源）
        if Bundle.main.url(forResource: "default_alarm", withExtension: "wav") != nil {
            return .named("default_alarm.wav")
        }
        return .default
    }

    /// Calendar weekday: 1=周日 … 7=周六 → Locale.Weekday
    private static func localeWeekday(fromCalendarWeekday day: Int) -> Locale.Weekday? {
        switch day {
        case 1: return .sunday
        case 2: return .monday
        case 3: return .tuesday
        case 4: return .wednesday
        case 5: return .thursday
        case 6: return .friday
        case 7: return .saturday
        default: return nil
        }
    }

    /// 根据系统闹钟 ID 反查 reminderID（周循环用 reminderID；fixed 用已存列表）。
    static func reminderID(forAlarmID alarmID: UUID, in reminders: [Reminder]) -> UUID? {
        if let mapped = alarmIDToReminderID[alarmID] {
            return mapped
        }
        if let match = reminders.first(where: {
            $0.reminderID == alarmID || $0.alarmKitIDs.contains(alarmID.uuidString)
        }) {
            return match.reminderID
        }
        return nil
    }
}
