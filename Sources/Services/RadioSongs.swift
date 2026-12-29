import Foundation

/// Песни радио из роликов YouTube: разбор названий, отсев лишнего и подписи Apple Music
enum RadioSongs {
    /// id песни, которую выбрал YouTube
    static let prefix = "yt:"

    static func song(from video: YouTubeTrack) -> AppleSong {
        let name = name(of: video)
        return AppleSong(id: prefix + video.id, title: name.title, artist: name.artist, album: nil,
                         durationSeconds: video.duration, artworkTemplate: video.thumbnailUrl)
    }

    /// Песня, ролик которой известен заранее
    static func song(videoID: String, title: String, artist: String, seconds: Int, isExplicit: Bool? = nil) -> AppleSong {
        AppleSong(id: prefix + videoID, title: title, artist: artist, album: nil, durationSeconds: seconds,
                  artworkTemplate: "https://img.youtube.com/vi/\(videoID)/hqdefault.jpg", isExplicit: isExplicit)
    }

    /// Ролик песни, которую выбрал YouTube, — он записан в её id. nil — песня из каталога
    static func video(of song: AppleSong) -> YouTubeTrack? {
        guard song.id.hasPrefix(prefix) else { return nil }
        let id = String(song.id.dropFirst(prefix.count))
        return YouTubeTrack(id: id, title: song.title, uploader: song.artist, duration: song.durationSeconds,
                            thumbnailUrl: song.artworkTemplate ?? "https://img.youtube.com/vi/\(id)/hqdefault.jpg")
    }

    /// Звук песни — сам ролик, искать пару не нужно (`AppleSongPlayback.preset`); подписи — из Apple Music, если нашлись
    static func track(for song: AppleSong, video: YouTubeTrack) -> YouTubeTrack {
        YouTubeTrack(id: video.id, title: song.title, uploader: song.artist, duration: video.duration,
                     thumbnailUrl: song.artworkURL(size: 1000)?.absoluteString ?? video.thumbnailUrl)
    }

    // MARK: Отсев

    /// Чего в радио быть не должно: разговоры, анонсы и сборники одним роликом
    private static let otherVideos = try? NSRegularExpression(
        pattern: "\\b(интервью|interview|подкаст|podcast|трейлер|trailer|тизер|teaser|влог|vlog|выпуск|серия|новости|"
            + "behind the scenes|making of|dance practice|full album|полный альбом|megamix|мегамикс|сборник|подборка|"
            + "non ?-?stop|нон ?-?стоп|compilation|playlist|плейлист|beatport|(?:episode|эпизод) ?#?\\d+)\\b",
        options: [.caseInsensitive]
    )

    /// Ролик — песня: не отрывок и не часовой микс, не концерт, не реакция, не интервью
    static func isSong(_ video: YouTubeTrack) -> Bool {
        video.duration >= 75 && video.duration <= 600
            && !TrackQuality.introducesJunk(candidate: video.title, original: "")
            && otherVideos?.firstMatch(in: video.title, range: NSRange(video.title.startIndex..., in: video.title)) == nil
    }

    /// Отсев: ускоренные и замедленные версии, фильтр содержания, 👎, исполнители, которых просили не включать,
    /// слишком короткие (< 75 с) и длинные (> 10 мин), повторы одной песни (разные альбомы)
    static func curate(_ songs: [AppleSong]) -> [AppleSong] {
        var seen = Set<String>()
        return songs.filter { song in
            guard !TrackQuality.isJunkVersion(song.title), isAllowed(song) else { return false }
            if song.durationSeconds > 0 && (song.durationSeconds < 75 || song.durationSeconds > 600) { return false }
            return seen.insert(WaveBuilder.songKey(artist: song.artist, title: song.title)).inserted
        }
    }

    static func isAllowed(_ song: AppleSong) -> Bool {
        ContentFilter.allows(song) && song.isWelcome
    }

    // MARK: Название

    /// «Shakira- Antologia»: у тире пробел только с одной стороны
    private static let looseDash = try? NSRegularExpression(pattern: "^(.{2,}?)(?:\\s[-–—]|[-–—]\\s)\\s*(.{2,})$")
    /// «ILLIT (아일릿) 'It’s Me' Official MV», «Михаил Шуфутинский «Третье сентября»»: исполнитель, потом название в кавычках
    private static let quoted = try? NSRegularExpression(
        pattern: "^([^'‘\"“«\\(\\[]{2,}?)\\s*(?:[\\(\\[][^\\)\\]]*[\\)\\]]\\s*)?\\s['‘\"“«](.{2,}?)['’\"”»](?=\\s|$|[\\(\\[])"
    )

    /// Исполнитель и название из заголовка ролика. Когда в заголовке их не разделить, исполнитель — канал
    static func name(of video: YouTubeTrack) -> TrackText.Display {
        let title = video.title
        // На автоматическом канале исполнителя («… - Topic») в заголовке только название
        if video.uploader.hasSuffix(" - Topic") { return video.display }
        if [" - ", " – ", " — ", " -- "].contains(where: title.contains) {
            // Канал бывает чужой (лейбл, подборка), поэтому исполнителя берём из заголовка
            let shown = TrackText.display(title: title, artist: "YouTube")
            let channel = WaveBuilder.artistKey(video.uploader)
            let isReversed = WaveBuilder.artistKey(shown.title) == channel && WaveBuilder.artistKey(shown.artist) != channel
            return isReversed ? TrackText.display(title: shown.artist, artist: shown.title) : shown
        }
        for regex in [quoted, looseDash] {
            guard let match = regex?.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let left = Range(match.range(at: 1), in: title), let right = Range(match.range(at: 2), in: title) else { continue }
            return TrackText.display(title: "\(title[left]) - \(title[right])", artist: "YouTube")
        }
        return video.display
    }

    // MARK: Подписи Apple Music

    /// Та же песня в Apple Music: обложка, точное название и пометка Explicit. nil — не нашлась или Apple Music не ответил
    static func appleMatch(for song: AppleSong) async -> AppleSong? {
        guard let results = await withDeadline(4, { try? await AppleCatalog.search("\(song.artist) \(song.title)", limit: 5) }) else { return nil }
        AppleAnswers.note(isAnswered: true, askedAt: Date())
        // Бывает и «Название - Исполнитель»
        return results.songs.first { matches($0, title: song.title, artist: song.artist) }
            ?? results.songs.first { matches($0, title: song.artist, artist: song.title) }
    }

    private static func matches(_ candidate: AppleSong, title wanted: String, artist: String) -> Bool {
        let wantedTitle = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(wanted))
        let title = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(candidate.title))
        guard !wantedTitle.isEmpty, !title.isEmpty else { return false }
        let titleOK = title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title)
            || NameMatching.titlesAlike(candidate.title, wanted)
        let primary = AppleSongPlayback.primaryArtist(artist)
        let wantedArtist = AppleMusicCatalog.normalized(primary)
        let found = AppleMusicCatalog.normalized(candidate.artist)
        let artistOK = wantedArtist.isEmpty || found.contains(wantedArtist) || (!found.isEmpty && wantedArtist.contains(found))
            || NameMatching.contains(candidate.artist, primary)
        return titleOK && artistOK
    }
}
