import Foundation

/// Каталоги, открытые всем: Deezer, поиск iTunes и чарты Apple. Ни ключа, ни доступа к Apple Music им не нужно, поэтому
/// «Моя волна» и подписи песен работают у каждого, а не только у тех, кто этот доступ дал. Отвечают они не всегда
/// (страна, VPN, «спросите позже»), и один подменяет другой. Звук, как и везде, — с YouTube
actor OpenCatalog {
    static let shared = OpenCatalog()

    /// id песен и исполнителей Deezer. У iTunes номера те же, что в Apple Music, — они остаются как есть
    static let prefix = "dz:"

    /// Страна для чарта: выбранная в «Моём регионе», иначе страна Apple Music, иначе страна телефона
    static var country: String {
        let known = [AppleMusicChartsModel.regionOverride, UserDefaults.standard.string(forKey: AppleStorefront.key),
                     Locale.current.region?.identifier]
        return known.compactMap { $0?.lowercased() }.first { $0.count == 2 } ?? "us"
    }

    // MARK: Исполнители

    /// id исполнителя с таким именем; nil — такого нет или Deezer не ответил
    func artistID(named name: String) async -> String? {
        let key = WaveBuilder.artistKey(name)
        guard !key.isEmpty, let found = await list("search/artist", ["q": name, "limit": "8"]) else { return nil }
        let artists = found.compactMap(Self.artist)
        // «Моргенштерн» записан в Deezer латиницей
        let spelling = RussianArtists.key(name)
        return (artists.first { WaveBuilder.artistKey($0.name) == key }
            ?? artists.first { !spelling.isEmpty && RussianArtists.key($0.name) == spelling })?.id
    }

    /// Самые популярные песни исполнителя
    func top(of artistID: String, limit: Int = 50) async -> [AppleSong]? {
        await list("artist/\(artistID.dropFirst(Self.prefix.count))/top", ["limit": "\(limit)"])?.compactMap(Self.song(deezer:))
    }

    func related(to artistID: String) async -> [(id: String, name: String)]? {
        await list("artist/\(artistID.dropFirst(Self.prefix.count))/related", ["limit": "20"])?.compactMap(Self.artist)
    }

    // MARK: Песни

    /// Та же песня в каталоге: точное название, обложка и пометка Explicit. nil — не нашлась или никто не ответил.
    /// `isQuick` — второй каталог не спрашиваем: он отвечает дольше и часто просит подождать
    func caption(for song: AppleSong, isQuick: Bool = false) async -> AppleSong? {
        let term = Self.term(title: song.title, artist: song.artist)
        var found = await songs(term, limit: 8)?.first { Self.isSame(song, $0) }
        if found == nil, !isQuick { found = await itunes(term, limit: 8)?.first { Self.isSame(song, $0) } }
        guard let found = found else { return nil }
        // Русскую песню каталог бывает подписывает латиницей — тогда название остаётся таким, как на YouTube
        let isLatin = RadioGuard.isRussian(song.title) && !RadioGuard.isRussian(found.title)
        return AppleSong(id: song.id, title: isLatin ? song.title : found.title, artist: isLatin ? song.artist : found.artist,
                         album: found.album, durationSeconds: song.durationSeconds, artworkTemplate: found.artworkTemplate ?? song.artworkTemplate,
                         isExplicit: found.isExplicit, genres: found.genres)
    }

    /// Песня по названию и исполнителю
    func find(title: String, artist: String) async -> AppleSongSearch.Outcome {
        let term = Self.term(title: title, artist: artist)
        let deezer = await songs(term, limit: 15)
        if let match = AppleSongSearch.best(in: deezer ?? [], title: title, artist: artist) { return .found(match.song) }
        let apple = await itunes(term, limit: 15)
        if let match = AppleSongSearch.best(in: apple ?? [], title: title, artist: artist) { return .found(match.song) }
        return deezer == nil && apple == nil ? .noAnswer : .notFound
    }

    /// Песни исполнителя из поиска iTunes — когда Deezer о нём не ответил
    func appleSongs(by artist: String) async -> [AppleSong] {
        let key = WaveBuilder.artistKey(artist)
        return await itunes(WaveBuilder.primaryArtist(artist), limit: 50)?.filter { WaveBuilder.artistKey($0.artist) == key } ?? []
    }

    private static func term(title: String, artist: String) -> String {
        "\(AppleSongPlayback.primaryArtist(artist)) \(AppleSongPlayback.cleanTitle(title))".trimmingCharacters(in: .whitespaces)
    }

    /// Ролик и песня каталога — одно и то же: совпали название, исполнитель и примерно длительность
    private static func isSame(_ video: AppleSong, _ found: AppleSong) -> Bool {
        guard !TrackQuality.introducesJunk(candidate: found.title, original: video.title) else { return false }
        if video.durationSeconds > 0, found.durationSeconds > 0,
           abs(video.durationSeconds - found.durationSeconds) > TrackQuality.allowedGap(found.durationSeconds) { return false }
        if WaveBuilder.songKey(artist: video.artist, title: video.title) == WaveBuilder.songKey(artist: found.artist, title: found.title) { return true }
        return NameMatching.titlesAlike(video.title, found.title)
            && (video.artist.isEmpty
                || NameMatching.contains(video.artist, AppleSongPlayback.primaryArtist(found.artist))
                || NameMatching.contains(found.artist, AppleSongPlayback.primaryArtist(video.artist)))
    }

    // MARK: Чарты

    private var charts: [String: (date: Date, songs: [AppleSong])] = [:]

    /// Сто самых популярных песен страны; nil — чарт не ответил
    func chart(_ country: String) async -> [AppleSong]? {
        if let known = charts[country], Date().timeIntervalSince(known.date) < 3600 { return known.songs }
        guard let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(country)/music/most-played/100/songs.json") else { return nil }
        let answer = await Self.load(url, timeout: 12)
        guard let feed = Self.json(answer.data)?["feed"] as? [String: Any], let items = feed["results"] as? [[String: Any]] else {
            return charts[country]?.songs
        }
        let songs = items.compactMap(Self.song(chart:))
        if !songs.isEmpty { charts[country] = (Date(), songs) }
        return songs
    }

    /// Что слушают сейчас: в своей стране, а если её чарт не открылся — в России или в США
    func popular() async -> [AppleSong] {
        var asked = Set<String>()
        for country in [Self.country, "ru", "us"] where asked.insert(country).inserted {
            if let songs = await chart(country), !songs.isEmpty { return songs }
        }
        return []
    }

    // MARK: Deezer

    private var deezerAnswers: [String: (date: Date, items: [[String: Any]])] = [:]

    private func songs(_ term: String, limit: Int) async -> [AppleSong]? {
        await list("search", ["q": term, "limit": "\(limit)"])?.compactMap(Self.song(deezer:))
    }

    /// Список из ответа Deezer; nil — не ответил
    private func list(_ path: String, _ items: KeyValuePairs<String, String>) async -> [[String: Any]]? {
        guard let url = Self.link("https://api.deezer.com/" + path, items) else { return nil }
        let key = url.absoluteString
        if let known = deezerAnswers[key], Date().timeIntervalSince(known.date) < 6 * 3600 { return known.items }
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            guard !Task.isCancelled else { return nil }
            let answer = await Self.load(url, timeout: 10)
            guard answer.status == 200, let json = Self.json(answer.data) else { return nil }
            if let error = json["error"] as? [String: Any] {
                // Ошибка 4 — «вы спрашиваете слишком часто»
                guard error["code"] as? Int == 4 else { return nil }
                continue
            }
            let found = json["data"] as? [[String: Any]] ?? []
            if deezerAnswers.count >= 200 { deezerAnswers.removeAll() }
            deezerAnswers[key] = (Date(), found)
            return found
        }
        return nil
    }

    private static func artist(_ item: [String: Any]) -> (id: String, name: String)? {
        guard let id = item["id"] as? Int, let name = item["name"] as? String, !name.isEmpty else { return nil }
        return (prefix + String(id), name)
    }

    private static func song(deezer item: [String: Any]) -> AppleSong? {
        guard let id = item["id"] as? Int, let title = item["title"] as? String, !title.isEmpty else { return nil }
        let people = (item["contributors"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let artist = people.count > 1 ? people.joined(separator: ", ") : (item["artist"] as? [String: Any])?["name"] as? String ?? ""
        guard !artist.isEmpty else { return nil }
        let album = item["album"] as? [String: Any]
        let covers = ["cover_xl", "cover_big", "cover_medium"].compactMap { album?[$0] as? String }
        return AppleSong(id: prefix + String(id), title: title, artist: artist, album: album?["title"] as? String,
                         durationSeconds: item["duration"] as? Int ?? 0, artworkTemplate: covers.first { !$0.isEmpty },
                         isExplicit: item["explicit_lyrics"] as? Bool)
    }

    // MARK: iTunes

    /// Вопросы идут по одному: на частые Apple отвечает отказом
    private var lastAppleQuestion: Task<Void, Never>? = nil
    private var nextAppleAt = Date.distantPast
    /// Apple попросил подождать: до этого времени не спрашиваем
    private var appleOpensAt = Date.distantPast
    private var appleRefusals = 0
    private var appleAnswers: [String: (date: Date, songs: [AppleSong])] = [:]

    /// nil — iTunes не ответил
    private func itunes(_ term: String, limit: Int) async -> [AppleSong]? {
        guard let url = Self.link("https://itunes.apple.com/search", ["term": term, "media": "music", "entity": "song",
                                                                      "limit": "\(limit)", "country": Self.country]) else { return nil }
        if let known = knownAppleAnswer(url) { return known }
        guard Date() >= appleOpensAt else { return nil }
        let previous = lastAppleQuestion
        let question = Task { () -> [AppleSong]? in
            await previous?.value
            return await self.askApple(url)
        }
        lastAppleQuestion = Task { _ = await question.value }
        return await withTaskCancellationHandler { await question.value } onCancel: { question.cancel() }
    }

    private func askApple(_ url: URL) async -> [AppleSong]? {
        if let known = knownAppleAnswer(url) { return known }
        let pause = nextAppleAt.timeIntervalSince(Date())
        if pause > 0 { try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
        // Того, кто спрашивал, уже нет — или Apple успел отказать другому
        guard !Task.isCancelled, Date() >= appleOpensAt else { return nil }
        let answer = await Self.load(url, timeout: 10)
        nextAppleAt = Date().addingTimeInterval(0.9)
        if answer.status == 403 || answer.status == 429 {
            appleOpensAt = Date().addingTimeInterval(20 * Double(1 << min(appleRefusals, 4)))
            appleRefusals += 1
        }
        guard answer.status == 200, let items = Self.json(answer.data)?["results"] as? [[String: Any]] else { return nil }
        appleRefusals = 0
        let songs = items.compactMap(Self.song(itunes:))
        if appleAnswers.count >= 120 { appleAnswers.removeAll() }
        appleAnswers[url.absoluteString] = (Date(), songs)
        return songs
    }

    private func knownAppleAnswer(_ url: URL) -> [AppleSong]? {
        appleAnswers[url.absoluteString].flatMap { Date().timeIntervalSince($0.date) < 3600 ? $0.songs : nil }
    }

    private static func song(itunes item: [String: Any]) -> AppleSong? {
        guard item["wrapperType"] as? String == "track", item["kind"] as? String == "song", let id = item["trackId"] as? Int,
              let title = item["trackName"] as? String, let artist = item["artistName"] as? String else { return nil }
        let album = (item["collectionName"] as? String)?.replacingOccurrences(of: " - (Single|EP)$", with: "", options: .regularExpression)
        return AppleSong(id: String(id), title: title, artist: artist, album: album, durationSeconds: (item["trackTimeMillis"] as? Int ?? 0) / 1000,
                         artworkTemplate: template(item["artworkUrl100"]), isExplicit: item["trackExplicitness"] as? String == "explicit",
                         genres: (item["primaryGenreName"] as? String).map { [$0] })
    }

    private static func song(chart item: [String: Any]) -> AppleSong? {
        guard let id = item["id"] as? String, let title = item["name"] as? String, let artist = item["artistName"] as? String else { return nil }
        // «Музыка» — общий жанр у всех, по нему не сравниваем
        let genres = (item["genres"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.filter { $0 != "Music" && $0 != "Музыка" }
        return AppleSong(id: id, title: title, artist: artist, album: nil, durationSeconds: 0, artworkTemplate: template(item["artworkUrl100"]),
                         isExplicit: (item["contentAdvisoryRating"] as? String)?.lowercased().hasPrefix("expl") == true, genres: genres)
    }

    /// «…/100x100bb.jpg» → «…/{w}x{h}bb.jpg»
    private static func template(_ cover: Any?) -> String? {
        (cover as? String)?.replacingOccurrences(of: "100x100bb", with: "{w}x{h}bb")
    }

    // MARK: Сеть

    private static func link(_ address: String, _ items: KeyValuePairs<String, String>) -> URL? {
        var parts = URLComponents(string: address)
        parts?.queryItems = items.map { URLQueryItem(name: $0.key, value: $0.value) }
        // «Florence + The Machine»: неэкранированный плюс прочли бы как пробел
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }

    private static func json(_ data: Data?) -> [String: Any]? {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// Ответ вместе с кодом HTTP; 0 — ответа не было
    private static func load(_ url: URL, timeout: Double) async -> (status: Int, data: Data?) {
        let request = URLRequest(url: url, timeoutInterval: timeout)
        guard let answer = await withDeadline(timeout, { try? await URLSession.shared.data(for: request) }) else { return (0, nil) }
        return ((answer.1 as? HTTPURLResponse)?.statusCode ?? 0, answer.0)
    }
}

/// Отвечает ли Apple Music. Доступ есть, а ответа может и не быть: другая страна, VPN, сбой. Промолчал — пять минут
/// спрашиваем открытые каталоги, чтобы музыка не ждала его каждый раз
enum AppleAnswers {
    private static let lock = NSLock()
    private static var silentUntil = Date.distantPast
    private static var lastAnswer = Date.distantPast

    static var isOpen: Bool {
        AppleCatalog.isAvailable && lock.withLock { Date() >= silentUntil }
    }

    /// `askedAt` — когда спросили: пока ждали этот ответ, на другой вопрос Apple Music мог и ответить
    static func note(isAnswered: Bool, askedAt: Date) {
        let isSilent = lock.withLock { () -> Bool in
            if isAnswered {
                lastAnswer = Date()
                silentUntil = .distantPast
            } else if lastAnswer < askedAt {
                silentUntil = Date().addingTimeInterval(300)
                return true
            }
            return false
        }
        guard isSilent else { return }
        Task {
            // Пропал интернет — Apple Music ни при чём: спросим его, как только связь вернётся
            let isReachable = await NetworkCheck.isYouTubeReachable()
            if !isReachable { lock.withLock { silentUntil = .distantPast } }
        }
    }
}
