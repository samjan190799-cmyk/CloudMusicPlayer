import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI

/// Настоящая эфирная радиостанция из открытого каталога Radio Browser (radio-browser.info)
struct LiveStation: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let streamURL: String
    let favicon: String?
    let tags: String
    let country: String
    let countryCode: String
    let codec: String
    let bitrate: Int
    let votes: Int

    /// «Россия · 128 кбит/с»
    var subtitle: String {
        var parts: [String] = []
        if !countryCode.isEmpty {
            parts.append(Locale(identifier: "ru_RU").localizedString(forRegionCode: countryCode.uppercased()) ?? country)
        } else if !country.isEmpty {
            parts.append(country)
        }
        if bitrate > 0 { parts.append("\(bitrate) кбит/с") }
        return parts.joined(separator: " · ")
    }

    /// Логотип: только https (картинки по http iOS не загрузит)
    var faviconURL: URL? {
        guard var link = favicon?.trimmingCharacters(in: .whitespaces), !link.isEmpty else { return nil }
        if link.hasPrefix("http://") { link = "https://" + link.dropFirst("http://".count) }
        guard link.hasPrefix("https://") else { return nil }
        return URL(string: link)
    }

    var trackID: String { LiveRadio.trackPrefix + id }

    var playerTrack: PlayerTrack {
        PlayerTrack(
            id: trackID,
            title: name,
            artist: subtitle.isEmpty ? "Радио" : subtitle,
            sourceName: LiveRadio.sourceName,
            localURL: nil,
            remoteURL: URL(string: streamURL),
            googleFileId: nil,
            localCoverURL: nil,
            duration: nil
        )
    }
}

extension LiveStation {
    /// «Радио Кавказ Хит» (Карачаево-Черкесия): в каталоге Radio Browser её нет,
    /// поток — с официального сайта kavkazhit.com (смоук-тест проверяет, что он играет)
    static let kavkazHit = LiveStation(
        id: "builtin-kavkazhit",
        name: "Радио Кавказ Хит",
        streamURL: "https://kavkazhit.hostingradio.ru:8017/kavkazhit96.mp3",
        favicon: nil,
        tags: "caucasus,pop,hits",
        country: "Russia",
        countryCode: "RU",
        codec: "MP3",
        bitrate: 96,
        votes: 0
    )

    /// Станция добавлена вручную (её нет в каталоге — прослушивания туда не отправляем)
    var isBuiltIn: Bool { id.hasPrefix("builtin-") }
}

/// Песня, которая звучала в эфире (журнал «Что играло»)
struct LivePlayedSong: Codable, Identifiable, Hashable {
    let id: UUID
    let text: String
    let stationTrackID: String
    let stationName: String
    let date: Date
    var saved: Bool = false
}

/// Жанр эфира: тег Radio Browser и/или страна
struct LiveGenre: Identifiable, Hashable {
    let id: String
    let title: String
    let tag: String?
    let countryCode: String?
    /// Поиск по названию станции (несколько написаний: кириллица и латиница)
    var names: [String] = []
    /// Эти станции — первыми (например, «Кавказ Хит» в жанре «Кавказ»)
    var featured: [String] = []
    /// Станции, которых нет в каталоге Radio Browser, — добавлены вручную (поток с официального сайта)
    var builtIn: [LiveStation] = []
    /// Другие написания тега (у станций бывает «tech house» и «techhouse») — результаты вместе
    var altTags: [String] = []

    /// «Мои станции» — любимые, без запроса к каталогу
    static let favorites = LiveGenre(id: "favorites", title: "★ Мои станции", tag: nil, countryCode: nil)

    static func popular(in countryCode: String) -> LiveGenre {
        let name = Locale(identifier: "ru_RU").localizedString(forRegionCode: countryCode.uppercased()) ?? countryCode.uppercased()
        return LiveGenre(id: "country-" + countryCode.lowercased(), title: "Популярное · \(name)", tag: nil, countryCode: countryCode.uppercased())
    }

