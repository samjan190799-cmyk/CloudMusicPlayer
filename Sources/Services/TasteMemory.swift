import Foundation

/// Что приложение знает о вкусе: ♥, 👎, радио, история и рассказанное в чате. Ассистент получает это с каждым
/// вопросом, экран «Память» показывает то же самое (на главном потоке)
enum TasteMemory {
    struct Station: Identifiable {
        let id: String
        let title: String
        let songs: Int
        let likes: Int
        let dislikes: Int
    }

    /// У кого больше всего песен с ♥
    static func favoriteArtists() -> [(name: String, songs: Int)] {
        var found: [String: (name: String, songs: Int)] = [:]
        for song in MyWave.favorites() {
            let name = WaveBuilder.primaryArtist(song.artist)
            let key = WaveBuilder.artistKey(name)
            guard !WaveBuilder.placeholderArtists.contains(key), !TrackText.isPlaceholder(artist: name) else { continue }
            found[key, default: (name, 0)].songs += 1
        }
        return found.values.sorted { ($1.songs, $0.name) < ($0.songs, $1.name) }
    }

    /// Кого радио и волна больше не ставят: просили в чате или поставили несколько 👎
    static func artistsOut() -> [String] {
        let opinions = MyWave.artistOpinions()
        let marked = Dislikes.shared.marks.filter { opinions.isOut($0.artistKey) }.map { WaveBuilder.primaryArtist($0.artist) }
        var seen = Set<String>()
        return (MusicMemory.shared.artists(.ban) + marked).filter { seen.insert(WaveBuilder.artistKey($0)).inserted }
    }

    /// Станции, которые слушали; первыми — где звучало больше
    static func stations() -> [Station] {
        let memory = RadioMemoryStore.shared.stations
        return (RadioStation.genres + RadioStation.moods).compactMap { station -> Station? in
            guard let known = memory[station.id] else { return nil }
            // О песне помним и id, и «исполнитель|название»
            let songs = known.heard.filter { !$0.contains("|") }.count
            return Station(id: station.id, title: station.title, songs: songs, likes: known.liked.count, dislikes: known.dislikes)
        }
        .sorted { $0.songs > $1.songs }
    }

    /// Всё это текстом для модели. Записи из чата пронумерованы: по номеру она просит забыть
    static func text(facts: [MusicMemory.Fact]) -> String {
        var lines: [String] = []
        func add(_ title: String, _ items: [String]) {
            if !items.isEmpty { lines.append("\(title): " + items.joined(separator: "; ")) }
        }
        func line(_ song: SongIdentity) -> String { "\(song.display.artist) — \(song.display.title)" }

        if let track = AudioPlayerManager.shared.currentTrack {
            let station = RadioPlayer.shared.activeStation.flatMap { RadioPlayer.shared.isPlaying($0) ? " (радио «\($0.title)»)" : nil } ?? ""
            let shown = NowPlayingAppleInfo.shared.display(for: track)
            add("Сейчас в плеере", ["\(shown.artist) — \(shown.title)\(station)"])
        }
        let favorites = MyWave.favorites().reversed().map { "\($0.artist) — \($0.title)" }
        add("♥ Избранное (всего \(favorites.count), свежие первыми)", Array(favorites.prefix(40)))
        add("♥ Больше всего песен", favoriteArtists().prefix(12).filter { $0.songs > 1 }.map { "\($0.name) (\($0.songs))" })
        add("Подписки на исполнителей", ArtistFollows.shared.artists.prefix(20).map { $0.name })
        let dislikes = Dislikes.shared.marks
        add("👎 Не нравятся (всего \(dislikes.count), свежие первыми)", dislikes.suffix(40).reversed().map(line))
        add("👎 Исполнители, которых больше не включать", artistsOut())
        add("Радио", stations().prefix(8).map { station in
            var parts = ["прозвучало \(station.songs)"]
            if station.likes > 0 { parts.append("♥ \(station.likes)") }
            if station.dislikes > 0 { parts.append("👎 \(station.dislikes)") }
            return "\(station.title) (\(parts.joined(separator: ", ")))"
        })
        add("Часто слушает", ListeningHistory.shared.topTracks(limit: 12).map(line))
        add("Недавно слушал", ListeningHistory.shared.recentTracks(limit: 8).map(line))
        if !facts.isEmpty {
            lines.append("Рассказал тебе сам:\n" + facts.enumerated().map { "\($0 + 1). \($1.text)" }.joined(separator: "\n"))
        }
        return lines.isEmpty ? "Пока пусто: ни ♥, ни 👎, ни истории." : lines.joined(separator: "\n")
    }

