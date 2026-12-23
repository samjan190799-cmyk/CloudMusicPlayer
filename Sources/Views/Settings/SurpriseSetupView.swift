import SwiftUI

/// Тайный экран (5 нажатий на заголовок «Настройки»): написать послание и «зарядить» сюрприз —
/// он покажется один раз, когда приложение откроют в следующий раз. Всё хранится только на этом телефоне
struct SurpriseSetupView: View {
    @ObservedObject private var surprise = SurpriseCenter.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    @State private var title = ""
    @State private var message = ""
    @State private var signature = ""
    @State private var effect: SurpriseEffect = .hearts
    @State private var withSong = false
    @State private var loaded = false
    /// Песня в плеере на момент открытия экрана (без подписки на плеер — он часто обновляется, а тут печатают)
    @State private var nowPlaying: PlayerTrack? = nil
    @FocusState private var focused: Bool

    private var currentSong: PlayerTrack? {
        guard let track = nowPlaying, !LiveRadio.isLive(track) else { return nil }
        return track
    }

    private var note: SurpriseNote {
        let song = withSong ? (currentSong?.toPlaylistTrack() ?? surprise.draft.song) : nil
        return SurpriseNote(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            signature: signature.trimmingCharacters(in: .whitespacesAndNewlines),
            effect: effect,
            song: song
        )
    }

    private var canArm: Bool { !note.message.isEmpty || !note.title.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Capsule()
                    .fill(Palette.textTertiary.opacity(0.5))
                    .frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)

                VStack(alignment: .leading, spacing: 6) {
                    Text("🎁 Сюрприз")
                        .font(.appLargeTitle)
                        .foregroundColor(Palette.textPrimary)
                    Text("Послание покажется один раз — когда приложение откроют в следующий раз (после того как его свернут или закроют). Хранится только на этом телефоне.")
                        .font(.appBody)
                        .foregroundColor(Palette.textSecondary)
                }

                if surprise.isArmed {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(accent)
                        Text("Сюрприз заряжен — ждёт следующего открытия")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.textPrimary)
                        Spacer(minLength: 0)
                        Button("Отменить") {
                            surprise.disarm()
                            HapticManager.shared.triggerImpact(style: .light)
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.textSecondary)
                    }
                    .padding(14)
                    .glass(cornerRadius: 18)
                }

                field("Обращение", placeholder: "Например: Ани, это тебе ❤️", text: $title)

                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "Послание")
                    ZStack(alignment: .topLeading) {
                        if message.isEmpty {
                            Text("Напиши, что хочешь ей сказать…")
                                .font(.appBody)
                                .foregroundColor(Palette.textTertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                        }
                        TextEditor(text: $message)
                            .font(.appBody)
                            .focused($focused)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 150)
                    }
                    .padding(10)
                    .controlBackground(cornerRadius: 18)
                }

                field("Подпись", placeholder: "Например: Твой брат", text: $signature)

                VStack(alignment: .leading, spacing: 8) {
                    Eyebrow(text: "Анимация")
                    HStack(spacing: 8) {
                        ForEach(SurpriseEffect.allCases) { option in
                            Button {
                                effect = option
                                HapticManager.shared.triggerSelection()
                            } label: {
                                VStack(spacing: 4) {
                                    Text(option.emoji).font(.system(size: 24))
                                    Text(option.title)
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundColor(effect == option ? .white : Palette.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 64)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(effect == option ? colorScheme.selection(accent) : Palette.highlight)
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                        }
                    }
                }

                if let song = currentSong ?? surprise.draft.song?.toPlayerTrack() {
                    Toggle(isOn: $withSong) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Включить песню, когда откроет подарок")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Palette.textPrimary)
                            Text(song.display.title + " — " + song.display.artist)
                                .font(.appCaption)
                                .foregroundColor(Palette.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .tint(accent)
                    .padding(14)
                    .glass(cornerRadius: 18)
                } else {
                    Text("Чтобы с подарком включилась песня, включите её в плеере и откройте этот экран снова.")
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                }

                VStack(spacing: 10) {
                    Button {
                        let preview = note
                        focused = false
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            SurpriseCenter.shared.preview(preview)
                        }
                    } label: {
                        Label("Посмотреть, как будет", systemImage: "eye")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundColor(accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Capsule().fill(accent.opacity(0.12)))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.97))
                    .disabled(!canArm)

                    Button {
                        surprise.arm(note)
                        HapticManager.shared.triggerNotification(type: .success)
                        focused = false
                        dismiss()
                        AppRouter.shared.showToast("Сюрприз заряжен. Закройте приложение", icon: "gift.fill")
                    } label: {
                        Label(surprise.isArmed ? "Зарядить заново" : "Зарядить сюрприз", systemImage: "gift.fill")
                    }
                    .buttonStyle(PrimaryCapsuleButtonStyle())
                    .disabled(!canArm)
                    .opacity(canArm ? 1 : 0.5)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .onAppear {
            guard !loaded else { return }
            loaded = true
            nowPlaying = AudioPlayerManager.shared.currentTrack
            let draft = surprise.draft
            title = draft.title
            message = draft.message
            signature = draft.signature
            effect = draft.effect
            withSong = draft.song != nil
        }
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: label)
            TextField(placeholder, text: text)
                .font(.appBody)
                .padding(14)
                .controlBackground(cornerRadius: 18)
        }
    }
}