    static let fixed: [LiveGenre] = [
        LiveGenre(id: "ru", title: "Русское", tag: nil, countryCode: "RU"),
        // Кавказская музыка: по названию станции — тега «кавказ» в каталоге нет.
        // Первыми — «Кавказ Хит», за ней кавказский шансон («Душа Кавказа»: кавказская эстрада и шансон)
        LiveGenre(id: "caucasus", title: "Кавказ", tag: nil, countryCode: nil,
                  names: ["Кавказ", "Kavkaz", "Caucasus"],
                  featured: ["кавказ хит", "kavkaz hit", "шансон", "chanson", "shanson", "душа кавказа"],
                  builtIn: [LiveStation.kavkazHit]),
        // Шансон: тег «chanson» есть и у французских станций — русские («Радио Шансон» и т. п.) первыми
        LiveGenre(id: "chanson", title: "Шансон", tag: "chanson", countryCode: nil,
                  featured: ["радио шансон", "шансон", "shanson"],
                  altTags: ["шансон", "russian chanson", "shanson"]),
        LiveGenre(id: "pop", title: "Поп", tag: "pop", countryCode: nil),
        LiveGenre(id: "rock", title: "Рок", tag: "rock", countryCode: nil),
        LiveGenre(id: "hiphop", title: "Хип-хоп", tag: "hip hop", countryCode: nil),
        LiveGenre(id: "electronic", title: "Электроника", tag: "electronic", countryCode: nil),
        LiveGenre(id: "house", title: "Хаус", tag: "house", countryCode: nil),
        LiveGenre(id: "techhouse", title: "Тех-хаус", tag: "tech house", countryCode: nil, altTags: ["techhouse", "tech-house"]),
        LiveGenre(id: "techno", title: "Техно", tag: "techno", countryCode: nil, altTags: ["minimal techno"]),
        LiveGenre(id: "dance", title: "Дэнс", tag: "dance", countryCode: nil),
        LiveGenre(id: "lofi", title: "Lo-fi", tag: "lofi", countryCode: nil),
        LiveGenre(id: "chillout", title: "Чилаут", tag: "chillout", countryCode: nil),
        LiveGenre(id: "jazz", title: "Джаз", tag: "jazz", countryCode: nil),
        LiveGenre(id: "classical", title: "Классика", tag: "classical", countryCode: nil),
        LiveGenre(id: "rnb", title: "R&B", tag: "rnb", countryCode: nil),
        LiveGenre(id: "metal", title: "Метал", tag: "metal", countryCode: nil),
        LiveGenre(id: "80s", title: "80-е", tag: "80s", countryCode: nil),
        LiveGenre(id: "90s", title: "90-е", tag: "90s", countryCode: nil)
    ]
}

/// Живое радио: каталог станций, воспроизведение эфира и «что сейчас звучит» (метаданные ICY)
final class LiveRadio: NSObject, ObservableObject {
    static let shared = LiveRadio()
    static let sourceName = "Радио"
    static let trackPrefix = "radio:"

    /// «Исполнитель — Песня», которую сейчас передаёт станция (если передаёт)
    @Published private(set) var nowPlaying: String? = nil
    @Published private(set) var savingSong = false
    /// Любимые станции (★)
    @Published private(set) var favoriteStations: [LiveStation] = []
    /// Журнал «Что играло»: новые сверху
    @Published private(set) var playedSongs: [LivePlayedSong] = []
    /// Файла нет или он не прочитался (см. `PlaylistManager.isUnread`)
    private(set) var areFavoritesUnread = false
    private(set) var isPlayedUnread = false
    /// Станции, которые попадались в каталоге, по id трека — чтобы отметить ★ прямо из плеера
    private var knownStations: [String: LiveStation] = [:]

