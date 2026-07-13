//
//  HWAlarmMetadata.swift
//  HWClock
//

import AlarmKit
import Foundation

/// AlarmKit Live Activity / 系统闹钟 UI 携带的轻量元数据。
struct HWAlarmMetadata: AlarmMetadata {
    var reminderID: String
    var title: String
}
