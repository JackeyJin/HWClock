//
//  AlarmRingingView.swift
//  HWClock
//

import SwiftUI

struct AlarmRingingView: View {
    let reminder: Reminder
    var onDismiss: () -> Void

    @State private var pulse = false
    @State private var backgroundImage: UIImage?

    var body: some View {
        ZStack {
            backgroundLayer

            VStack(spacing: 28) {
                Spacer()

                Image(systemName: reminder.kind.systemImage)
                    .font(.system(size: 64, weight: .light))
                    .foregroundStyle(.orange)
                    .scaleEffect(pulse ? 1.12 : 0.92)
                    .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)

                Text(reminder.timeDisplay)
                    .font(.system(size: 72, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2)

                VStack(spacing: 8) {
                    Text(reminder.title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(reminder.scheduleSummary)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                    Text(reminder.musicDisplayName)
                        .font(.footnote)
                        .foregroundStyle(.orange.opacity(0.9))
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 1)

                Spacer()

                Button {
                    onDismiss()
                } label: {
                    Text("关闭闹钟")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .padding(.horizontal, 32)
                .padding(.bottom, 48)
            }
        }
        .onAppear {
            pulse = true
            backgroundImage = AlarmBackgroundImageService.loadImage(
                fileName: reminder.backgroundImageFileName
            )
            // 用提醒专属铃声覆盖通知到达时的 fallback 响铃
            AlarmMusicService.shared.playAlarm(for: reminder)
            if reminder.musicPersistentID != nil || reminder.customSoundFileName != nil {
                Task {
                    let prepared = await AlarmMusicService.shared.ensurePlaybackSound(for: reminder)
                    if prepared {
                        AlarmMusicService.shared.playAlarm(for: reminder)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if let backgroundImage {
            Image(uiImage: backgroundImage)
                .resizable()
                .scaledToFill()
                .ignoresSafeArea()
                .overlay {
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.45),
                            Color.black.opacity(0.25),
                            Color.black.opacity(0.55)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                }
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.12, blue: 0.22),
                    Color(red: 0.18, green: 0.08, blue: 0.14),
                    Color(red: 0.05, green: 0.05, blue: 0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
    }
}
