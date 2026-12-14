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

/// Жанр эфира: тег Radio Browser и/или страна
struct LiveGenre: Identifiable, Hashable {
    let id: String
    let title: String
    let tag: String?
    let countryCode: String?

    static func popular(in countryCode: String) -> LiveGenre {
        let name = Locale(identifier: "ru_RU").localizedString(forRegionCode: countryCode.uppercased()) ?? countryCode.uppercased()
        return LiveGenre(id: "country-" + countryCode.lowercased(), title: "Популярное · \(name)", tag: nil, countryCode: countryCode.uppercased())
    }

    static let fixed: [LiveGenre] = [
        LiveGenre(id: "ru", title: "Русское", tag: nil, countryCode: "RU"),
        LiveGenre(id: "pop", title: "Поп", tag: "pop", countryCode: nil),
        LiveGenre(id: "rock", title: "Рок", tag: "rock", countryCode: nil),
        LiveGenre(id: "hiphop", title: "Хип-хоп", tag: "hip hop", countryCode: nil),
        LiveGenre(id: "electronic", title: "Электроника", tag: "electronic", countryCode: nil),
        LiveGenre(id: "house", title: "Хаус", tag: "house", countryCode: nil),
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

        guard let records = await Self.request(path: "/json/stations/search", query: query) else { return cached?.stations ?? [] }
        var seenNames = Set<String>()
        let stations = records.compactMap(Self.parse).filter { station in
            // AVPlayer играет MP3/AAC и HLS; одинаковые станции (зеркала) — один раз
            let codec = station.codec.uppercased()
            let playable = codec.contains("MP3") || codec.contains("AAC") || station.streamURL.contains(".m3u8")
            return playable && seenNames.insert(station.name.lowercased()).inserted
        }
        let top = Array(stations.prefix(40))
        if !top.isEmpty {
            cacheLock.withLock { cache[genre.id] = (Date(), top) }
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
        guard !resolved.isEmpty else { return nil }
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
        // Каталог считает прослушивания — так он поднимает живые станции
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
        guard let text = nowPlaying, !savingSong else { return }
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
                    let playlistTrack = track.toPlaylistTrack()
                    if !PlaylistManager.shared.isTrackFavorite(trackId: playlistTrack.id) {
                        PlaylistManager.shared.toggleFavorite(track: playlistTrack)
                    }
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
