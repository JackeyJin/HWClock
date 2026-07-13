//
//  NotificationService.swift
//  HWClock
//

import AVFoundation
import Foundation
import UserNotifications

enum NotificationService {
    static let categoryID = "HWCLOCK_ALARM"
    static let stopActionID = "STOP_ALARM"
    static let openActionID = "OPEN_ALARM"

    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    static func registerCategories() {
        let stop = UNNotificationAction(
            identifier: stopActionID,
            title: "关闭",
            options: [.destructive]
        )
        let open = UNNotificationAction(
            identifier: openActionID,
            title: "打开闹钟",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: categoryID,
            actions: [open, stop],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    static func cancel(ids: [String]) {
        guard !ids.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    static func schedule(reminder: Reminder) async {
        // 先清掉该提醒的全部旧请求，再注册，避免 notificationIDs 不同步留下幽灵通知
        await cancelAll(for: reminder.reminderID)
        reminder.notificationIDs = []

        guard reminder.isEnabled else { return }

        let fireDates = SpecialDateCalculator.fireDates(for: reminder, limit: 20)
        var scheduledIDs: [String] = []

        for (index, date) in fireDates.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = notificationBody(for: reminder, fireDate: date)
            content.sound = notificationSound(for: reminder)
            content.categoryIdentifier = categoryID
            content.userInfo = [
                "reminderID": reminder.reminderID.uuidString,
                "kind": reminder.kindRaw
            ]
            content.interruptionLevel = .timeSensitive

            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second],
                from: date
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let stamp = Int(date.timeIntervalSince1970)
            let id = "\(reminder.reminderID.uuidString)-\(stamp)-\(index)"
            let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)

            do {
                try await UNUserNotificationCenter.current().add(request)
                scheduledIDs.append(id)
            } catch {
                continue
            }
        }

        reminder.notificationIDs = scheduledIDs
    }

    /// 取消某个提醒相关的全部待发/已送达通知（按 id 前缀匹配）。
    static func cancelAll(for reminderID: UUID) async {
        let prefix = reminderID.uuidString
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let pendingIDs = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !pendingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: pendingIDs)
        }
        let delivered = await center.deliveredNotifications()
        let deliveredIDs = delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        if !deliveredIDs.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: deliveredIDs)
        }
    }

    private static func notificationBody(for reminder: Reminder, fireDate: Date) -> String {
        var parts: [String] = [reminder.scheduleSummary]
        if !reminder.note.isEmpty {
            parts.append(reminder.note)
        }

        let eventDays = SpecialDateCalculator.nextOccurrenceDates(for: reminder, limit: 6)
        if let matched = eventDays.first(where: {
            let onDay = Calendar.current.date(
                bySettingHour: reminder.hour,
                minute: reminder.minute,
                second: 0,
                of: $0
            )
            let advanceDay = Calendar.current.date(byAdding: .day, value: -1, to: onDay ?? $0)
            let advanceWeek = Calendar.current.date(byAdding: .day, value: -7, to: onDay ?? $0)
            return Calendar.current.isDate(fireDate, inSameDayAs: onDay ?? $0)
                || (advanceDay.map { Calendar.current.isDate(fireDate, inSameDayAs: $0) } ?? false)
                || (advanceWeek.map { Calendar.current.isDate(fireDate, inSameDayAs: $0) } ?? false)
        }) {
            let onDayFire = Calendar.current.date(
                bySettingHour: reminder.hour,
                minute: reminder.minute,
                second: 0,
                of: matched
            )
            if let onDayFire, !Calendar.current.isDate(fireDate, inSameDayAs: onDayFire) {
                let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: fireDate), to: Calendar.current.startOfDay(for: matched)).day ?? 0
                if days == 1 {
                    parts.insert("提前一天提醒", at: 0)
                } else if days == 7 {
                    parts.insert("提前一周提醒", at: 0)
                }
            }
        }

        parts.append("铃声：\(reminder.musicDisplayName)")
        return parts.joined(separator: " · ")
    }

    private static func notificationSound(for reminder: Reminder) -> UNNotificationSound {
        if let fileName = reminder.customSoundFileName, !fileName.isEmpty {
            let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Sounds", isDirectory: true)
                .appendingPathComponent(fileName)
            // 文件存在但格式非法时，系统不会回退到默认音，通知会变成静音
            // 仅接受较短的 wav/caf；其它扩展名一律用系统默认音
            let ext = (fileName as NSString).pathExtension.lowercased()
            let allowed = ext == "wav" || ext == "caf" || ext == "aiff" || ext == "aif"
            if allowed,
               FileManager.default.fileExists(atPath: url.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber,
               size.intValue > 44,
               size.intValue < 5_000_000,
               (try? AVAudioPlayer(contentsOf: url)) != nil {
                return UNNotificationSound(named: UNNotificationSoundName(fileName))
            }
        }
        return .default
    }
}
