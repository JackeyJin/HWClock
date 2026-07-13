//
//  HWClockApp.swift
//  HWClock
//
//  Created by JackeyJin on 14/7/2026.
//

import SwiftData
import SwiftUI

@main
struct HWClockApp: App {
    init() {
        // 必须在 UI 出现前设置，否则冷启动点开通知时 didReceive 可能丢失
        _ = AlarmController.shared
        AlarmController.shared.configure()
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Reminder.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(sharedModelContainer)
    }
}
