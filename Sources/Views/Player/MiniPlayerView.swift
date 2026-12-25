import SwiftUI

/// Плавающий мини-плеер из стекла над таб-баром.
/// Тап или свайп вверх — открыть плеер, свайп влево/вправо — следующий/предыдущий трек.
struct MiniPlayerView: View {
    @ObservedObject private var appleInfo = NowPlayingAppleInfo.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var dislikes = Dislikes.shared
    @ObservedObject private var live = LiveRadio.shared
    static let height: CGFloat = 66

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var artwork = NowPlayingArtwork.shared
    @AppStorage("dynamicPlayerColor") private var dynamicColor = true
    @Environment(\.accent) private var accent

    @State private var dragOffset: CGFloat = 0

    var body: some View {
        if let track = player.currentTrack {
            content(for: track)
        }
    }

    /// Цвет кнопки и прогресса — из обложки играющего трека
    private var tint: Color {
        dynamicColor ? artwork.palette.accent : accent
    }

    private var progress: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(max(player.currentTime / player.duration, 0), 1))
    }

    private func content(for track: PlayerTrack) -> some View {
        let display = appleInfo.display(for: track)

        return HStack(spacing: 12) {
            NowPlayingArtworkView(track: track, cornerRadius: 14)
                .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 2) {
                Text(display.title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                Text(display.artist)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(track.id)
            .transition(.opacity)

            // Кнопки стоят вплотную (поля у значков свои), чтобы названию осталось место
            HStack(spacing: 0) {
                if Dislikes.canMark(track) {
                    dislikeButton(for: track)
                }

                favoriteButton(for: track)

                playPauseButton
                    .padding(.horizontal, 4)

                nextButton
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .overlay(alignment: .bottom) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Palette.stroke)
                    Capsule()
                        .fill(tint)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 22)
            .padding(.bottom, 5)
        }
        .glass(cornerRadius: 24, tint: dynamicColor ? artwork.palette.soft : nil, shadow: true)
        .animation(.easeInOut(duration: 0.5), value: artwork.palette)
        .offset(x: dragOffset)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture {
            AppRouter.shared.expandPlayer()
        }
        .gesture(swipeGesture)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Сейчас играет: \(display.title), \(display.artist)")
    }

    /// 👎 — песня больше не включится сама, играет следующая. Второе нажатие у отмеченной снимает отметку
    private func dislikeButton(for track: PlayerTrack) -> some View {
        let isDisliked = dislikes.contains(track)
        return Button {
            dislikes.toggle(track)
        } label: {
            Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(isDisliked ? tint : Palette.textSecondary)
                .frame(width: 36, height: 44)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
        .accessibilityLabel(isDisliked ? "Снять отметку «не нравится»" : "Не нравится")
    }

    /// ♥ прямо в мини-плеере — отметить понравившуюся песню (например, на радио), не открывая плеер
    @ViewBuilder
    private func favoriteButton(for track: PlayerTrack) -> some View {
        if LiveRadio.isLive(track) {
            liveSaveButton
        } else {
            trackFavoriteButton(for: track)
        }
    }

    /// Эфир: ♥ сохраняет песню, которая сейчас звучит на станции
    private var liveSaveButton: some View {
        Button {
            HapticManager.shared.triggerImpact(style: .light)
            live.saveCurrentSong()
        } label: {
            Group {
                if live.savingSong {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: "heart")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(Palette.textSecondary)
                }
            }
            .frame(width: 36, height: 44)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
        .disabled(live.nowPlaying == nil)
        .opacity(live.nowPlaying == nil ? 0.35 : 1)
        .accessibilityLabel("Сохранить звучащую песню в избранное")
    }

    private func trackFavoriteButton(for track: PlayerTrack) -> some View {
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)
        return Button {
            playlists.toggleFavorite(track: track.toPlaylistTrack())
            HapticManager.shared.triggerImpact(style: .light)
            AppRouter.shared.showToast(isFavorite ? "Убрано из избранного" : "Добавлено в избранное", icon: isFavorite ? "heart.slash" : "heart.fill")
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(isFavorite ? tint : Palette.textSecondary)
                .frame(width: 36, height: 44)
                .scaleEffect(isFavorite ? 1.05 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFavorite)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
        .accessibilityLabel(isFavorite ? "Убрать из избранного" : "В избранное")
    }

    private var playPauseButton: some View {
        Button {
            HapticManager.shared.triggerImpact(style: .medium)
            player.togglePlayPause()
        } label: {
            ZStack {
                Circle()
                    .fill(tint)
                    .frame(width: 42, height: 42)
                if player.playbackState == .loading {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: player.playbackState == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .offset(x: player.playbackState == .playing ? 0 : 1)
                }
            }
            .frame(width: 44, height: 44)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.88))
        .accessibilityLabel(player.playbackState == .playing ? "Пауза" : "Воспроизвести")
    }

    private var nextButton: some View {
        Button {
            HapticManager.shared.triggerImpact(style: .light)
            player.nextTrack()
        } label: {
            Image(systemName: "forward.fill")
                .font(.system(size: 18))
                .foregroundColor(Palette.textPrimary)
                .frame(width: 38, height: 44)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
        .accessibilityLabel("Следующий трек")
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                let horizontal = value.translation.width
                if abs(horizontal) > abs(value.translation.height) {
                    dragOffset = horizontal * 0.55
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) && abs(dx) > 70 {
                    HapticManager.shared.triggerImpact(style: .light)
                    if dx < 0 {
                        player.nextTrack()
                    } else {
                        player.previousTrack()
                    }
                } else if dy < -30 {
                    AppRouter.shared.expandPlayer()
                }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                    dragOffset = 0
                }
            }
    }
}
