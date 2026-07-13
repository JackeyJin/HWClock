//
//  AlarmController.swift
//  HWClock
//

import AlarmKit
import Foundation
import SwiftUI
import UserNotifications

@MainActor
@Observable
final class AlarmController: NSObject {
    static let shared = AlarmController()

    var ringingReminderID: UUID?
    var authorizationGranted = false
    /// AlarmKit 是否已授权（仅 iOS 26+ 有意义）
    var alarmKitAuthorized = false

    private var didConfigure = false
    private var isObservingAlarmKit = false

    private override init() {
        super.init()
        // 尽早挂上 delegate，避免冷启动点通知时响应丢失 → 只有通知、无响铃页/无声无振
        UNUserNotificationCenter.current().delegate = self
        NotificationService.registerCategories()
    }

    func configure() {
        guard !didConfigure else {
            Task { await refreshAuthorization() }
            return
        }
        didConfigure = true
        UNUserNotificationCenter.current().delegate = self
        NotificationService.registerCategories()
        Task {
            await refreshAuthorization()
            startObservingAlarmKitIfNeeded()
        }
    }

    private func refreshAuthorization() async {
        authorizationGranted = await AlarmSchedulingService.requestAuthorization()
        if #available(iOS 26.0, *) {
            alarmKitAuthorized = AlarmKitService.isAuthorized
        }
    }

    private func startObservingAlarmKitIfNeeded() {
        guard #available(iOS 26.0, *) else { return }
        guard !isObservingAlarmKit else { return }
        isObservingAlarmKit = true
        Task { await observeAlarmKitUpdates() }
    }

    @available(iOS 26.0, *)
    private func observeAlarmKitUpdates() async {
        for await alarms in AlarmManager.shared.alarmUpdates {
            for alarm in alarms where alarm.state == .alerting {
                let reminderID = AlarmKitService.mappedReminderID(forAlarmID: alarm.id) ?? alarm.id
                presentAlarm(reminderID: reminderID)
            }
        }
    }

    func presentAlarm(reminderID: UUID) {
        let alreadyRinging = ringingReminderID == reminderID && AlarmMusicService.shared.isPlaying
        ringingReminderID = reminderID
        // 不等待响铃页 onAppear：通知到达/点击后立刻尝试发声与振动
        if !alreadyRinging {
            AlarmMusicService.shared.playFallbackAlarm()
        }
    }

    func dismissAlarm() {
        let reminderID = ringingReminderID
        ringingReminderID = nil
        AlarmMusicService.shared.stop()
        if #available(iOS 26.0, *) {
            if let reminderID {
                AlarmKitService.stopAlertingAlarms(forReminderID: reminderID)
            } else if let alarms = try? AlarmManager.shared.alarms {
                for alarm in alarms where alarm.state == .alerting {
                    try? AlarmManager.shared.stop(id: alarm.id)
                }
            }
        }
    }

    /// 冷启动或前台激活时：若有最近送达的闹钟通知 / 系统闹钟仍在响，补进响铃态。
    func recoverDeliveredAlarmIfNeeded() async {
        guard ringingReminderID == nil else { return }

        if #available(iOS 26.0, *) {
            if let alarms = try? AlarmManager.shared.alarms,
               let alerting = alarms.first(where: { $0.state == .alerting }) {
                let reminderID = AlarmKitService.mappedReminderID(forAlarmID: alerting.id) ?? alerting.id
                presentAlarm(reminderID: reminderID)
                return
            }
        }

        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let cutoff = Date().addingTimeInterval(-5 * 60)
        let candidates = delivered
            .filter { $0.request.content.categoryIdentifier == NotificationService.categoryID }
            .filter { $0.date >= cutoff }
            .sorted { $0.date > $1.date }

        guard let latest = candidates.first,
              let idString = latest.request.content.userInfo["reminderID"] as? String,
              let id = UUID(uuidString: idString) else { return }
        presentAlarm(reminderID: id)
    }
}

extension AlarmController: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let idString = notification.request.content.userInfo["reminderID"] as? String
        // 前台由 App 内 AVAudioPlayer 长播；再要系统 .sound 会打断 session，导致「有横幅无持续铃声」
        completionHandler([.banner, .list, .badge])
        Task { @MainActor in
            if let idString, let id = UUID(uuidString: idString) {
                presentAlarm(reminderID: id)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let idString = response.notification.request.content.userInfo["reminderID"] as? String
        let action = response.actionIdentifier
        Task { @MainActor in
            if action == NotificationService.stopActionID {
                dismissAlarm()
            } else if let idString, let id = UUID(uuidString: idString) {
                presentAlarm(reminderID: id)
            }
            completionHandler()
        }
    }
}