    /// Как исполнитель записан у пользователя или в Apple Music: «моргенштерна» → «MORGENSHTERN». nil — такого не нашли
    @MainActor static func artistName(_ typed: String) async -> String? {
        let key = NameMatching.nameKey(typed)
        guard !key.isEmpty else { return nil }
        let known = MyWave.currentTaste().seeds.map { $0.name } + Dislikes.shared.marks.map { WaveBuilder.primaryArtist($0.artist) }
        if let name = known.first(where: { NameMatching.nameKey($0) == key }) { return name }
        guard AppleCatalog.isAvailable,
              let found = await withDeadline(5, { try? await AppleCatalog.search(typed, limit: 5) }) else { return nil }
        let names = found.artists.map { $0.name } + found.songs.map { WaveBuilder.primaryArtist($0.artist) }
        return names.first { NameMatching.nameKey($0) == key }
    }
}

/// Просьбы о памяти, понятные и без ИИ
enum MemoryCommand: Equatable {
    /// «Что ты обо мне помнишь?»
    case show
    /// «Забудь всё»
    case forgetAll
    case forget(String)
    /// «Не включай …»
    case ban(String)
    /// «Люблю …», «не люблю …»: бывает и названием песни, поэтому это о памяти, только если назван исполнитель
    case opinion(MusicMemory.Opinion, String)
    /// «Запомни: …»
    case note(String)

    private static let patterns: [(String, (String) -> MemoryCommand)] = [
        ("(?:что|чего) (?:ты |вы )?(?:обо мне |про меня )?(?:помнишь|помните|знаешь|запомнил)(?: обо мне| про меня)?()", { _ in .show }),
        ("(?:покажи|открой) (?:мне )?(?:свою |мою )?память()", { _ in .show }),
        ("(?:забудь|сотри|удали|очисти) (?:вс[её]|(?:всю )?память)(?: обо мне| про меня)?()", { _ in .forgetAll }),
        ("(?:забудь|удали из памяти|сотри из памяти),? (?:про |о(?:бо?)? |то,? что |что )?(?:я )?(.+)", { .forget($0) }),
        ("(?:запомни|запиши|учти|имей в виду)[,:]? (?:что )?(.+)", { .note($0) }),
        ("(?:больше |никогда )*не (?:включай|включать|ставь|ставить|играй|предлагай|советуй)(?: мне| больше| никогда)* (.+?)(?: больше| никогда)*",
         { .ban($0) }),
        ("(?:я )?(?:не люблю|ненавижу|терпеть не могу) (.+)", { .opinion(.ban, $0) }),
        ("(?:мне )?не нрав(?:ится|ятся) (.+)", { .opinion(.ban, $0) }),
        ("(?:я )?(?:очень )?(?:люблю|обожаю) (.+)", { .opinion(.love, $0) }),
        ("(?:мне )?(?:очень )?нрав(?:ится|ятся) (.+)", { .opinion(.love, $0) })
    ]

    init?(_ request: String) {
        let text = request
            .replacingOccurrences(of: ",? ?(пожалуйста|плиз),?", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ?!.,;:"))
        for (pattern, command) in Self.patterns {
            guard let regex = try? NSRegularExpression(pattern: "^\(pattern)$", options: .caseInsensitive),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            self = command(String(text[range]))
            return
        }
        return nil
    }

    /// О чём запись: слова без окончаний («о роке» — «под рок») и без «я люблю», «не включай»
    static func topic(of text: String) -> Set<String> {
        let common = "^(?:я|мне|не|и|под|про|люб(?:лю|ит)|слуша(?:ю|ет)|нрав(?:ится|ятся)|включа(?:й|ть)|больше)$"
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0.range(of: common, options: .regularExpression) == nil }
        return Set(words.map(NameMatching.nameKey)).subtracting([""])
    }

    /// «песни группы «Кино»» → «Кино»
    static func artist(in words: String) -> String {
        words
            .replacingOccurrences(of: "^(?:(?:песн[июя]|музыку|трек[иа]?|творчество|исполнител[яью]|групп[ауы]|певца|певицу|рэпера) )+",
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: " «»\"“”„'"))
    }
}