    private var cache: [String: (date: Date, stations: [LiveStation])] = [:]
    private let cacheLock = NSLock()
    /// Логотипы станций по id трека — для обложки в плеере и истории
    private var favicons: [String: URL] = [:]
    private let faviconLock = NSLock()
    private var metadataOutput: AVPlayerItemMetadataOutput? = nil
    private weak var observedItem: AVPlayerItem?

    private static let mirrors = [
        "https://de1.api.radio-browser.info",
        "https://de2.api.radio-browser.info",
        "https://nl1.api.radio-browser.info",
        "https://fi1.api.radio-browser.info",
        "https://at1.api.radio-browser.info"
    ]
    /// Каталог просит представляться
    private static let userAgent = "CloudPlayer-iOS/1.0"
    private static let faviconsKey = "liveRadioFavicons"

    private override init() {
        super.init()
        if let saved = UserDefaults.standard.dictionary(forKey: Self.faviconsKey) as? [String: String] {
            favicons = saved.compactMapValues(URL.init(string:))
        }
        if let data = try? Data(contentsOf: Self.favoritesURL),
           let stations = try? JSONDecoder().decode([LiveStation].self, from: data) {
            favoriteStations = stations
            stations.forEach { knownStations[$0.trackID] = $0 }
        } else {
            areFavoritesUnread = true
        }
        if let data = try? Data(contentsOf: Self.playedURL),
           let songs = try? JSONDecoder().decode([LivePlayedSong].self, from: data) {
            playedSongs = songs
        } else {
            isPlayedUnread = true
        }
    }

    private static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private static var favoritesURL: URL { documents.appendingPathComponent("LiveRadioFavorites.json") }
    private static var playedURL: URL { documents.appendingPathComponent("LiveRadioPlayed.json") }

    // MARK: ★ Любимые станции

    func isFavorite(_ trackID: String) -> Bool {
        favoriteStations.contains { $0.trackID == trackID }
    }

    func toggleFavorite(_ station: LiveStation) {
        if let index = favoriteStations.firstIndex(where: { $0.id == station.id }) {
            favoriteStations.remove(at: index)
            AppRouter.shared.showToast("«\(station.name)» убрана из любимых станций", icon: "star.slash")
        } else {
            favoriteStations.insert(station, at: 0)
            knownStations[station.trackID] = station
            if let url = station.faviconURL {
                faviconLock.withLock { favicons[station.trackID] = url }
            }
            AppRouter.shared.showToast("«\(station.name)» — в любимых станциях", icon: "star.fill")
        }
        HapticManager.shared.triggerImpact(style: .light)
        saveFavorites()
    }

