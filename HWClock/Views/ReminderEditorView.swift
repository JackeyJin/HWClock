//
//  ReminderEditorView.swift
//  HWClock
//

import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ReminderEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var reminder: Reminder
    var isNew: Bool

    @State private var showAudioFileImporter = false
    @State private var isPreparingSound = false
    @State private var musicWarning: String?
    @State private var timeDate: Date = Date()
    @State private var selectedBackgroundItem: PhotosPickerItem?
    @State private var backgroundPreview: UIImage?
    @State private var isPreparingBackground = false
    @State private var backgroundWarning: String?
    @FocusState private var focusedField: EditorField?

    private enum EditorField: Hashable {
        case title
        case note
    }

    private var hasCustomSound: Bool {
        reminder.customSoundFileName != nil
            || reminder.musicTitle != nil
            || reminder.musicPersistentID != nil
    }

    private let weekdayLabels: [(Int, String)] = [
        (2, "一"), (3, "二"), (4, "三"), (5, "四"), (6, "五"), (7, "六"), (1, "日")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("标题", text: $reminder.title)
                        .focused($focusedField, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .note }

                    TextField("备注", text: $reminder.note, axis: .vertical)
                        .focused($focusedField, equals: .note)
                        .lineLimit(3...8)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }

                    Toggle("启用", isOn: $reminder.isEnabled)
                }

                Section("提醒类型") {
                    Picker("类型", selection: $reminder.kindRaw) {
                        ForEach(ReminderKind.allCases) { kind in
                            Label(kind.title, systemImage: kind.systemImage)
                                .tag(kind.rawValue)
                        }
                    }
                }

                Section("时间") {
                    DatePicker(
                        "提醒时刻",
                        selection: $timeDate,
                        displayedComponents: .hourAndMinute
                    )
                    .onChange(of: timeDate) { _, newValue in
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                        reminder.hour = comps.hour ?? 8
                        reminder.minute = comps.minute ?? 0
                    }
                }

                scheduleSection

                Section("提前提醒") {
                    Toggle("当天提醒", isOn: $reminder.remindOnDay)
                    Toggle("提前一天", isOn: $reminder.advanceOneDay)
                    Toggle("提前一周", isOn: $reminder.advanceOneWeek)
                    Text("节日类提醒可同时勾选；普通闹钟通常只需「当天提醒」。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("提醒音乐") {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(reminder.musicDisplayName)
                            if let musicWarning {
                                Text(musicWarning)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text("支持从文件 App / iCloud 选择 mp3、m4a、wav 等本地音频。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isPreparingSound {
                            ProgressView()
                        }
                    }

                    Button {
                        focusedField = nil
                        showAudioFileImporter = true
                    } label: {
                        Label("从文件选择音频", systemImage: "folder")
                    }
                    .disabled(isPreparingSound)

                    if hasCustomSound {
                        Button("恢复系统默认铃声", role: .destructive) {
                            AlarmMusicService.shared.clearAllSounds(
                                for: reminder.reminderID,
                                notificationFileName: reminder.customSoundFileName
                            )
                            reminder.musicPersistentID = nil
                            reminder.musicTitle = nil
                            reminder.musicArtist = nil
                            reminder.customSoundFileName = nil
                            musicWarning = nil
                        }
                    }
                }

                Section("响铃背景") {
                    if let backgroundPreview {
                        Image(uiImage: backgroundPreview)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(reminder.hasCustomBackground ? "已设置自定义背景" : "默认渐变背景")
                            if let backgroundWarning {
                                Text(backgroundWarning)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                Text("闹钟响起时全屏显示，可从相册选择图片。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isPreparingBackground {
                            ProgressView()
                        }
                    }

                    PhotosPicker(
                        selection: $selectedBackgroundItem,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        Label(
                            reminder.hasCustomBackground ? "更换背景图" : "从相册选择背景图",
                            systemImage: "photo.on.rectangle"
                        )
                    }
                    .disabled(isPreparingBackground)
                    .onChange(of: selectedBackgroundItem) { _, newItem in
                        guard let newItem else { return }
                        Task { await applyBackground(from: newItem) }
                    }

                    if reminder.hasCustomBackground {
                        Button("恢复默认背景", role: .destructive) {
                            AlarmBackgroundImageService.clear(
                                for: reminder.reminderID,
                                fileName: reminder.backgroundImageFileName
                            )
                            reminder.backgroundImageFileName = nil
                            backgroundPreview = nil
                            selectedBackgroundItem = nil
                            backgroundWarning = nil
                        }
                    }
                }

                if !isNew {
                    Section {
                        Button("删除提醒", role: .destructive) {
                            Task {
                                let ids = reminder.notificationIDs
                                let alarmKitIDs = reminder.alarmKitIDs
                                let reminderID = reminder.reminderID
                                AlarmMusicService.shared.clearAllSounds(
                                    for: reminderID,
                                    notificationFileName: reminder.customSoundFileName
                                )
                                AlarmBackgroundImageService.clear(
                                    for: reminderID,
                                    fileName: reminder.backgroundImageFileName
                                )
                                modelContext.delete(reminder)
                                await AlarmSchedulingService.cancelAll(
                                    forReminderID: reminderID,
                                    notificationIDs: ids,
                                    alarmKitIDs: alarmKitIDs
                                )
                                dismiss()
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                KeyboardDismissTapInstaller {
                    focusedField = nil
                }
            }
            .navigationTitle(isNew ? "新建提醒" : "编辑提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        focusedField = nil
                        if isNew {
                            AlarmMusicService.shared.clearAllSounds(
                                for: reminder.reminderID,
                                notificationFileName: reminder.customSoundFileName
                            )
                            AlarmBackgroundImageService.clear(
                                for: reminder.reminderID,
                                fileName: reminder.backgroundImageFileName
                            )
                            modelContext.delete(reminder)
                        }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储") {
                        focusedField = nil
                        Task { await save() }
                    }
                    .disabled(
                        isPreparingSound
                            || isPreparingBackground
                            || reminder.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        focusedField = nil
                    }
                }
            }
            .onAppear {
                timeDate = Calendar.current.date(
                    bySettingHour: reminder.hour,
                    minute: reminder.minute,
                    second: 0,
                    of: Date()
                ) ?? Date()
                if reminder.kind == .alarm,
                   reminder.weekdays.isEmpty,
                   reminder.oneShotDate == nil {
                    reminder.oneShotDate = Calendar.current.startOfDay(for: Date())
                }
                backgroundPreview = AlarmBackgroundImageService.loadImage(
                    fileName: reminder.backgroundImageFileName
                )
            }
            .fileImporter(
                isPresented: $showAudioFileImporter,
                allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav, .aiff],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    Task { await applyLocalAudio(url) }
                case .failure:
                    musicWarning = "未能打开所选文件，请重试。"
                }
            }
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        switch reminder.kind {
        case .alarm:
            Section("重复") {
                HStack(spacing: 8) {
                    ForEach(weekdayLabels, id: \.0) { day, label in
                        let selected = reminder.weekdays.contains(day)
                        Button {
                            var days = reminder.weekdays
                            if selected {
                                days.removeAll { $0 == day }
                            } else {
                                days.append(day)
                            }
                            reminder.weekdays = days
                        } label: {
                            Text(label)
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 36, height: 36)
                                .background(selected ? Color.accentColor : Color.secondary.opacity(0.15))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)

                if reminder.weekdays.isEmpty {
                    DatePicker(
                        "日期",
                        selection: Binding(
                            get: { reminder.oneShotDate ?? Date() },
                            set: { reminder.oneShotDate = $0 }
                        ),
                        in: Date()...,
                        displayedComponents: .date
                    )
                    Text("未选重复日时，将在指定日期响铃一次。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

        case .lastSaturdayOfMonth:
            Section("规则") {
                Text("每月最后一个星期六，按上方时刻提醒。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

        case .lunarBirthday:
            Section("农历日期") {
                Stepper("农历月：\(reminder.lunarMonth)", value: $reminder.lunarMonth, in: 1...12)
                Stepper("农历日：\(reminder.lunarDay)", value: $reminder.lunarDay, in: 1...30)
            }

        case .solarBirthday, .customDate:
            Section(reminder.kind == .solarBirthday ? "公历生日" : "日期") {
                Stepper("月份：\(reminder.month)", value: $reminder.month, in: 1...12)
                Stepper("日期：\(reminder.day)", value: $reminder.day, in: 1...31)
                if reminder.kind == .solarBirthday {
                    Text("每年重复。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("最近一次该月日提醒（可配合提前提醒）。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func applyBackground(from item: PhotosPickerItem) async {
        isPreparingBackground = true
        defer { isPreparingBackground = false }

        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                backgroundWarning = "无法读取所选图片，请换一张再试。"
                return
            }

            guard let fileName = AlarmBackgroundImageService.save(
                image: image,
                for: reminder.reminderID,
                replacing: reminder.backgroundImageFileName
            ) else {
                backgroundWarning = "保存背景图失败，请重试。"
                return
            }

            reminder.backgroundImageFileName = fileName
            backgroundPreview = AlarmBackgroundImageService.loadImage(fileName: fileName)
            backgroundWarning = nil
        } catch {
            backgroundWarning = "无法读取所选图片，请换一张再试。"
        }
    }

    private func applyLocalAudio(_ url: URL) async {
        isPreparingSound = true
        defer { isPreparingSound = false }

        AlarmMusicService.shared.clearAllSounds(
            for: reminder.reminderID,
            notificationFileName: reminder.customSoundFileName
        )

        let result = await AlarmMusicService.shared.prepareFromLocalFile(
            url: url,
            reminderID: reminder.reminderID
        )

        reminder.musicPersistentID = "local-file"
        reminder.musicTitle = result.displayTitle
        reminder.musicArtist = "本地文件"
        reminder.customSoundFileName = result.notificationFileName

        if result.playbackOK, result.notificationFileName != nil {
            musicWarning = nil
        } else if result.playbackOK {
            musicWarning = "App 内可循环播放该音频；系统通知将使用默认铃声。"
        } else if result.notificationFileName != nil {
            musicWarning = "通知短铃已就绪，但 App 内长播准备失败，打开响铃页时可能回退默认铃。"
        } else {
            reminder.musicPersistentID = nil
            reminder.musicTitle = nil
            reminder.musicArtist = nil
            musicWarning = "无法读取该音频文件，请换用 mp3 / m4a / wav 后再试。"
        }
    }

    private func save() async {
        // 若用户关掉了全部提前提醒开关，至少保留「当天提醒」，否则不会注册任何通知
        if !reminder.remindOnDay && !reminder.advanceOneDay && !reminder.advanceOneWeek {
            reminder.remindOnDay = true
        }
        if reminder.kind == .alarm,
           reminder.weekdays.isEmpty,
           reminder.oneShotDate == nil {
            reminder.oneShotDate = Calendar.current.startOfDay(for: Date())
        }

        _ = await AlarmSchedulingService.requestAuthorization()
        try? modelContext.save()
        await AlarmSchedulingService.schedule(reminder: reminder)
        dismiss()
    }
}

/// 点击键盘外区域收起键盘；不拦截输入框本身的点击，也不取消其它控件触摸。
private struct KeyboardDismissTapInstaller: UIViewRepresentable {
    var onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDismiss: onDismiss)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        context.coordinator.installIfNeeded(from: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onDismiss = onDismiss
        context.coordinator.installIfNeeded(from: uiView)
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onDismiss: () -> Void
        private weak var window: UIWindow?
        private var gesture: UITapGestureRecognizer?

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
        }

        func installIfNeeded(from view: UIView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else { return }
                if self.gesture != nil, self.window === window { return }
                self.uninstall()
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
                tap.cancelsTouchesInView = false
                tap.delegate = self
                window.addGestureRecognizer(tap)
                self.gesture = tap
                self.window = window
            }
        }

        func uninstall() {
            if let gesture, let window {
                window.removeGestureRecognizer(gesture)
            }
            gesture = nil
            window = nil
        }

        @objc private func handleTap() {
            onDismiss()
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil,
                from: nil,
                for: nil
            )
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView {
                    return false
                }
                // 键盘本身区域不处理
                if String(describing: type(of: current)).contains("Keyboard") {
                    return false
                }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
