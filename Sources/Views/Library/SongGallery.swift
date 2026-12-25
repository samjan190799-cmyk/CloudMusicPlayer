import SwiftUI

/// Песня в «Галерее»: обложка в рамке с паспарту, как картина на стене, и музейная табличка под ней.
/// Между работами — много воздуха: у каждой песни своё место и своя подпись.
struct GalleryCard: View {
    let artwork: ArtworkKey
    let title: String
    let artist: String
    let isCurrent: Bool
    let isPlaying: Bool
    /// Песня, которой ещё нет на iPhone: у таблички — кнопка загрузки, она же показывает проценты
    var downloadable: PlayerTrack? = nil
    /// Песня карточки: с 👎 получает значок (`DislikeMark`)
    var song: SongIdentity? = nil

    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            frame
            plaque
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(artist.isEmpty ? title : "\(title), \(artist)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// Рамка: широкое паспарту в тон обложки, обложка внутри, под ней — свечение из самой обложки
    private var frame: some View {
        ZStack(alignment: .bottomTrailing) {
            FramedArtwork(
                artwork: artwork,
                cornerRadius: 5,
                maxPixel: 500,
                symbol: "music.note",
                mat: 10,
                glowRadius: 14,
                alwaysFramed: true
            )
            .aspectRatio(1, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(accent, lineWidth: 2.5)
                    .opacity(isCurrent ? 1 : 0)
            )

            if isCurrent {
                PlayingBars(isAnimating: isPlaying, color: .white, height: 12)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(accent))
                    .padding(16)
            }
        }
    }

    /// Табличка: название, ниже мельче — исполнитель
    private var plaque: some View {
        HStack(alignment: .top, spacing: 2) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .serif))
                    .foregroundColor(isCurrent ? accent : Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    DislikeMark(song: song)
                    if !artist.isEmpty {
                        Text(artist)
                            .font(.system(size: 12, weight: .regular, design: .serif))
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            if let track = downloadable {
                Spacer(minLength: 0)
                LiveDownloadButton(trackID: track.id) {
                    TrackActions.download(track)
                }
                // Нажимать удобно, а табличку кнопка не раздвигает: значок вровень с названием
                .padding(.top, -12)
                .padding(.bottom, -14)
                .padding(.trailing, -7)
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Табличка» при старте песни: на несколько секунд поверх экрана появляется подпись —
/// название, исполнитель, альбом и год, — как рядом с картиной в музее. Потом тихо исчезает.
/// Включается в Настройки → Воспроизведение → «Табличка при старте песни».
struct TrackPlaqueOverlay: View {
    static let settingKey = "trackPlaque"

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var router = AppRouter.shared
    @AppStorage(TrackPlaqueOverlay.settingKey) private var enabled = true

    private struct Plaque: Equatable {
        let id: String
        let title: String
        let artist: String
        let details: String
    }

    @State private var plaque: Plaque? = nil
    /// Для какой песни табличка уже была показана (пауза и продолжение её не повторяют)
    @State private var lastShownID: String? = nil
    @State private var hideTask: Task<Void, Never>? = nil

    var body: some View {
        VStack {
            if let plaque = plaque {
                plaqueView(plaque)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            Spacer()
        }
        // Сообщение с кнопкой («Вернуть» после 👎) выше обычного — табличка новой песни встаёт под ним
        .padding(.top, router.toast?.action == nil ? 64 : 92)
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
        .onChange(of: player.currentTrack?.id) { _ in
            consider()
        }
        .onChange(of: player.playbackState) { _ in
            consider()
        }
    }

    private func plaqueView(_ plaque: Plaque) -> some View {
        VStack(spacing: 4) {
            Text(plaque.title)
                .font(.system(size: 17, weight: .semibold, design: .serif))
                .foregroundColor(Palette.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            if !plaque.artist.isEmpty {
                Text(plaque.artist)
                    .font(.system(size: 14, weight: .regular, design: .serif))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            if !plaque.details.isEmpty {
                Text(plaque.details)
                    .font(.system(size: 12, weight: .regular, design: .serif))
                    .italic()
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .frame(maxWidth: 340)
        .glass(cornerRadius: 10, shadow: true)
        .accessibilityElement(children: .combine)
    }

    /// Показать табличку, когда новая песня действительно зазвучала
    private func consider() {
        guard enabled, !router.isPlayerExpanded,
              player.playbackState == .playing,
              let track = player.currentTrack,
              !LiveRadio.isLive(track),
              !AppleSongPlayback.isPlaceholder(track.id),
              track.id != lastShownID else { return }
        lastShownID = track.id
        let trackID = track.id

        hideTask?.cancel()
        hideTask = Task {
            // Данные Apple Music (альбом, год) приходят через секунду — даём им шанс
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, player.currentTrack?.id == trackID else { return }
            let display = NowPlayingAppleInfo.shared.display(for: track)
            let info = NowPlayingAppleInfo.shared.cached(for: trackID)
            var parts: [String] = []
            if let album = info?.album, !album.isEmpty, album != display.title { parts.append(album) }
            if let date = info?.releaseDate {
                parts.append(String(Calendar.current.component(.year, from: date)))
            }
            let shown = Plaque(id: trackID, title: display.title, artist: display.artist, details: parts.joined(separator: " · "))
            guard !shown.title.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.45)) { plaque = shown }

            try? await Task.sleep(nanoseconds: 4_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.8)) { plaque = nil }
        }
    }
}