    /// Свой порядок «Моих станций» (перетаскивание)
    func setFavoriteOrder(_ ids: [String]) {
        let byID = Dictionary(favoriteStations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered = ids.compactMap { byID[$0] }
        // Станции, которых нет в списке (добавили, пока перетаскивали) — в конец
        ordered += favoriteStations.filter { !ids.contains($0.id) }
        guard ordered.map({ $0.id }) != favoriteStations.map({ $0.id }) else { return }
        favoriteStations = ordered
        saveFavorites()
    }

    /// ★ из плеера: станция по треку (из каталога или собранная из самого трека)
    func toggleFavorite(track: PlayerTrack) {
        guard Self.isLive(track) else { return }
        let station = knownStations[track.id] ?? LiveStation(
            id: String(track.id.dropFirst(Self.trackPrefix.count)),
            name: track.title,
            streamURL: track.remoteURL?.absoluteString ?? "",
            favicon: faviconURL(for: track.id)?.absoluteString,
            tags: "",
            country: track.artist == "Радио" ? "" : track.artist,
            countryCode: "",
            codec: "",
            bitrate: 0,
            votes: 0
        )
        guard !station.streamURL.isEmpty else { return }
        toggleFavorite(station)
    }

    /// Играть любимые станции: «вперёд/назад» листают их
    func playFavorite(_ station: LiveStation) {
        play(station, in: favoriteStations)
    }

    /// Станции, собранные со всех устройств
    func replace(favorites next: [LiveStation]) {
        favoriteStations = next
        next.forEach { knownStations[$0.trackID] = $0 }
        saveFavorites()
    }

    /// Пишем сразу, а не в очереди: два изменения подряд легли бы в файл не по порядку
    private func saveFavorites() {
        guard let data = try? JSONEncoder().encode(favoriteStations) else { return }
        try? data.write(to: Self.favoritesURL, options: .atomic)
    }

    // MARK: Журнал «Что играло»

    private func recordPlayed(_ text: String) {
        guard let station = AudioPlayerManager.shared.currentTrack, Self.isLive(station) else { return }
        // Последнюю мог записать и другой телефон: у неё от станции только название
        if let last = playedSongs.first, last.text == text, last.stationTrackID == station.id || last.stationName == station.title { return }
        playedSongs.insert(LivePlayedSong(id: UUID(), text: text, stationTrackID: station.id, stationName: station.title, date: Date()), at: 0)
        if playedSongs.count > 300 { playedSongs.removeLast(playedSongs.count - 300) }
        savePlayed()
    }

    func removePlayed(_ entry: LivePlayedSong) {
        playedSongs.removeAll { $0.id == entry.id }
        savePlayed()
    }

    func clearPlayed() {
        playedSongs.removeAll()
        savePlayed()
    }

    private func markSaved(_ text: String) {
        var changed = false
        for index in playedSongs.indices where playedSongs[index].text == text && !playedSongs[index].saved {
            playedSongs[index].saved = true
            changed = true
        }
        if changed { savePlayed() }
    }

    /// «Что играло», собранное со всех устройств
    func replace(played next: [LivePlayedSong]) {
        playedSongs = next
        savePlayed()
    }

    private func savePlayed() {
        guard let data = try? JSONEncoder().encode(playedSongs) else { return }
        try? data.write(to: Self.playedURL, options: .atomic)
    }

    static func isLive(_ track: PlayerTrack) -> Bool {
        track.sourceName == sourceName || track.id.hasPrefix(trackPrefix)
    }

    static func isLive(_ track: PlaylistTrack) -> Bool {
        track.sourceName == sourceName || track.id.hasPrefix(trackPrefix)
    }

    func faviconURL(for trackID: String) -> URL? {
        faviconLock.withLock { favicons[trackID] }
    }

    // MARK: Каталог

    func stations(for genre: LiveGenre) async -> [LiveStation] {
        let cached = cacheLock.withLock { cache[genre.id] }
        if let cached = cached, Date().timeIntervalSince(cached.date) < 3600 {
            return cached.stations
        }
        var query: [URLQueryItem] = [
            URLQueryItem(name: "order", value: "clickcount"),
            URLQueryItem(name: "reverse", value: "true"),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "limit", value: "80")
        ]
        if let tag = genre.tag { query.append(URLQueryItem(name: "tag", value: tag)) }
        if let country = genre.countryCode { query.append(URLQueryItem(name: "countrycode", value: country)) }

        var records: [[String: Any]] = []
        // Каталог не ответил — хотя бы встроенные станции жанра
        let fallback = cached?.stations ?? genre.builtIn
        if !genre.altTags.isEmpty {
            // Тег в нескольких написаниях: основной запрос + варианты, результаты вместе
            var answered = false
            if let found = await Self.request(path: "/json/stations/search", query: query) {
                answered = true
                records += found
            }
            let base = query.filter { $0.name != "tag" }
            for tag in genre.altTags {
                if let found = await Self.request(path: "/json/stations/search", query: base + [URLQueryItem(name: "tag", value: tag)]) {
                    answered = true
                    records += found
                }
            }
            guard answered else { return fallback }
        } else if genre.names.isEmpty {
            guard let found = await Self.request(path: "/json/stations/search", query: query) else { return fallback }
            records = found
        } else {
            // Жанр по названию станции: несколько написаний, результаты вместе
            var answered = false
            for name in genre.names {
                if let found = await Self.request(path: "/json/stations/search", query: query + [URLQueryItem(name: "name", value: name)]) {
                    answered = true
                    records += found
                }
            }
            guard answered else { return fallback }
        }
        var seenNames = Set(genre.builtIn.map { $0.name.lowercased() })
        var stations = genre.builtIn + records.compactMap(Self.parse).filter { station in
            // AVPlayer играет MP3/AAC и HLS; одинаковые станции (зеркала) — один раз
            let codec = station.codec.uppercased()
            let playable = codec.contains("MP3") || codec.contains("AAC") || station.streamURL.contains(".m3u8")
            return playable && seenNames.insert(station.name.lowercased()).inserted
        }
        if !genre.featured.isEmpty {
            // Названные станции — в начало (порядок по популярности внутри сохраняется)
            let isFeatured: (LiveStation) -> Bool = { station in
                let name = station.name.lowercased()
                return genre.featured.contains { name.contains($0) }
            }
            stations = stations.filter(isFeatured) + stations.filter { !isFeatured($0) }
        }
        let top = Array(stations.prefix(40))
        if !top.isEmpty {
            cacheLock.withLock { cache[genre.id] = (Date(), top) }
            await MainActor.run {
                top.forEach { self.knownStations[$0.trackID] = $0 }
            }
        }
        return top
    }

