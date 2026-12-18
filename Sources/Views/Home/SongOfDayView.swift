import SwiftUI

// MARK: - Карточка на главной

/// «Песня дня» на главной: одна песня в рамке, как картина дня. Нажатие открывает её на весь экран.
struct SongOfDayCard: View {
    @ObservedObject private var songOfDay = SongOfDay.shared
    @ObservedObject private var history = ListeningHistory.shared
    @ObservedObject private var notes = SongNotes.shared
    @State private var palette: ArtworkPalette? = nil
    @State private var isPresented = false

    var body: some View {
        if let track = songOfDay.track {
            Button {
                HapticManager.shared.triggerSelection()
                isPresented = true
            } label: {
                card(track)
            }
            .buttonStyle(PressableButtonStyle(scale: 0.98))
            .padding(.horizontal, Metrics.screenPadding)
            .fullScreenCover(isPresented: $isPresented) {
                SongOfDayView(track: track)
            }
            .accessibilityLabel("Песня дня: \(track.display.artist) — \(track.display.title)")
            .accessibilityHint("Открыть песню дня на весь экран")
        }
    }

    private func card(_ track: PlaylistTrack) -> some View {
        let display = track.display
        let shown = palette ?? ArtworkColor.initialPalette(for: track.artworkKey) ?? .neutral
        return HStack(spacing: 16) {
            FramedArtwork(
                artwork: track.artworkKey,
                cornerRadius: 6,
                maxPixel: 300,
                mat: 7,
                glowRadius: 10,
                alwaysFramed: true,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeInOut(duration: 0.4)) { palette = loaded }
                    }
                }
            )
            .frame(width: 104, height: 104)

            VStack(alignment: .leading, spacing: 5) {
                Eyebrow(text: "Песня дня · \(SongOfDayView.dayText(Date()))", color: shown.ink.opacity(0.75))
                Text(display.title)
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(display.artist)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(shown.ink)
                    .lineLimit(1)
                Text(caption(for: track))
                    .font(.system(size: 13, weight: .regular, design: .serif))
                    .italic()
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .sleeveBackground(shown, cornerRadius: 22)
    }

    /// Строчка под названием: ваша заметка, либо как давно песня звучала
    private func caption(for track: PlaylistTrack) -> String {
        if let note = notes.note(for: track.id) {
            return "«\(note)»"
        }
        guard let entry = history.entry(for: track.id), entry.playCount > 0 else {
            return "Вы её ещё не слушали — самое время"
        }
        let days = Calendar.current.dateComponents([.day], from: entry.lastPlayed, to: Date()).day ?? 0
        if days >= 30 { return "Давно не звучала — напомним о ней" }
        let word = Formatters.plural(entry.playCount, one: "раз", few: "раза", many: "раз")
        return "Звучала у вас \(entry.playCount) \(word)"
    }
}

// MARK: - На весь экран

/// Песня дня на весь экран: обложка в рамке, паспорт, ваша история с песней и текст. Без очереди —
/// «Слушать» включает только её.
struct SongOfDayView: View {
    let track: PlaylistTrack

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var history = ListeningHistory.shared
    @ObservedObject private var notes = SongNotes.shared
    @State private var palette: ArtworkPalette? = nil
    @State private var appleSong: AppleMusicSongInfo? = nil
    @State private var appleAlbum: AppleMusicAlbumInfo? = nil
    @State private var lyrics: Lyrics? = nil
    @State private var lyricsLoaded = false

    private var playerTrack: PlayerTrack { track.toPlayerTrack() }

    private var pagePalette: ArtworkPalette {
        palette ?? ArtworkColor.initialPalette(for: track.artworkKey) ?? .neutral
    }

