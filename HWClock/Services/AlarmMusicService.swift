//
//  AlarmMusicService.swift
//  HWClock
//

import AudioToolbox
import AVFoundation
import Foundation
import MediaPlayer
import UIKit

@MainActor
@Observable
final class AlarmMusicService {
    static let shared = AlarmMusicService()

    private(set) var isPlaying = false

    private var audioPlayer: AVAudioPlayer?
    private let musicPlayer = MPMusicPlayerController.applicationMusicPlayer
    private var vibrateTimer: Timer?
    private var musicPlayerWatchdog: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var playbackGeneration = 0
    private var shouldKeepPlaying = false

    private init() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            self.handleInterruption(notification)
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            self?.resumeIfNeeded()
        }
    }

    var libraryAuthorized: Bool {
        MPMediaLibrary.authorizationStatus() == .authorized
    }

    func requestLibraryAccess() async -> Bool {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                MPMediaLibrary.requestAuthorization { newStatus in
                    continuation.resume(returning: newStatus == .authorized)
                }
            }
        default:
            return false
        }
    }

    /// 将选中曲目导出为通知可用的短铃声（≤30 秒，放入 Library/Sounds）。
    func prepareNotificationSound(for item: MPMediaItem, reminderID: UUID) async -> String? {
        guard let assetURL = item.assetURL else {
            // DRM / Apple Music 流媒体曲目通常无本地 assetURL
            return nil
        }
        return await prepareNotificationSound(from: assetURL, reminderID: reminderID)
    }

    /// 为 App 内长循环播放准备完整（或尽可能长）曲目副本，与通知短音分离。
    @discardableResult
    func preparePlaybackSound(for item: MPMediaItem, reminderID: UUID) async -> Bool {
        guard let assetURL = item.assetURL else { return false }
        return await preparePlaybackSound(from: assetURL, reminderID: reminderID)
    }

    /// 从用户选取的本地音频文件准备通知短音 + App 内长播文件。
    func prepareFromLocalFile(
        url: URL,
        reminderID: UUID
    ) async -> (notificationFileName: String?, playbackOK: Bool, displayTitle: String) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let displayTitle = url.deletingPathExtension().lastPathComponent
        // 先拷到临时目录，避免安全作用域 URL 在异步导出中失效
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("import_\(UUID().uuidString)")
            .appendingPathExtension(url.pathExtension.isEmpty ? "m4a" : url.pathExtension)
        do {
            try? FileManager.default.removeItem(at: tempURL)
            try FileManager.default.copyItem(at: url, to: tempURL)
        } catch {
            return (nil, false, displayTitle)
        }
        defer { try? FileManager.default.removeItem(at: tempURL) }

        clearAllSounds(for: reminderID, notificationFileName: nil)

        let playbackOK = await preparePlaybackSound(from: tempURL, reminderID: reminderID)
        let notificationName = await prepareNotificationSound(from: tempURL, reminderID: reminderID)
        return (notificationName, playbackOK, displayTitle)
    }

    @discardableResult
    private func preparePlaybackSound(from assetURL: URL, reminderID: UUID) async -> Bool {
        let dir = playbackDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let outputURL = playbackFileURL(for: reminderID)

        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        do {
            // 完整曲目；上限防止极端长音频占满磁盘
            try await exportAudioClip(from: assetURL, to: outputURL, maxSeconds: 60 * 15, format: .m4a)
            return (try? AVAudioPlayer(contentsOf: outputURL)) != nil
        } catch {
            // 导出失败时直接复制原始文件（仅用于 App 内播放，绝不放进 Library/Sounds）
            // 扩展名虽为 .m4a，AVAudioPlayer 通常按内容识别格式
            do {
                try FileManager.default.copyItem(at: assetURL, to: outputURL)
                return (try? AVAudioPlayer(contentsOf: outputURL)) != nil
            } catch {
                return false
            }
        }
    }

    /// 将本地/可访问的音频导出为通知可用的短铃声。
    private func prepareNotificationSound(from assetURL: URL, reminderID: UUID) async -> String? {
        let soundsDir = soundsDirectory()
        try? FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)

        let fileName = "alarm_\(reminderID.uuidString.lowercased()).wav"
        let outputURL = soundsDir.appendingPathComponent(fileName)

        for ext in ["wav", "caf", "m4a"] {
            let stale = soundsDir.appendingPathComponent(
                "alarm_\(reminderID.uuidString.lowercased()).\(ext)"
            )
            if FileManager.default.fileExists(atPath: stale.path) {
                try? FileManager.default.removeItem(at: stale)
            }
        }

        do {
            try await exportAudioClip(from: assetURL, to: outputURL, maxSeconds: 29, format: .wavPCM)
            guard (try? AVAudioPlayer(contentsOf: outputURL)) != nil else {
                try? FileManager.default.removeItem(at: outputURL)
                return nil
            }
            return fileName
        } catch {
            return nil
        }
    }

    /// 响铃时若缺少长播文件，尝试按 persistentID 补导出（兼容旧数据）。
    @discardableResult
    func ensurePlaybackSound(for reminder: Reminder) async -> Bool {
        let url = playbackFileURL(for: reminder.reminderID)
        if FileManager.default.fileExists(atPath: url.path),
           (try? AVAudioPlayer(contentsOf: url)) != nil {
            return true
        }
        guard let item = mediaItem(forPersistentID: reminder.musicPersistentID) else { return false }
        return await preparePlaybackSound(for: item, reminderID: reminder.reminderID)
    }

    func clearNotificationSound(fileName: String?) {
        guard let fileName, !fileName.isEmpty else { return }
        let url = soundsDirectory().appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
    }

    func clearPlaybackSound(for reminderID: UUID) {
        let url = playbackFileURL(for: reminderID)
        try? FileManager.default.removeItem(at: url)
    }

    func clearAllSounds(for reminderID: UUID, notificationFileName: String?) {
        clearNotificationSound(fileName: notificationFileName)
        // 兼容历史 caf 文件名
        let soundsDir = soundsDirectory()
        for ext in ["wav", "caf", "m4a"] {
            let stale = soundsDir.appendingPathComponent(
                "alarm_\(reminderID.uuidString.lowercased()).\(ext)"
            )
            try? FileManager.default.removeItem(at: stale)
        }
        clearPlaybackSound(for: reminderID)
    }

    /// 在尚未解析到 Reminder 时先响铃+振动，避免冷启动竞态导致完全静音。
    func playFallbackAlarm() {
        shouldKeepPlaying = true
        beginPlaybackSession()
        startVibration()
        playLoopingDefaultTone()
        isPlaying = true
    }

    func playAlarm(for reminder: Reminder) {
        shouldKeepPlaying = true
        beginPlaybackSession()
        startVibration()

        let generation = playbackGeneration

        // 1) App 内专用完整曲目（与通知 ≤30s 短音分离）
        let playbackURL = playbackFileURL(for: reminder.reminderID)
        if FileManager.default.fileExists(atPath: playbackURL.path),
           startLoopingPlayer(at: playbackURL) {
            isPlaying = true
            return
        }

        // 2) 直接用媒体库本地 assetURL 长播（完整曲目可循环）
        if let item = mediaItem(forPersistentID: reminder.musicPersistentID),
           let assetURL = item.assetURL,
           startLoopingPlayer(at: assetURL) {
            isPlaying = true
            // 后台补一份长播文件，下次更稳
            Task { _ = await preparePlaybackSound(for: item, reminderID: reminder.reminderID) }
            return
        }

        // 3) 通知短音作为次优循环源（兼容旧 .caf / 新 .wav）
        if let fileName = reminder.customSoundFileName {
            let url = soundsDirectory().appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path),
               startLoopingPlayer(at: url) {
                isPlaying = true
                return
            }
        }
        for ext in ["wav", "caf"] {
            let url = soundsDirectory().appendingPathComponent(
                "alarm_\(reminder.reminderID.uuidString.lowercased()).\(ext)"
            )
            if FileManager.default.fileExists(atPath: url.path),
               startLoopingPlayer(at: url) {
                isPlaying = true
                return
            }
        }

        // 4) DRM / 无 assetURL：applicationMusicPlayer 经常「假播放」无声。
        //    同时开默认铃循环，并短时观察；若 Music 真的出声再停默认铃。
        if let idString = reminder.musicPersistentID,
           let persistentID = UInt64(idString),
           startMusicPlayer(persistentID: persistentID) {
            playLoopingDefaultTone()
            isPlaying = true
            watchMusicPlayerFallback(generation: generation)
            return
        }

        // 5) 默认铃声：AVAudioPlayer 无限循环
        playLoopingDefaultTone()
        isPlaying = true
    }

    func stop() {
        shouldKeepPlaying = false
        playbackGeneration &+= 1
        musicPlayerWatchdog?.cancel()
        musicPlayerWatchdog = nil
        audioPlayer?.stop()
        audioPlayer = nil
        musicPlayer.stop()
        stopVibration()
        isPlaying = false
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Playback helpers

    private func beginPlaybackSession() {
        playbackGeneration &+= 1
        musicPlayerWatchdog?.cancel()
        musicPlayerWatchdog = nil
        audioPlayer?.stop()
        audioPlayer = nil
        musicPlayer.stop()
        activatePlaybackSession()
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func activatePlaybackSession() {
        do {
            // playback：忽略静音拨片，确保前台/应用内响铃可听见
            try AVAudioSession.sharedInstance().setCategory(
                .playback,
                mode: .default,
                options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]
            )
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // 再试一次最简配置
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
    }

    @discardableResult
    private func startLoopingPlayer(at url: URL) -> Bool {
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 1
            player.prepareToPlay()
            guard player.play() else { return false }
            audioPlayer = player
            return true
        } catch {
            return false
        }
    }

    private func playLoopingDefaultTone() {
        if let bundled = Bundle.main.url(forResource: "default_alarm", withExtension: "wav"),
           startLoopingPlayer(at: bundled) {
            return
        }
        let generated = defaultAlarmToneURL()
        if startLoopingPlayer(at: generated) {
            return
        }
        // 极端情况下生成失败：用定时器重复系统音（不依赖 completion）
        startTimerBasedSystemSoundLoop()
    }

    private func startMusicPlayer(persistentID: UInt64) -> Bool {
        let query = MPMediaQuery.songs()
        let filter = MPMediaPropertyPredicate(
            value: persistentID,
            forProperty: MPMediaItemPropertyPersistentID
        )
        query.addFilterPredicate(filter)
        guard let items = query.items, !items.isEmpty else { return false }
        musicPlayer.setQueue(with: MPMediaItemCollection(items: items))
        musicPlayer.repeatMode = .one
        musicPlayer.play()
        return true
    }

    /// Music 播放器常假播放；默认铃已在播。若检测到进度真正前进则停掉默认铃，否则停 Music。
    private func watchMusicPlayerFallback(generation: Int) {
        musicPlayerWatchdog?.cancel()
        musicPlayerWatchdog = Task { @MainActor in
            let t0 = musicPlayer.currentPlaybackTime
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, generation == playbackGeneration, shouldKeepPlaying else { return }

            let t1 = musicPlayer.currentPlaybackTime
            let advanced = (t1 - t0) > 0.4
            let statePlaying = musicPlayer.playbackState == .playing

            if statePlaying && advanced {
                // Music 真的在出声：停掉垫底默认铃，避免双声道叠音
                audioPlayer?.stop()
                audioPlayer = nil
                isPlaying = true
            } else {
                musicPlayer.stop()
                if audioPlayer?.isPlaying != true {
                    playLoopingDefaultTone()
                }
                isPlaying = true
            }
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard shouldKeepPlaying else { return }
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .began:
            break
        case .ended:
            let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            if options.contains(.shouldResume) || shouldKeepPlaying {
                resumeIfNeeded()
            }
        @unknown default:
            break
        }
    }

    private func resumeIfNeeded() {
        guard shouldKeepPlaying else { return }
        activatePlaybackSession()
        if let player = audioPlayer {
            if !player.isPlaying {
                player.play()
            }
        } else {
            playLoopingDefaultTone()
        }
        if vibrateTimer == nil {
            startVibration()
        }
        isPlaying = true
    }

    private func startTimerBasedSystemSoundLoop() {
        // 仅作 AVAudioPlayer 生成失败时的最后兜底
        AudioServicesPlaySystemSound(SystemSoundID(1005))
        stopVibration()
        let combined = Timer(timeInterval: 1.35, repeats: true) { _ in
            AudioServicesPlaySystemSound(SystemSoundID(1005))
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        RunLoop.main.add(combined, forMode: .common)
        vibrateTimer = combined
    }

    private func startVibration() {
        stopVibration()
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()

        let timer = Timer(timeInterval: 1.0, repeats: true) { _ in
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        RunLoop.main.add(timer, forMode: .common)
        vibrateTimer = timer
    }

    private func stopVibration() {
        vibrateTimer?.invalidate()
        vibrateTimer = nil
    }

    private func mediaItem(forPersistentID idString: String?) -> MPMediaItem? {
        guard let idString, let persistentID = UInt64(idString) else { return nil }
        let query = MPMediaQuery.songs()
        let filter = MPMediaPropertyPredicate(
            value: persistentID,
            forProperty: MPMediaItemPropertyPersistentID
        )
        query.addFilterPredicate(filter)
        return query.items?.first
    }

    // MARK: - Paths

    private func soundsDirectory() -> URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return library.appendingPathComponent("Sounds", isDirectory: true)
    }

    private func playbackDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("AlarmPlayback", isDirectory: true)
    }

    private func playbackFileURL(for reminderID: UUID) -> URL {
        playbackDirectory().appendingPathComponent("alarm_\(reminderID.uuidString.lowercased()).m4a")
    }

    private func defaultAlarmToneURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let url = support.appendingPathComponent("hwclock_default_alarm.wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? writeDefaultAlarmTone(to: url)
        }
        return url
    }

    /// 生成约 2 秒的双频报警音，供 AVAudioPlayer 无限循环。
    private func writeDefaultAlarmTone(to url: URL) throws {
        let sampleRate: Double = 44100
        let duration: Double = 2.0
        let frameCount = Int(sampleRate * duration)
        var data = Data()
        data.reserveCapacity(44 + frameCount * 2)

        func appendUInt32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }

        let dataSize = UInt32(frameCount * 2)
        data.append(contentsOf: Array("RIFF".utf8))
        appendUInt32(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendUInt32(16)
        appendUInt16(1) // PCM
        appendUInt16(1) // mono
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate * 2))
        appendUInt16(2)
        appendUInt16(16)
        data.append(contentsOf: Array("data".utf8))
        appendUInt32(dataSize)

        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            let burst = t.truncatingRemainder(dividingBy: 0.5) < 0.32
            let sample: Int16
            if burst {
                let freq: Double = t.truncatingRemainder(dividingBy: 1.0) < 0.5 ? 880 : 1174.7
                let value = sin(2 * Double.pi * freq * t) * 0.55
                sample = Int16(max(-1, min(1, value)) * Double(Int16.max))
            } else {
                sample = 0
            }
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        try data.write(to: url, options: .atomic)
    }

    // MARK: - Export

    private enum ExportFormat {
        case m4a
        case wavPCM
    }

    private func exportAudioClip(
        from sourceURL: URL,
        to outputURL: URL,
        maxSeconds: Double,
        format: ExportFormat
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        let end = min(CMTimeGetSeconds(duration), maxSeconds)

        let composition = AVMutableComposition()
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let compositionTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw NSError(domain: "AlarmMusicService", code: 1)
        }

        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: end, preferredTimescale: 600))
        try compositionTrack.insertTimeRange(range, of: track, at: .zero)

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        try? FileManager.default.removeItem(at: tempURL)

        guard let exportSession = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetAppleM4A
        ) else {
            throw NSError(domain: "AlarmMusicService", code: 2)
        }

        if #available(iOS 18.0, *) {
            try await exportSession.export(to: tempURL, as: .m4a)
        } else {
            exportSession.outputURL = tempURL
            exportSession.outputFileType = .m4a
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                exportSession.exportAsynchronously { continuation.resume() }
            }
            guard exportSession.status == .completed else {
                throw exportSession.error ?? NSError(domain: "AlarmMusicService", code: 3)
            }
        }

        switch format {
        case .m4a:
            if FileManager.default.fileExists(atPath: outputURL.path) {
                try? FileManager.default.removeItem(at: outputURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: outputURL)
        case .wavPCM:
            try convertExportedAudioToWAV(from: tempURL, to: outputURL)
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    private func convertExportedAudioToWAV(from input: URL, to output: URL) throws {
        let inputFile = try AVAudioFile(forReading: input)
        let format = inputFile.processingFormat
        let frameCount = AVAudioFrameCount(inputFile.length)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw NSError(domain: "AlarmMusicService", code: 4)
        }
        try inputFile.read(into: buffer)

        if FileManager.default.fileExists(atPath: output.path) {
            try? FileManager.default.removeItem(at: output)
        }

        let outputFile = try AVAudioFile(
            forWriting: output,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
        )
        try outputFile.write(from: buffer)
    }
}
