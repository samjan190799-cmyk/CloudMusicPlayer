import SwiftUI

/// Песня в «Галерее»: обложка в рамке с паспарту, как картина на стене, и музейная табличка под ней.
/// Между работами — много воздуха: у каждой песни своё место и своя подпись.
struct GalleryCard: View {
    let artwork: ArtworkKey
    let title: String
    let artist: String
    let isCurrent: Bool
    let isPlaying: Bool

    @Environment(\.accent) private var accent
    @AppStorage(ArtworkStyle.glowKey) private var glow = true
    /// Цвет самой обложки: рамка и свечение у каждой работы свои
    @State private var palette: ArtworkPalette? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            frame
            plaque
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(artist.isEmpty ? title : "\(title), \(artist)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// Рамка: тонкий кант, широкое паспарту и обложка внутри
    private var frame: some View {
        ZStack(alignment: .bottomTrailing) {
            ArtworkView(artwork: artwork, cornerRadius: 2, maxPixel: 500, symbol: "music.note") { image in
                let loaded = ArtworkColor.palette(from: image, cacheKey: artwork.cacheID)
                if loaded != palette {
                    withAnimation(.easeOut(duration: 0.35)) { palette = loaded }
                }
            }
                .aspectRatio(1, contentMode: .fit)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Palette.backgroundRaised)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(isCurrent ? accent : (palette?.accent.opacity(0.4) ?? Palette.stroke), lineWidth: isCurrent ? 2.5 : 1)
                )
                .shadow(color: glow ? (palette?.accent.opacity(0.42) ?? Palette.shadow) : Palette.shadow, radius: 14, x: 0, y: 8)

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
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .serif))
                .foregroundColor(isCurrent ? accent : Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !artist.isEmpty {
                Text(artist)
                    .font(.system(size: 12, weight: .regular, design: .serif))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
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
        .padding(.top, 64)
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
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Palette.glassEdge, lineWidth: 0.8)
        )
        .shadow(color: Palette.shadow, radius: 14, x: 0, y: 8)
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
