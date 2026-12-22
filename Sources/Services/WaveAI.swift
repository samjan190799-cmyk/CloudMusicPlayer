import Foundation

/// «Моя волна» с ИИ: модель (Gemini / ChatGPT / Claude — ключ из Настроек → ИИ) смотрит на избранное, историю
/// и «не нравится» и предлагает настоящие песни под этот вкус; каждая ищется в Apple Music (обложка, название,
/// пометка Explicit), звук — из YouTube, как у всей волны. Без ключа волна собирается как раньше, по каталогу
enum WaveAI {
    /// Что человек любит — снимок для запроса (на главном потоке: читает избранное и историю)
    struct Profile {
        /// «Исполнитель — Название», свежие первыми
        var favorites: [String] = []
        /// Часто слушаемые исполнители
        var topArtists: [String] = []
        /// «Не нравится» — исполнители, которых не предлагать
        var dislikedArtists: [String] = []
        /// Уже знакомые песни («исполнитель|название») — не предлагать
        var known: Set<String> = []

        var isEmpty: Bool { favorites.isEmpty && topArtists.isEmpty }
    }

    static var provider: AIProvider {
        AIProvider(rawValue: UserDefaults.standard.string(forKey: "selectedAIProvider") ?? "") ?? .gemini
    }

    static var apiKey: String {
        let name: String
        switch provider {
        case .gemini: name = "geminiApiKey"
        case .chatgpt: name = "openaiApiKey"
        case .claude: name = "anthropicApiKey"
        }
        return (UserDefaults.standard.string(forKey: name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ключ ИИ есть и доступ к Apple Music (по нему находим предложенные песни) — тоже
    static var isAvailable: Bool {
        !apiKey.isEmpty && AppleCatalog.isAvailable
    }

    /// Снимок вкуса для ИИ
    static func profile(taste: WaveTaste) -> Profile {
        var profile = Profile()
        profile.known = taste.knownSongs
        let favorites = PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []
        var seen = Set<String>()
        // Избранное хранится в порядке добавления — свежие в конце
        for track in favorites.reversed() {
            guard track.sourceName != "Аудиокниги", !LiveRadio.isLive(track) else { continue }
            let shown = NowPlayingAppleInfo.shared.cached(for: track.id).map { TrackText.Display(title: $0.title, artist: $0.artist) }
                ?? track.display
            let line = "\(shown.artist) — \(shown.title)"
            if seen.insert(line.lowercased()).inserted {
                profile.favorites.append(line)
            }
            if profile.favorites.count >= 60 { break }
        }
        profile.topArtists = Array(taste.seeds.prefix(15).map { $0.name })
        let disliked = UserDefaults.standard.dictionary(forKey: "myWaveDislikedArtists") as? [String: Int] ?? [:]
        profile.dislikedArtists = Array(disliked.filter { $0.value >= 1 }.keys.prefix(30))
        return profile
    }

    /// До `count` песен под вкус; `exclude` — уже предложенные / звучавшие («исполнитель — название»)
    static func suggestions(style: WaveStyle, profile: Profile, exclude: [String], count: Int) async -> [AppleSong] {
        guard isAvailable, !profile.isEmpty else { return [] }
        let raw: String
        do {
            raw = try await AssistantAPI.complete(
                provider: provider,
                apiKey: apiKey,
                system: systemPrompt(),
                history: [("user", request(style: style, profile: profile, exclude: exclude, count: count))]
            )
        } catch {
            print("WaveAI: ИИ не ответил — \(error.localizedDescription)")
            return []
        }
        let wanted = parse(raw)
        guard !wanted.isEmpty else { return [] }

        // Ищем в Apple Music по 6 одновременно
        var found = [AppleSong?](repeating: nil, count: wanted.count)
        var start = 0
        while start < wanted.count {
            let end = min(start + 6, wanted.count)
            await withTaskGroup(of: (Int, AppleSong?).self) { group in
                for index in start..<end {
                    let item = wanted[index]
                    group.addTask {
                        let song = await find(title: item.title, artist: item.artist)
                        return (index, song)
                    }
                }
                for await (index, song) in group {
                    found[index] = song
                }
            }
            start = end
        }

        var seen = Set<String>()
        var perArtist: [String: Int] = [:]
        let disliked = Set(profile.dislikedArtists)
        let songs = found.compactMap { $0 }.filter { song in
            let key = WaveBuilder.songKey(artist: song.artist, title: song.title)
            let artist = WaveBuilder.artistKey(song.artist)
            guard ContentFilter.allows(song), !TrackQuality.isJunkVersion(song.title),
                  !profile.known.contains(key), !disliked.contains(artist),
                  seen.insert(key).inserted, perArtist[artist, default: 0] < 3 else { return false }
            perArtist[artist, default: 0] += 1
            return true
        }
        print("WaveAI: \(style.title) — ИИ предложил \(wanted.count), нашлось в Apple Music \(songs.count)")
        return songs
    }

    // MARK: Запрос

    private static func systemPrompt() -> String {
        """
        Ты — музыкальный куратор персональной радиоволны. По вкусу слушателя подбираешь РЕАЛЬНО существующие песни, \
        которые есть в Apple Music. Не выдумывай песни и исполнителей. Отвечай только JSON без пояснений: \
        {"songs": [{"title": "название песни", "artist": "исполнитель"}]}
        """
    }

    private static func request(style: WaveStyle, profile: Profile, exclude: [String], count: Int) -> String {
        var lines: [String] = []
        switch style {
        case .favorite:
            lines.append("Подбери \(count) песен в духе избранного: другие песни этих же исполнителей и очень близких им по звучанию, настроению и языку.")
        case .discover:
            lines.append("Подбери \(count) песен исполнителей, которых НЕТ в списках ниже, но которые звучат в том же стиле, настроении и на том же языке — чтобы открыть новое.")
        case .popular:
            lines.append("Подбери \(count) популярных хитов последних лет, которые точно понравятся с таким вкусом (тот же стиль и язык).")
        }
        lines.append("Не больше 2 песен одного исполнителя. Не повторяй песни из избранного и из списка «уже было».")
        if ContentFilter.hidesExplicit || ContentFilter.hidesDark {
            var rules: [String] = []
            if ContentFilter.hidesExplicit { rules.append("без нецензурной лексики (без пометки Explicit)") }
            if ContentFilter.hidesDark { rules.append("без сатанинской и оккультной тематики") }
            lines.append("Важно: только песни " + rules.joined(separator: " и ") + ".")
        }
        if !profile.favorites.isEmpty {
            lines.append("\nИзбранное слушателя (свежие первыми):\n" + profile.favorites.joined(separator: "\n"))
        }
        if !profile.topArtists.isEmpty {
            lines.append("\nЧасто слушает: " + profile.topArtists.joined(separator: ", "))
        }
        if !profile.dislikedArtists.isEmpty {
            lines.append("\nНе предлагать (не нравится): " + profile.dislikedArtists.joined(separator: ", "))
        }
        if !exclude.isEmpty {
            lines.append("\nУже было в волне, не повторять:\n" + exclude.suffix(80).joined(separator: "\n"))
        }
        return lines.joined(separator: "\n")
    }

    private static func parse(_ raw: String) -> [(title: String, artist: String)] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            text = String(text[start...end])
        }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let songs = json["songs"] as? [[String: Any]] else { return [] }
        return songs.compactMap { item in
            guard let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
            let artist = (item["artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (title, artist)
        }
    }

    /// Песня в Apple Music: совпадают название и исполнитель (чужую песню с похожим названием не берём)
    private static func find(title: String, artist: String) async -> AppleSong? {
        let term = artist.isEmpty ? title : "\(artist) \(title)"
        guard let results = try? await AppleCatalog.search(term, limit: 6) else { return nil }
        let wantedTitle = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(title))
        let primary = AppleSongPlayback.primaryArtist(artist)
        let wantedArtist = AppleMusicCatalog.normalized(primary)
        guard !wantedTitle.isEmpty else { return nil }
        return results.songs.first { song in
            let songTitle = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(song.title))
            guard !songTitle.isEmpty else { return false }
            let titleOK = songTitle == wantedTitle || songTitle.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(songTitle)
                || NameMatching.titlesAlike(song.title, title)
            let songArtist = AppleMusicCatalog.normalized(song.artist)
            let artistOK = wantedArtist.isEmpty || songArtist.contains(wantedArtist)
                || (!songArtist.isEmpty && wantedArtist.contains(songArtist))
                || NameMatching.contains(song.artist, primary)
            return titleOK && artistOK
        }
    }
}

/// Ответ ИИ, который можно проверить, не дожидаясь его (волна не ждёт ИИ дольше ~7 с)
actor PendingSongs {
    private var songs: [AppleSong]? = nil

    func set(_ value: [AppleSong]) {
        songs = value
    }

    func get() -> [AppleSong]? {
        songs
    }
}
