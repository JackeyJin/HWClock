//
//  AlarmIntents.swift
//  HWClock
//

import AppIntents
import Foundation

/// 系统闹钟「关闭」按钮：停止 App 内响铃状态。
struct StopHWAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "关闭闹钟"
    static var description = IntentDescription("关闭 HWClock 闹钟")

    @Parameter(title: "Reminder ID")
    var reminderID: String

    init() {
        self.reminderID = ""
    }

    init(reminderID: String) {
        self.reminderID = reminderID
    }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            AlarmController.shared.dismissAlarm()
        }
        return .result()
    }
}

/// 系统闹钟次要按钮：打开 App 并进入响铃页（便于播放完整自定义曲目）。
struct OpenHWAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "打开闹钟"
    static var description = IntentDescription("打开 HWClock 响铃界面")

    @Parameter(title: "Reminder ID")
    var reminderID: String

    init() {
        self.reminderID = ""
    }

    init(reminderID: String) {
        self.reminderID = reminderID
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: reminderID) else { return .result() }
        await MainActor.run {
            AlarmController.shared.presentAlarm(reminderID: id)
        }
        return .result()
    }
}