    var body: some View {
        let display = track.display

        ScrollView {
            VStack(spacing: 24) {
                topBar

                FramedArtwork(
                    artwork: track.artworkKey,
                    cornerRadius: 8,
                    maxPixel: 800,
                    mat: 14,
                    glowRadius: 30,
                    alwaysFramed: true,
                    onPalette: { loaded in
                        if loaded != palette {
                            withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                        }
                    }
                )
                .frame(width: 270, height: 270)

                VStack(spacing: 8) {
                    Text(display.title)
                        .font(.system(size: 30, weight: .bold, design: .serif))
                        .foregroundColor(Palette.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(display.artist)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(pagePalette.ink)
                        .multilineTextAlignment(.center)
                    if let line = passportLine {
                        Text(line)
                            .font(.system(size: 14, weight: .regular, design: .serif))
                            .foregroundColor(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)

                buttons
                    .padding(.horizontal, Metrics.screenPadding)

                storyCard
                    .padding(.horizontal, Metrics.screenPadding)

                lyricsSection
                    .padding(.horizontal, Metrics.screenPadding)
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette).ignoresSafeArea())
        .task { await load() }
    }

    // MARK: Шапка

    private var topBar: some View {
        HStack {
            Eyebrow(text: "Песня дня · \(Self.dayText(Date()))", color: pagePalette.ink.opacity(0.8))
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Palette.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Palette.highlight))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.92))
            .accessibilityLabel("Закрыть")
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 12)
    }

    // MARK: Кнопки

    private var buttons: some View {
        let isCurrent = status.isCurrent(track.id)
        let title = isCurrent ? (status.isPlaying ? "Пауза" : "Продолжить") : "Слушать"
        let icon = isCurrent && status.isPlaying ? "pause.fill" : "play.fill"
        return VStack(spacing: 10) {
            Button {
                let single = playerTrack
                TrackActions.playOrToggle(single, in: [single])
            } label: {
                Label(title, systemImage: icon)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Capsule().fill(pagePalette.accent))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.97))

            Button {
                let story = playerTrack
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    AppRouter.shared.showStory(story)
                }
            } label: {
                Label("История трека", systemImage: "book.closed")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundColor(pagePalette.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Capsule().fill(pagePalette.soft.opacity(0.8)))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.97))
        }
    }

    // MARK: Ваша история с песней

    private var storyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Ваша история", color: pagePalette.ink.opacity(0.7))
            Text(historyText)
                .font(.appBody)
                .foregroundColor(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let note = notes.note(for: track.id) {
                Text("«\(note)»")
                    .font(.system(size: 17, weight: .regular, design: .serif))
                    .italic()
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .sleeveBackground(pagePalette, cornerRadius: 18)
    }

    private var historyText: String {
        guard let entry = history.entry(for: track.id), entry.playCount > 0 else {
            return "Вы её ещё не слушали. Сегодня — хороший день, чтобы познакомиться."
        }
        let word = Formatters.plural(entry.playCount, one: "раз", few: "раза", many: "раз")
        var text = "Вы слушали её \(entry.playCount) \(word)."
        if let first = entry.firstPlayed {
            text += " Впервые — \(Self.longDate.string(from: first))."
        }
        let days = Calendar.current.dateComponents([.day], from: entry.lastPlayed, to: Date()).day ?? 0
        if days >= 30 {
            text += " Последний раз — \(Self.relative.localizedString(for: entry.lastPlayed, relativeTo: Date()))."
        }
        return text
    }

    // MARK: Текст песни

    @ViewBuilder
    private var lyricsSection: some View {
        if !lyricsLoaded {
            ProgressView()
                .tint(pagePalette.accent)
                .padding(.top, 8)
        } else if let lyrics = lyrics, lyrics.instrumental {
            Text("Инструментальная композиция — без слов")
                .font(.system(size: 15, weight: .regular, design: .serif))
                .italic()
                .foregroundColor(Palette.textSecondary)
        } else if let text = lyricsText {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: "Текст", color: pagePalette.ink.opacity(0.7))
                Text(text)
                    .font(.system(size: 17, weight: .regular, design: .serif))
                    .lineSpacing(6)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .sleeveBackground(pagePalette, cornerRadius: 18)
        }
    }

    private var lyricsText: String? {
        guard let lyrics = lyrics else { return nil }
        if let plain = lyrics.plain?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
            return plain
        }
        let lines = lyrics.synced.map(\.text)
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    // MARK: Паспорт

    /// «Kamikaze · 2018 · Хип-хоп · 3:45»
    private var passportLine: String? {
        var parts: [String] = []
        if let album = appleSong?.album, !album.isEmpty { parts.append(album) }
        if let date = appleAlbum?.releaseDate ?? appleSong?.releaseDate {
            parts.append(String(Calendar.current.component(.year, from: date)))
        }
        if let genre = appleSong?.genre, !genre.isEmpty { parts.append(genre) }
        if let duration = track.duration, duration > 0 { parts.append(Formatters.time(duration)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Загрузка

    private func load() async {
        let display = track.display
        let title = display.title
        let artist = display.artist
        let duration = track.duration ?? 0
        async let lyricsResult = LyricsService.shared.lyrics(title: title, artist: artist, album: nil, duration: duration)
        async let storyResult = Self.story(title: title, artist: artist)
        let (found, story) = await (lyricsResult, storyResult)
        withAnimation(.easeOut(duration: 0.3)) {
            lyrics = found
            lyricsLoaded = true
            appleSong = story?.song
            appleAlbum = story?.album
        }
    }

    private static func story(title: String, artist: String) async -> (song: AppleMusicSongInfo, album: AppleMusicAlbumInfo?)? {
        guard AppleMusicCatalog.isActive else { return nil }
        return await AppleMusicCatalog.shared.story(title: title, artist: artist)
    }

    // MARK: Даты

    static func dayText(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM"
        return formatter
    }()

    private static let longDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter
    }()

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.unitsStyle = .full
        return formatter
    }()
}
