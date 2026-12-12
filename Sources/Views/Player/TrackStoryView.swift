import SwiftUI

/// «История трека»: когда вы его нашли, сколько раз слушали, откуда он и где лежит.
/// Окрашена в палитру обложки — у каждого трека своя.
struct TrackStoryView: View {
    let track: PlayerTrack

    @ObservedObject private var history = ListeningHistory.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var palette: ArtworkPalette? = nil

    private var pagePalette: ArtworkPalette {
        palette ?? ArtworkColor.initialPalette(for: track.artworkKey) ?? .neutral
    }

    var body: some View {
        let display = track.display
        let entry = history.entry(for: track.id)

        ScrollView {
            VStack(spacing: 22) {
                Capsule()
                    .fill(Color.white.opacity(0.3))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)

                cover

                VStack(spacing: 6) {
                    Eyebrow(text: "История трека", color: pagePalette.ink.opacity(0.8))
                    Text(display.title)
                        .font(.appHeroTitle)
                        .foregroundColor(Palette.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(display.artist)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(pagePalette.ink)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, Metrics.screenPadding)

                VStack(spacing: 12) {
                    chapter(number: 1, icon: "sparkles", title: "Знакомство", text: acquaintanceText(entry))
                    chapter(number: 2, icon: "repeat", title: "С вами", text: listensText(entry))
                    chapter(number: 3, icon: sourceIcon, title: "Откуда", text: sourceText)
                    chapter(number: 4, icon: "music.note.list", title: "В подборках", text: collectionsText)
                }
                .padding(.horizontal, Metrics.screenPadding)

                actions
                    .padding(.horizontal, Metrics.screenPadding)
            }
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette))
    }

    // MARK: Обложка

    private var cover: some View {
        let key = track.artworkKey
        return ArtworkView(artwork: key, cornerRadius: 18, maxPixel: 700) { image in
            let loaded = ArtworkColor.palette(from: image, cacheKey: key.cacheID)
            if loaded != palette {
                withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
            }
        }
        .frame(width: 210, height: 210)
        .shadow(color: pagePalette.base.opacity(0.9), radius: 30, x: 0, y: 18)
    }

    // MARK: Главы

    private func chapter(number: Int, icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(pagePalette.glow.opacity(0.32))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(pagePalette.accent)
            }

            VStack(alignment: .leading, spacing: 5) {
                Eyebrow(text: "Глава \(number) · \(title)", color: pagePalette.ink.opacity(0.7))
                Text(text)
                    .font(.appBody)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .sleeveBackground(pagePalette, cornerRadius: 16)
    }

    private func acquaintanceText(_ entry: HistoryEntry?) -> String {
        if let first = entry?.firstPlayed {
            return "Вы впервые включили его \(Self.dateFormatter.string(from: first))."
        }
        if entry != nil {
            return "Этот трек с вами давно — ещё с тех времён, когда приложение не записывало первую встречу."
        }
        return "Вы ещё не слушали его. История только начинается."
    }

    private func listensText(_ entry: HistoryEntry?) -> String {
        guard let entry = entry, entry.playCount > 0 else {
            return "Пока ни одного прослушивания."
        }
        let count = entry.playCount
        let word = Formatters.plural(count, one: "прослушивание", few: "прослушивания", many: "прослушиваний")
        let last = Self.relativeFormatter.localizedString(for: entry.lastPlayed, relativeTo: Date())
        return "\(count) \(word). Последний раз — \(last)."
    }

    private var isOnDevice: Bool {
        if downloads.isDownloaded(trackId: track.id) { return true }
        if let url = track.localURL, url.isFileURL {
            return FileManager.default.fileExists(atPath: url.path)
        }
        return false
    }

    private var sourceName: String {
        let name = track.sourceName
        if name.contains("YouTube") { return "YouTube" }
        if name.contains("Google") { return "Google Диск" }
        if name.contains("Яндекс") || name.contains("Yandex") { return "Яндекс Диск" }
        if name.contains("Telegram") { return "Telegram" }
        if name == "Аудиокниги" { return "Аудиокниги YouTube" }
        return name.isEmpty ? "Медиатека" : name
    }

    private var sourceIcon: String {
        let name = track.sourceName
        if name.contains("YouTube") || name == "Аудиокниги" { return "play.rectangle" }
        if name.contains("Google") || name.contains("Яндекс") || name.contains("Yandex") { return "cloud" }
        if name.contains("Telegram") { return "paperplane" }
        return "iphone"
    }

    private var sourceText: String {
        var text = sourceName
        if let duration = track.duration, duration > 0 {
            text += " · \(Formatters.time(duration))"
        }
        if isOnDevice {
            text += ". Сохранён на iPhone — играет и без интернета."
        } else {
            text += ". Играет онлайн — скачайте, чтобы он был с вами и без сети."
        }
        return text
    }

    private var collectionsText: String {
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)
        let names = playlists.playlists
            .filter { $0.id != PlaylistManager.favoritesUUID && $0.tracks.contains(where: { $0.id == track.id }) }
            .map { "«\($0.name)»" }

        if names.isEmpty {
            return isFavorite ? "В избранном. В плейлисты пока не добавлен." : "Пока ни в одном плейлисте."
        }
        let list = names.joined(separator: ", ")
        let prefix = names.count == 1 ? "В плейлисте" : "В плейлистах"
        return isFavorite ? "В избранном. \(prefix) \(list)." : "\(prefix) \(list)."
    }

    // MARK: Действия

    private var actions: some View {
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)

        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    playlists.toggleFavorite(track: track.toPlaylistTrack())
                    HapticManager.shared.triggerImpact(style: .light)
                } label: {
                    Label(isFavorite ? "В избранном" : "В избранное", systemImage: isFavorite ? "heart.fill" : "heart")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle())

                Button {
                    let playlistTrack = track.toPlaylistTrack()
                    dismiss()
                    // Второй лист можно показать только после закрытия этого
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        AppRouter.shared.addToPlaylist(playlistTrack)
                    }
                } label: {
                    Label("В плейлист", systemImage: "text.badge.plus")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }

            if TrackActions.canDownload(track) {
                Button {
                    _ = TrackActions.download(track)
                } label: {
                    Label("Скачать на iPhone", systemImage: "arrow.down.circle")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
    }

    // MARK: Форматирование

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return formatter
    }()
}
