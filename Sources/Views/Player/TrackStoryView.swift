import SwiftUI

/// «История трека»: обложка в рамке, «паспорт» песни (как музейная подпись), ваша заметка,
/// когда вы её нашли, сколько раз слушали, откуда она. Окрашена в палитру обложки — у каждой песни своя.
struct TrackStoryView: View {
    let track: PlayerTrack

    @ObservedObject private var history = ListeningHistory.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var notes = SongNotes.shared
    @Environment(\.dismiss) private var dismiss
    /// Заметка в процессе правки
    @State private var noteDraft = ""
    @State private var isEditingNote = false
    @FocusState private var noteFocused: Bool
    @State private var palette: ArtworkPalette? = nil
    @State private var appleSong: AppleMusicSongInfo? = nil
    @State private var appleAlbum: AppleMusicAlbumInfo? = nil

    private var pagePalette: ArtworkPalette {
        palette ?? ArtworkColor.initialPalette(for: track.artworkKey) ?? .neutral
    }

    var body: some View {
        let display = track.display
        let entry = history.entry(for: track.id)

        ScrollView {
            VStack(spacing: 22) {
                Capsule()
                    .fill(Palette.textTertiary.opacity(0.5))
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

                if !passportRows.isEmpty {
                    passport
                        .padding(.horizontal, Metrics.screenPadding)
                }

                VStack(spacing: 12) {
                    chapter(number: 1, icon: "sparkles", title: "Знакомство", text: acquaintanceText(entry))
                    chapter(number: 2, icon: "repeat", title: "С вами", text: listensText(entry))
                    noteChapter
                    chapter(number: 4, icon: sourceIcon, title: "Откуда", text: sourceText)
                    chapter(number: 5, icon: "music.note.list", title: "В подборках", text: collectionsText)
                    if let albumNotes = appleAlbum?.notes, !albumNotes.isEmpty {
                        chapter(number: 6, icon: "quote.opening", title: "Apple Music об альбоме", text: albumNotes)
                    }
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
        .task {
            await loadAppleMusicStory()
        }
        .onDisappear {
            if isEditingNote { saveNote() }
        }
    }

    // MARK: Apple Music

    private func loadAppleMusicStory() async {
        guard AppleMusicCatalog.isActive, track.sourceName != "Аудиокниги" else { return }
        let display = track.display
        guard let story = await AppleMusicCatalog.shared.story(title: display.title, artist: display.artist) else { return }
        withAnimation(.easeOut(duration: 0.3)) {
            appleSong = story.song
            appleAlbum = story.album
        }
    }

    // MARK: Паспорт песни

    private struct PassportRow: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    /// Музейная подпись: альбом, год, жанр, длительность, номер в альбоме, лейбл
    private var passportRows: [PassportRow] {
        var rows: [PassportRow] = []
        if let album = appleSong?.album, !album.isEmpty {
            rows.append(PassportRow(label: "Альбом", value: album))
        }
        if let date = appleAlbum?.releaseDate ?? appleSong?.releaseDate {
            rows.append(PassportRow(label: "Год", value: String(Calendar.current.component(.year, from: date))))
        }
        if let genre = appleSong?.genre, !genre.isEmpty {
            rows.append(PassportRow(label: "Жанр", value: genre))
        }
        if let duration = track.duration, duration > 0 {
            rows.append(PassportRow(label: "Длительность", value: Formatters.time(duration)))
        }
        if let number = appleSong?.trackNumber {
            if let count = appleAlbum?.trackCount, count > 0 {
                rows.append(PassportRow(label: "Трек", value: "\(number) из \(count)"))
            } else {
                rows.append(PassportRow(label: "Трек", value: "\(number)"))
            }
        }
        if let label = appleAlbum?.recordLabel, !label.isEmpty {
            rows.append(PassportRow(label: "Лейбл", value: label))
        }
        return rows
    }

    private var passport: some View {
        let rows = passportRows
        return VStack(alignment: .leading, spacing: 9) {
            Eyebrow(text: "Паспорт песни", color: pagePalette.ink.opacity(0.7))
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.label)
                        .font(.system(size: 13, weight: .regular, design: .serif))
                        .foregroundColor(Palette.textSecondary)
                    Spacer(minLength: 12)
                    Text(row.value)
                        .font(.system(size: 14, weight: .semibold, design: .serif))
                        .foregroundColor(Palette.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                if row.id != rows.last?.id {
                    Rectangle()
                        .fill(pagePalette.ink.opacity(0.12))
                        .frame(height: 1)
                }
            }
        }
        .padding(16)
        .sleeveBackground(pagePalette, cornerRadius: 16)
    }

    // MARK: Моя заметка

    private var noteChapter: some View {
        let saved = notes.note(for: track.id)
        return HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(pagePalette.soft)
                    .frame(width: 38, height: 38)
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(pagePalette.accent)
            }

            VStack(alignment: .leading, spacing: 8) {
                Eyebrow(text: "Глава 3 · Моя заметка", color: pagePalette.ink.opacity(0.7))
                if isEditingNote {
                    TextField("Что для вас значит эта песня? Где и с кем вы её слушали?", text: $noteDraft, axis: .vertical)
                        .font(.system(size: 16, weight: .regular, design: .serif))
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(3...10)
                        .focused($noteFocused)
                    HStack(spacing: 16) {
                        Button("Сохранить") { saveNote() }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(pagePalette.accent)
                        Button("Отмена") {
                            noteFocused = false
                            isEditingNote = false
                        }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                } else if let saved = saved {
                    Text(saved)
                        .font(.system(size: 16, weight: .regular, design: .serif))
                        .italic()
                        .foregroundColor(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Изменить") { startEditingNote() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(pagePalette.accent)
                        .buttonStyle(.plain)
                } else {
                    Text("Здесь может быть ваша история с этой песней.")
                        .font(.appBody)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        startEditingNote()
                    } label: {
                        Label("Написать заметку", systemImage: "square.and.pencil")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(pagePalette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .sleeveBackground(pagePalette, cornerRadius: 16)
    }

    private func startEditingNote() {
        noteDraft = notes.note(for: track.id) ?? ""
        isEditingNote = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { noteFocused = true }
    }

    private func saveNote() {
        notes.setNote(noteDraft, for: track.id)
        noteFocused = false
        isEditingNote = false
        HapticManager.shared.triggerSelection()
    }

    // MARK: Обложка

    /// Обложка в рамке с паспарту и свечением из самой обложки
    private var cover: some View {
        FramedArtwork(
            artwork: track.artworkKey,
            cornerRadius: 18,
            maxPixel: 700,
            mat: 10,
            glowRadius: 24,
            onPalette: { loaded in
                if loaded != palette {
                    withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                }
            }
        )
        .frame(width: 220, height: 220)
    }

    // MARK: Главы

    private func chapter(number: Int, icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(pagePalette.soft)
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