    private static func request(path: String, query: [URLQueryItem]) async -> [[String: Any]]? {
        for mirror in mirrors {
            guard var components = URLComponents(string: mirror + path) else { continue }
            components.queryItems = query
            guard let url = components.url else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            guard let result = try? await URLSession.shared.data(for: request),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let records = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]] else { continue }
            return records
        }
        print("LiveRadio: каталог Radio Browser не ответил ни с одного зеркала")
        return nil
    }

    private static func countClick(stationID: String) async {
        guard let mirror = mirrors.first, let url = URL(string: mirror + "/json/url/" + stationID) else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        _ = try? await URLSession.shared.data(for: request)
    }

    private static func parse(_ record: [String: Any]) -> LiveStation? {
        guard let id = record["stationuuid"] as? String,
              let name = (record["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let resolved = (record["url_resolved"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (record["url"] as? String ?? "")
        guard resolved.lowercased().hasPrefix("http") else { return nil }
        return LiveStation(
            id: id,
            name: name,
            streamURL: resolved,
            favicon: record["favicon"] as? String,
            tags: record["tags"] as? String ?? "",
            country: record["country"] as? String ?? "",
            countryCode: record["countrycode"] as? String ?? "",
            codec: record["codec"] as? String ?? "",
            bitrate: record["bitrate"] as? Int ?? 0,
            votes: record["votes"] as? Int ?? 0
        )
    }

    // MARK: Воспроизведение

    /// Играть станцию; «вперёд/назад» в плеере переключают станции этого списка
    func play(_ station: LiveStation, in list: [LiveStation]) {
        list.forEach { knownStations[$0.trackID] = $0 }
        faviconLock.withLock {
            for item in list {
                if let url = item.faviconURL { favicons[item.trackID] = url }
            }
            if favicons.count > 300 {
                favicons = Dictionary(uniqueKeysWithValues: favicons.prefix(300).map { ($0.key, $0.value) })
            }
            UserDefaults.standard.set(favicons.mapValues { $0.absoluteString }, forKey: Self.faviconsKey)
        }
        HapticManager.shared.triggerImpact(style: .medium)
        AudioPlayerManager.shared.isShuffleEnabled = false
        TrackActions.playOrToggle(station.playerTrack, in: list.map { $0.playerTrack })
        // Каталог считает прослушивания — так он поднимает живые станции (встроенных в нём нет)
        guard !station.isBuiltIn else { return }
        Task.detached(priority: .utility) {
            await Self.countClick(stationID: station.id)
        }
    }

    // MARK: Что сейчас звучит (ICY)

    /// Подключить чтение метаданных эфира к новому элементу плеера
    func observe(_ item: AVPlayerItem, isLive: Bool) {
        if let output = metadataOutput, let previous = observedItem {
            previous.remove(output)
        }
        metadataOutput = nil
        observedItem = nil
        DispatchQueue.main.async { self.nowPlaying = nil }
        guard isLive else { return }
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        metadataOutput = output
        observedItem = item
    }

    // MARK: ♥ Песня из эфира

    /// Найти звучащую песню в Apple Music, подобрать звук на YouTube и добавить в избранное
    func saveCurrentSong() {
        guard let text = nowPlaying else { return }
        saveSong(text)
    }

    /// Сохранить песню из эфира (сейчас звучащую или из журнала «Что играло»)
    func saveSong(_ text: String) {
        guard !savingSong else { return }
        guard AppleCatalog.isAvailable else {
            AppRouter.shared.showToast("Подключите Apple Music в настройках, чтобы сохранять песни из эфира", icon: "music.note")
            return
        }
        savingSong = true
        Task {
            var found: AppleSong? = nil
            if let results = try? await AppleCatalog.search(text, limit: 5) {
                found = results.songs.first
            }
            await MainActor.run {
                guard let song = found else {
                    self.savingSong = false
                    AppRouter.shared.showToast("Не нашли «\(text)» в Apple Music", icon: "exclamationmark.triangle.fill")
                    return
                }
                AppleSongPlayback.shared.withPlayerTrack(song) { track in
                    self.savingSong = false
                    PlaylistManager.shared.addFavorite(track.toPlaylistTrack())
                    self.markSaved(text)
                    AppRouter.shared.showToast("«\(song.title)» — в избранном", icon: "heart.fill")
                }
                // Если пара на YouTube не нашлась, withPlayerTrack сам покажет ошибку
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.savingSong = false }
            }
        }
    }
}

