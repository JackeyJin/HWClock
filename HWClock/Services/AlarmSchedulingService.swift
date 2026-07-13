//
//  AlarmSchedulingService.swift
//  HWClock
//

import Foundation

/// 统一闹钟调度入口：iOS 26+ 优先 AlarmKit（系统级响铃），失败或未授权时回退本地通知。
enum AlarmSchedulingService {
    static func requestAuthorization() async -> Bool {
        let notificationOK = await NotificationService.requestAuthorization()
        if #available(iOS 26.0, *) {
            let alarmKitOK = await AlarmKitService.requestAuthorization()
            return alarmKitOK || notificationOK
        }
        return notificationOK
    }

    static func schedule(reminder: Reminder) async {
        if #available(iOS 26.0, *) {
            let usedAlarmKit = await AlarmKitService.schedule(reminder: reminder)
            if usedAlarmKit {
                // 已由系统闹钟承接；清掉旧本地通知，避免到点双响。
                await NotificationService.cancelAll(for: reminder.reminderID)
                reminder.notificationIDs = []
                return
            }
        }
        await NotificationService.schedule(reminder: reminder)
    }

    static func cancelAll(for reminder: Reminder) async {
        if #available(iOS 26.0, *) {
            AlarmKitService.cancelAll(for: reminder)
        }
        let ids = reminder.notificationIDs
        NotificationService.cancel(ids: ids)
        await NotificationService.cancelAll(for: reminder.reminderID)
        reminder.notificationIDs = []
    }

    static func cancelAll(forReminderID reminderID: UUID, notificationIDs: [String], alarmKitIDs: [String]) async {
        if #available(iOS 26.0, *) {
            var ids = alarmKitIDs.compactMap(UUID.init(uuidString:))
            ids.append(reminderID)
            AlarmKitService.cancel(ids: Array(Set(ids)))
        }
        NotificationService.cancel(ids: notificationIDs)
        await NotificationService.cancelAll(for: reminderID)
    }
}
