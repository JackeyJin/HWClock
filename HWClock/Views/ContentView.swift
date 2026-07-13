//
//  ContentView.swift
//  HWClock
//

import SwiftData
import SwiftUI

/// 用稳定 UUID 作为 sheet/cover 的 identity，避免 SwiftData `PersistentIdentifier`
/// 在首次持久化前后变化导致弹窗被系统自动关掉。
private struct IdentifiedUUID: Identifiable, Equatable {
    let id: UUID
}

private struct ReminderEditorSession: Identifiable {
    let id: UUID
    let isNew: Bool
    /// 直接持有模型引用，避免依赖 @Query 刷新时机导致 sheet 内容找不到对象。
    let reminder: Reminder

    init(reminder: Reminder, isNew: Bool) {
        self.id = reminder.reminderID
        self.isNew = isNew
        self.reminder = reminder
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Reminder.createdAt, order: .reverse) private var reminders: [Reminder]

    private var alarmController = AlarmController.shared
    @State private var editorSession: ReminderEditorSession?

    var body: some View {
        // 显式读取，确保 @Observable 能驱动 fullScreenCover / 响铃升级
        let ringingID = alarmController.ringingReminderID

        NavigationStack {
            Group {
                if reminders.isEmpty {
                    emptyState
                } else {
                    reminderList
                }
            }
            .navigationTitle("HWClock")
            .safeAreaInset(edge: .bottom) {
                if !alarmController.alarmKitAuthorized {
                    Text("未授权系统闹钟时，将回退为通知提醒（后台可能无法自动长播）。请在首次保存闹钟时允许「闹钟」权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        createReminder()
                    } label: {
                        Label("新建", systemImage: "plus")
                    }
                }
            }
            .sheet(item: $editorSession, onDismiss: {
                // SwiftData 会在编辑过程中自动持久化属性；关闭时补一次调度，
                // 避免未点「存储」时通知仍是旧时间。
                guard alarmController.ringingReminderID == nil else { return }
                Task { await refreshSchedules() }
            }) { session in
                ReminderEditorView(reminder: session.reminder, isNew: session.isNew)
                    .interactiveDismissDisabled(session.isNew)
            }
            .fullScreenCover(item: ringingSessionBinding) { session in
                if let reminder = reminders.first(where: { $0.reminderID == session.id }) {
                    AlarmRingingView(reminder: reminder) {
                        alarmController.dismissAlarm()
                    }
                } else {
                    // 冷启动时 @Query 可能尚未就绪：不要立刻 dismiss，否则会掐断声音
                    ZStack {
                        Color.black.ignoresSafeArea()
                        ProgressView("正在打开闹钟…")
                            .tint(.white)
                            .foregroundStyle(.white)
                    }
                }
            }
            .onChange(of: ringingID) { _, newID in
                upgradeAlarmAudioIfNeeded(for: newID)
            }
            .onChange(of: reminders.count) { _, _ in
                upgradeAlarmAudioIfNeeded(for: alarmController.ringingReminderID)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task {
                        await alarmController.recoverDeliveredAlarmIfNeeded()
                        upgradeAlarmAudioIfNeeded(for: alarmController.ringingReminderID)
                    }
                    // 响铃中不要重调度：cancelAll 会清掉刚送达的通知，干扰体验
                    guard alarmController.ringingReminderID == nil else { return }
                    Task { await refreshSchedules() }
                }
            }
            .task {
                alarmController.configure()
                // 给通知 didReceive / 冷启动恢复一点时间，避免启动时误清刚点开的通知
                try? await Task.sleep(nanoseconds: 500_000_000)
                await alarmController.recoverDeliveredAlarmIfNeeded()
                upgradeAlarmAudioIfNeeded(for: alarmController.ringingReminderID)
                guard alarmController.ringingReminderID == nil else { return }
                await refreshSchedules()
            }
        }
    }

    private func upgradeAlarmAudioIfNeeded(for reminderID: UUID?) {
        guard let reminderID,
              let reminder = reminders.first(where: { $0.reminderID == reminderID }) else {
            return
        }
        AlarmMusicService.shared.playAlarm(for: reminder)
        // 旧提醒可能只有 persistentID、没有长播文件：后台补导出后再次升级
            // 旧媒体库曲目或缺失长播文件时尝试补导出；本地文件则仅在已有副本时升级
            if reminder.musicPersistentID != nil || reminder.customSoundFileName != nil {
                Task {
                    let prepared = await AlarmMusicService.shared.ensurePlaybackSound(for: reminder)
                    guard prepared,
                          alarmController.ringingReminderID == reminderID else { return }
                    AlarmMusicService.shared.playAlarm(for: reminder)
                }
            }
    }

    private var ringingSessionBinding: Binding<IdentifiedUUID?> {
        Binding(
            get: {
                alarmController.ringingReminderID.map { IdentifiedUUID(id: $0) }
            },
            set: { newValue in
                if newValue == nil {
                    alarmController.dismissAlarm()
                }
            }
        )
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有提醒", systemImage: "alarm")
        } description: {
            Text("添加普通闹钟，或设置月末周六、农历生日等特殊提醒。")
        } actions: {
            Button("新建提醒") { createReminder() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var reminderList: some View {
        List {
            ForEach(reminders) { reminder in
                Button {
                    editorSession = ReminderEditorSession(reminder: reminder, isNew: false)
                } label: {
                    ReminderRowView(reminder: reminder)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        delete(reminder)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading) {
                    Button {
                        toggle(reminder)
                    } label: {
                        Label(reminder.isEnabled ? "关闭" : "开启", systemImage: reminder.isEnabled ? "bell.slash" : "bell")
                    }
                    .tint(reminder.isEnabled ? .orange : .green)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func createReminder() {
        let reminder = Reminder()
        // 未选重复日时，默认按「今天」作为一次性日期，避免 oneShotDate 为 nil 时语义不清
        reminder.oneShotDate = Calendar.current.startOfDay(for: Date())
        modelContext.insert(reminder)
        editorSession = ReminderEditorSession(reminder: reminder, isNew: true)
    }

    private func delete(_ reminder: Reminder) {
        let notificationIDs = reminder.notificationIDs
        let alarmKitIDs = reminder.alarmKitIDs
        let reminderID = reminder.reminderID
        let sound = reminder.customSoundFileName
        let background = reminder.backgroundImageFileName
        AlarmMusicService.shared.clearAllSounds(for: reminderID, notificationFileName: sound)
        AlarmBackgroundImageService.clear(for: reminderID, fileName: background)
        modelContext.delete(reminder)
        Task {
            await AlarmSchedulingService.cancelAll(
                forReminderID: reminderID,
                notificationIDs: notificationIDs,
                alarmKitIDs: alarmKitIDs
            )
        }
    }

    private func toggle(_ reminder: Reminder) {
        reminder.isEnabled.toggle()
        Task { await AlarmSchedulingService.schedule(reminder: reminder) }
    }

    private func refreshSchedules() async {
        for reminder in reminders {
            if reminder.isEnabled {
                await AlarmSchedulingService.schedule(reminder: reminder)
            } else {
                await AlarmSchedulingService.cancelAll(for: reminder)
            }
        }
        // 用持久化的 alarmKitIDs 重建内存映射，便于冷启动后反查
        if #available(iOS 26.0, *) {
            for reminder in reminders {
                for idString in reminder.alarmKitIDs {
                    if let alarmID = UUID(uuidString: idString) {
                        AlarmKitService.registerMapping(alarmID: alarmID, reminderID: reminder.reminderID)
                    }
                }
            }
        }
    }
}

struct ReminderRowView: View {
    let reminder: Reminder

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: reminder.kind.systemImage)
                .font(.title2)
                .foregroundStyle(reminder.isEnabled ? .orange : .secondary)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(reminder.title)
                        .font(.headline)
                        .foregroundStyle(reminder.isEnabled ? .primary : .secondary)
                    Spacer()
                    Text(reminder.timeDisplay)
                        .font(.title3.monospacedDigit().weight(.medium))
                        .foregroundStyle(reminder.isEnabled ? .primary : .secondary)
                }

                Text(reminder.kind.title + " · " + reminder.scheduleSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Label(reminder.advanceSummary, systemImage: "bell.badge")
                    Label(reminder.musicDisplayName, systemImage: "music.note")
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .opacity(reminder.isEnabled ? 1 : 0.55)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Reminder.self, inMemory: true)
}