extension LiveRadio: AVPlayerItemMetadataOutputPushDelegate {
    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        for group in groups {
            for item in group.items {
                let isTitle = item.commonKey == .commonKeyTitle
                    || (item.identifier?.rawValue.lowercased().contains("streamtitle") ?? false)
                guard isTitle, let value = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
                nowPlaying = Self.isSongTitle(value) ? value : nil
                if let song = nowPlaying { recordPlayed(song) }
                updateLockScreen()
                return
            }
        }
    }

    /// Пустые и служебные заголовки («-», сайт станции «radiovanya.ru», её название) — не песня
    private static func isSongTitle(_ value: String) -> Bool {
        let cleaned = value.trimmingCharacters(in: CharacterSet(charactersIn: " -–—|"))
        guard cleaned.count >= 3, cleaned.rangeOfCharacter(from: .letters) != nil else { return false }
        let lower = cleaned.lowercased()
        if !lower.contains(" "), lower.range(of: #"^(https?://)?[\w.-]+\.[a-zа-я]{2,}(/\S*)?$"#, options: .regularExpression) != nil {
            return false
        }
        if let station = AudioPlayerManager.shared.currentTrack, isLive(station),
           station.title.lowercased() == lower {
            return false
        }
        return true
    }

    /// Подписи экрана блокировки: песня из эфира, станция — вместо альбома
    func updateLockScreen() {
        guard let song = nowPlaying, let station = AudioPlayerManager.shared.currentTrack,
              Self.isLive(station) else { return }
        let parts = song.components(separatedBy: " - ")
        let center = MPNowPlayingInfoCenter.default()
        if parts.count >= 2 {
            center.nowPlayingInfo?[MPMediaItemPropertyArtist] = parts[0]
            center.nowPlayingInfo?[MPMediaItemPropertyTitle] = parts.dropFirst().joined(separator: " - ")
        } else {
            center.nowPlayingInfo?[MPMediaItemPropertyTitle] = song
        }
        center.nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] = station.title
    }
}
