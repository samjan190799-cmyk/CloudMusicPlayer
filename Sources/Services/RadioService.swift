import Foundation
import MusicKit
import SwiftUI

/// Радиостанция: бесконечный поток песен по жанру или настроению.
/// Песни — из Apple Music (жанровые чарты страны, плейлисты Apple под настроение), звук — из YouTube.
struct RadioStation: Identifiable, Hashable {
    enum Kind: Hashable {
        /// Жанр Apple Music (id жанра для чартов)
        case genre(String)
        /// Настроение: поисковый запрос для плейлистов Apple Music
        case mood(String)
        /// Музыка страны: чарт жанра в её витрине + редакционные плейлисты Apple по запросу
        /// (у Apple Music нет жанра «русская поп-музыка», а чарт поп-музыки России — почти весь русский)
        case regional(genre: String, storefront: String, playlists: String)
        /// Жанр, которого нет среди жанров Apple Music (тех-хаус, техно): песни из плейлистов Apple по запросу
        case playlists(String)
        /// Жанр чужой витрины (шансон — в российской): жанр каталога по названию, если он там есть,
        /// и плейлисты по запросу — оба в этой витрине, а не в витрине Apple ID пользователя
        case storefrontPlaylists(storefront: String, term: String, genreNames: [String])
    }

    let id: String
    let title: String
    let kind: Kind
    /// Два цвета градиента карточки
    let colors: [Color]

    var context: String { "radio:" + id }

    var caption: String {
        switch kind {
        case .genre, .regional, .playlists, .storefrontPlaylists: return "Радио по жанру"
        case .mood: return "Радио под настроение"
        }
    }

    /// Запрос для поиска плейлистов YouTube — из них станция берёт песни
    var youTubeQuery: String {
        Self.youTubeQueries[id] ?? (title + " хиты")
    }

    private static let youTubeQueries: [String: String] = [
        "rrupop": "русская поп музыка хиты", "rrurap": "русский рэп хиты", "schanson": "шансон хиты",
        "g18": "hip hop hits", "g14": "pop hits", "g21": "rock hits", "g7": "electronic music hits",
        "g17": "dance hits", "ptechhouse": "tech house hits", "ptechno": "techno hits", "g15": "r&b hits",
        "g20": "alternative rock hits", "g1153": "metal hits", "g11": "jazz classics", "g5": "classical music best",
        "g24": "reggae hits", "g12": "latin hits", "g51": "kpop hits", "g16": "movie soundtracks",
        "mchill": "chill music", "mworkout": "workout music", "mgym": "gym music", "mparty": "party hits",
        "mfocus": "music for work and focus", "mdrive": "road trip songs", "mlove": "love songs",
        "msad": "sad songs", "msleep": "relaxing sleep music"
    ]

    // MARK: Станции

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    private static func genre(_ id: String, _ title: String, _ a: UInt32, _ b: UInt32) -> RadioStation {
        RadioStation(id: "g" + id, title: title, kind: .genre(id), colors: [rgb(a), rgb(b)])
    }

    private static func mood(_ id: String, _ title: String, _ term: String, _ a: UInt32, _ b: UInt32) -> RadioStation {
        RadioStation(id: "m" + id, title: title, kind: .mood(term), colors: [rgb(a), rgb(b)])
    }

    private static func playlistGenre(_ id: String, _ title: String, _ term: String, _ a: UInt32, _ b: UInt32) -> RadioStation {
        RadioStation(id: "p" + id, title: title, kind: .playlists(term), colors: [rgb(a), rgb(b)])
    }

    private static func storefrontPlaylists(_ id: String, _ title: String, storefront: String, term: String, genreNames: [String], _ a: UInt32, _ b: UInt32) -> RadioStation {
        RadioStation(id: "s" + id, title: title, kind: .storefrontPlaylists(storefront: storefront, term: term, genreNames: genreNames), colors: [rgb(a), rgb(b)])
    }

    private static func regional(_ id: String, _ title: String, genre: String, storefront: String, playlists: String, _ a: UInt32, _ b: UInt32) -> RadioStation {
        RadioStation(id: "r" + id, title: title, kind: .regional(genre: genre, storefront: storefront, playlists: playlists), colors: [rgb(a), rgb(b)])
    }

    /// Жанры Apple Music (id из каталога) с русскими названиями; первыми — русская музыка
    static let genres: [RadioStation] = [
        regional("rupop", "Русский поп", genre: "14", storefront: "ru", playlists: "Русская поп-музыка", 0xF08AA8, 0xB77BE0),
        regional("rurap", "Русский рэп", genre: "18", storefront: "ru", playlists: "Русский рэп", 0x6C7FD8, 0x3E4F9E),
        // Шансон — из российской витрины: в витринах других стран (Армения и т. д.) его плейлистов может не быть
        storefrontPlaylists("chanson", "Шансон", storefront: "ru", term: "Шансон", genreNames: ["шансон", "chanson"], 0xD99A6C, 0x8A4A3E),
        genre("18", "Хип-хоп", 0x8E7CF0, 0x5B8DEF),
        genre("14", "Поп", 0xF29BB8, 0xE86F8E),
        genre("21", "Рок", 0xE07A5F, 0xB5523B),
        genre("7", "Электроника", 0x4FC3D9, 0x3D7FD6),
        genre("17", "Дэнс", 0xF2B05E, 0xEB7F4F),
        playlistGenre("techhouse", "Тех-хаус", "Tech House", 0x5EE0C8, 0x3A6FD8),
        playlistGenre("techno", "Техно", "Techno", 0x4B4B6B, 0x1F1F33),
        genre("15", "R&B", 0xC08AE0, 0x8A5CC7),
        genre("20", "Альтернатива", 0x7FB59C, 0x4E8A75),
        genre("1153", "Метал", 0x6F7685, 0x3E4350),
        genre("11", "Джаз", 0xD9A86C, 0xA9743F),
        genre("5", "Классика", 0xB8A99A, 0x8C7B6B),
        genre("24", "Регги", 0x8CC66D, 0xE0B94E),
        genre("12", "Латино", 0xF08A5D, 0xD4507A),
        genre("51", "K-Pop", 0xF5A3C7, 0x9B8CF2),
        genre("16", "Саундтреки", 0x7C9CC9, 0x4D6A9C)
    ]

    /// Настроения: плейлисты Apple Music по запросу
    static let moods: [RadioStation] = [
        mood("chill", "Спокойное", "Chill", 0x8FC1D4, 0x6A9AC4),
        mood("workout", "Бодрое", "Workout", 0xF0845C, 0xE2525C),
        // «Бодрое» ищет плейлисты «Workout», «Тренировка» — «Gym» (залы, кардио): песни не повторяются
        mood("gym", "Тренировка", "Gym", 0x8CD94F, 0x2FA85C),
        mood("party", "Вечеринка", "Party", 0xC77DF0, 0xF07DB0),
        mood("focus", "Для работы", "Focus", 0x9DB4A0, 0x6C8E7B),
        mood("drive", "В дорогу", "Road Trip", 0xF2C14E, 0xE88B4D),
        mood("love", "Романтика", "Love Songs", 0xF2A0A8, 0xD9708A),
        mood("sad", "Грустное", "Sad Songs", 0x8E9BB8, 0x5F6E8F),
        mood("sleep", "Для сна", "Sleep", 0x7B7FC4, 0x4B4F8F)
    ]
}

/// Играющее радио: набирает песни станции, перемешивает и подкладывает новые по мере прослушивания
final class RadioPlayer: ObservableObject {
    static let shared = RadioPlayer()

    @Published private(set) var activeStation: RadioStation? = nil
    @Published private(set) var loadingStationID: String? = nil
    /// Жанры, для которых в стране пользователя есть чарт (сначала — все известные)
    @Published private(set) var genres: [RadioStation] = RadioStation.genres.filter { ContentFilter.allows($0) }

    /// Песни станции, которые ещё не попали в очередь
    private var pool: [AppleSong] = []
    /// Песни, которые выбрал YouTube: id песни станции («yt:…») → ролик
    private var ytSources: [String: YouTubeTrack] = [:]
    private var queuedIDs: Set<String> = []
    private var genresLoaded = false
    private var refilling = false

    private init() {
        AppleSongPlayback.shared.onNearEnd = { [weak self] context in
            self?.refill(context: context)
        }
    }

    /// Станция сейчас играет (а не просто была запущена раньше)
    func isPlaying(_ station: RadioStation) -> Bool {
        activeStation?.id == station.id
            && AppleSongPlayback.shared.playingContext == station.context
            && AppleSongPlayback.shared.currentTrackInPlayingList
    }

    /// Нажатие на карточку: запустить станцию или поставить её на паузу / продолжить
    func toggle(_ station: RadioStation) {
        if isPlaying(station), AudioPlayerManager.shared.currentTrack != nil {
            AudioPlayerManager.shared.togglePlayPause()
            return
        }
        start(station)
    }

    func start(_ station: RadioStation) {
        guard loadingStationID == nil else { return }
        loadingStationID = station.id
        HapticManager.shared.triggerImpact(style: .medium)
        Task { [weak self] in
            let built = await Self.stationSongs(for: station)
            let songs = built.songs
            let shuffled = Self.popularFirstShuffle(songs)
            // Первым песням — обложки и названия из Apple Music до старта
            let first = await Self.decorate(Array(shuffled.prefix(14)), sources: built.sources)
            await MainActor.run {
                guard let self = self else { return }
                self.loadingStationID = nil
                guard !first.isEmpty else {
                    let message = built.hadAny
                        ? "В «\(station.title)» не нашлось подходящих песен — фильтр в Настройках → Фильтр песен"
                        : "Радио «\(station.title)» сейчас недоступно"
                    AppRouter.shared.showToast(message, icon: "exclamationmark.triangle.fill")
                    return
                }
                self.ytSources = built.sources
                self.pool = Array(shuffled.dropFirst(14))
                self.queuedIDs = Set(shuffled.prefix(14).map { $0.id })
                self.activeStation = station
                AudioPlayerManager.shared.isShuffleEnabled = false
                AppleSongPlayback.shared.playFirstAvailable(first, context: station.context)
                AppRouter.shared.showToast("Радио «\(station.title)»", icon: "dot.radiowaves.left.and.right")
            }
        }
    }

    /// Подложить ещё песен в конец (бесконечное радио)
    private func refill(context: String) {
        guard let station = activeStation, station.context == context, !refilling else { return }
        if pool.count < 10 {
            refilling = true
            Task { [weak self] in
                let built = await Self.stationSongs(for: station)
                let more = built.songs
                await MainActor.run {
                    guard let self = self else { return }
                    self.refilling = false
                    self.ytSources.merge(built.sources) { current, _ in current }
                    // Всё уже звучало — начинаем круг заново, но в другом порядке
                    let fresh = more.filter { !self.queuedIDs.contains($0.id) }
                    self.pool.append(contentsOf: (fresh.isEmpty ? more : fresh).shuffled())
                    if fresh.isEmpty { self.queuedIDs.removeAll() }
                    self.pushFromPool(context: context)
                }
            }
            return
        }
        pushFromPool(context: context)
    }

    /// Отсев: ускоренные/замедленные и т. п. версии, фильтр содержания, песни с 👎, слишком короткие (< 75 с) и длинные (> 10 мин),
    /// повторы одной песни (разные альбомы), не больше 4 песен одного исполнителя на станцию
    static func curate(_ songs: [AppleSong]) -> [AppleSong] {
        var seen = Set<String>()
        var perArtist: [String: Int] = [:]
        return songs.filter { song in
            guard !TrackQuality.isJunkVersion(song.title), ContentFilter.allows(song), !Dislikes.shared.contains(song) else { return false }
            if song.durationSeconds > 0 && (song.durationSeconds < 75 || song.durationSeconds > 600) { return false }
            guard seen.insert(WaveBuilder.songKey(artist: song.artist, title: song.title)).inserted else { return false }
            let artist = WaveBuilder.artistKey(song.artist)
            guard perArtist[artist, default: 0] < 4 else { return false }
            perArtist[artist, default: 0] += 1
            return true
        }
    }

    /// Хиты (начало чарта и плейлистов) — первыми, но в случайном порядке внутри каждой дюжины
    static func popularFirstShuffle(_ songs: [AppleSong]) -> [AppleSong] {
        stride(from: 0, to: songs.count, by: 12).flatMap { start in
            Array(songs[start..<min(start + 12, songs.count)]).shuffled()
        }
    }

    private func pushFromPool(context: String) {
        let batch = Array(pool.prefix(10))
        pool.removeFirst(batch.count)
        batch.forEach { queuedIDs.insert($0.id) }
        let sources = ytSources
        Task {
            let ready = await Self.decorate(batch, sources: sources)
            await MainActor.run {
                AppleSongPlayback.shared.appendToPlayingList(ready, context: context)
            }
        }
    }

    // MARK: Песни выбирает YouTube

    /// Песни станции: из популярных плейлистов YouTube по запросу станции; если YouTube не ответил —
    /// как раньше, по чартам и плейлистам Apple Music. `hadAny` — было из чего выбирать до фильтров
    private static func stationSongs(for station: RadioStation) async -> (songs: [AppleSong], sources: [String: YouTubeTrack], hadAny: Bool) {
        let videos = await youTubeCandidates(for: station)
        var sources: [String: YouTubeTrack] = [:]
        let synthetic = videos.map { video -> AppleSong in
            let display = video.display
            let id = "yt:" + video.id
            sources[id] = video
            return AppleSong(id: id, title: display.title, artist: display.artist, album: nil,
                             durationSeconds: video.duration, artworkTemplate: video.thumbnailUrl)
        }
        let picked = curate(synthetic)
        if picked.count >= 8 {
            return (picked, sources, true)
        }
        let raw = await loadSongs(for: station)
        return (curate(raw), [:], !raw.isEmpty || !videos.isEmpty)
    }

    /// До трёх популярных плейлистов YouTube по запросу станции, по кругу (первые песни каждого, потом вторые…);
    /// без длинных миксов и коротких отрывков, без живых записей и т. п. и без тёмной тематики
    private static func youTubeCandidates(for station: RadioStation) async -> [YouTubeTrack] {
        guard let playlists = await YouTubeChannelAPI.searchPlaylists(query: station.youTubeQuery) else { return [] }
        var lists: [[YouTubeTrack]] = []
        for playlist in playlists.prefix(5) where lists.count < 3 {
            guard let page = await YouTubeChannelAPI.playlistPage(id: playlist.id), page.tracks.count >= 5 else { continue }
            lists.append(page.tracks)
        }
        var result: [YouTubeTrack] = []
        var seen = Set<String>()
        let longest = lists.map { $0.count }.max() ?? 0
        for index in 0..<longest {
            for list in lists where index < list.count {
                if seen.insert(list[index].id).inserted {
                    result.append(list[index])
                }
            }
        }
        return result.filter { video in
            video.duration >= 75 && video.duration <= 600
                && !TrackQuality.introducesJunk(candidate: video.title, original: "")
                && !(ContentFilter.hidesDark && ContentFilter.isDark(title: video.title, artist: video.uploader, album: nil))
        }
    }

    /// Песням, которые выбрал YouTube, — обложка, название и пометка Explicit из Apple Music (если песня там есть),
    /// и готовая пара, чтобы не искать звук заново. Остальные песни — как есть. Фильтр содержания — после этого
    private static func decorate(_ songs: [AppleSong], sources: [String: YouTubeTrack]) async -> [AppleSong] {
        let useApple = AppleMusicCatalog.isActive
        var result = [AppleSong?](repeating: nil, count: songs.count)
        await withTaskGroup(of: (Int, AppleSong?).self) { group in
            for (index, song) in songs.enumerated() {
                group.addTask {
                    guard let video = sources[song.id] else { return (index, song) }
                    var ready = song
                    if useApple, let apple = await appleMatch(for: song) {
                        ready = AppleSong(id: song.id, title: apple.title, artist: apple.artist, album: apple.album,
                                          durationSeconds: song.durationSeconds,
                                          artworkTemplate: apple.artworkTemplate ?? song.artworkTemplate,
                                          isExplicit: apple.isExplicit)
                    }
                    // С подписями Apple Music песня с 👎 узнаётся и под другим роликом
                    guard ContentFilter.allows(ready), !Dislikes.shared.contains(ready) else { return (index, nil) }
                    let track = YouTubeTrack(
                        id: video.id,
                        title: ready.title,
                        uploader: ready.artist,
                        duration: video.duration,
                        thumbnailUrl: ready.artworkURL(size: 1000)?.absoluteString ?? video.thumbnailUrl
                    )
                    let songID = ready.id
                    await MainActor.run {
                        AppleSongPlayback.shared.preset(track, for: songID)
                    }
                    return (index, ready)
                }
            }
            for await (index, song) in group {
                result[index] = song
            }
        }
        return result.compactMap { $0 }
    }

    /// Та же песня в Apple Music: совпадают название и исполнитель
    private static func appleMatch(for song: AppleSong) async -> AppleSong? {
        guard let results = try? await AppleCatalog.search("\(song.artist) \(song.title)", limit: 5) else { return nil }
        let wantedTitle = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(song.title))
        let primary = AppleSongPlayback.primaryArtist(song.artist)
        let wantedArtist = AppleMusicCatalog.normalized(primary)
        guard !wantedTitle.isEmpty else { return nil }
        return results.songs.first { candidate in
            let title = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(candidate.title))
            guard !title.isEmpty else { return false }
            let titleOK = title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title)
                || NameMatching.titlesAlike(candidate.title, song.title)
            let artist = AppleMusicCatalog.normalized(candidate.artist)
            let artistOK = wantedArtist.isEmpty || artist.contains(wantedArtist) || (!artist.isEmpty && wantedArtist.contains(artist))
                || NameMatching.contains(candidate.artist, primary)
            return titleOK && artistOK
        }
    }

    // MARK: Жанры страны

    /// Страна сменилась («Мой регион»): жанры каталога нужно узнать заново
    func reloadGenres() {
        genresLoaded = false
        genres = RadioStation.genres.filter { ContentFilter.allows($0) }
        loadGenresIfNeeded()
    }

    /// Оставляем жанры, которые есть в каталоге страны (если ответ не пришёл — показываем все)
    func loadGenresIfNeeded() {
        guard !genresLoaded, MusicAuthorization.currentStatus == .authorized else { return }
        genresLoaded = true
        Task { [weak self] in
            guard let ids = await Self.storefrontGenreIDs(), !ids.isEmpty else { return }
            await MainActor.run {
                let available = RadioStation.genres.filter { station in
                    guard ContentFilter.allows(station) else { return false }
                    if case .genre(let id) = station.kind { return ids.contains(id) }
                    return true
                }
                if available.count >= 4 {
                    self?.genres = available
                }
            }
        }
    }

    private static var storefront: String {
        let region = AppleMusicChartsModel.shared.homeRegion
        return region.isGlobal ? "us" : region.storefront
    }

    private static func storefrontGenreIDs() async -> Set<String>? {
        guard let json = await get("/v1/catalog/\(storefront)/genres?limit=100"),
              let data = json["data"] as? [[String: Any]] else { return nil }
        return Set(data.compactMap { $0["id"] as? String })
    }

    // MARK: Песни станции

    private static func loadSongs(for station: RadioStation) async -> [AppleSong] {
        switch station.kind {
        case .genre(let id):
            return await genreSongs(id)
        case .mood(let term), .playlists(let term):
            return await moodSongs(term)
        case .regional(let genre, let front, let term):
            // Чарт жанра в витрине страны + редакционные плейлисты, без повторов
            var songs = await genreSongs(genre, storefronts: [front])
            var seen = Set(songs.map { $0.id })
            for song in await moodSongs(term) where seen.insert(song.id).inserted {
                songs.append(song)
            }
            return songs
        case .storefrontPlaylists(let front, let term, let names):
            // Чарт жанра витрины (если такой жанр в ней есть) + её плейлисты по запросу, без повторов
            var songs: [AppleSong] = []
            var seen = Set<String>()
            if let genreID = await genreID(named: names, storefront: front) {
                for song in await genreSongs(genreID, storefronts: [front]) where seen.insert(song.id).inserted {
                    songs.append(song)
                }
            }
            for song in await playlistSongs(term, storefront: front) where seen.insert(song.id).inserted {
                songs.append(song)
            }
            return songs
        }
    }

    /// Жанр витрины по названию (`шансон` → id жанра), если такой есть среди её жанров
    private static func genreID(named names: [String], storefront front: String) async -> String? {
        guard let json = await get("/v1/catalog/\(front)/genres?limit=100"),
              let data = json["data"] as? [[String: Any]] else { return nil }
        for item in data {
            guard let id = item["id"] as? String,
                  let name = (item["attributes"] as? [String: Any])?["name"] as? String else { continue }
            let lowered = name.lowercased()
            if names.contains(where: { lowered.contains($0) }) { return id }
        }
        return nil
    }

    /// Плейлисты по запросу в заданной витрине (редакционные Apple — первыми), до 100 песен из каждого из трёх
    private static func playlistSongs(_ term: String, storefront front: String) async -> [AppleSong] {
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let json = await get("/v1/catalog/\(front)/search?term=\(encoded)&types=playlists&limit=10"),
              let results = json["results"] as? [String: Any],
              let found = (results["playlists"] as? [String: Any])?["data"] as? [[String: Any]] else { return [] }
        let curated: ([String: Any]) -> Bool = { item in
            let curator = (item["attributes"] as? [String: Any])?["curatorName"] as? String ?? ""
            return curator.localizedCaseInsensitiveContains("Apple Music")
        }
        let editorial = found.filter(curated)
        let ids = (editorial.isEmpty ? found : editorial).compactMap { $0["id"] as? String }.prefix(3)
        var songs: [AppleSong] = []
        var seen = Set<String>()
        for id in ids {
            guard let tracks = await get("/v1/catalog/\(front)/playlists/\(id)/tracks?limit=100"),
                  let data = tracks["data"] as? [[String: Any]] else { continue }
            for song in parse(data) where seen.insert(song.id).inserted {
                songs.append(song)
            }
        }
        return songs
    }

    /// Жанровые чарты: по умолчанию страна пользователя + США для разнообразия
    private static func genreSongs(_ genreID: String, storefronts custom: [String]? = nil) async -> [AppleSong] {
        var songs: [AppleSong] = []
        var seen = Set<String>()
        let storefronts = custom ?? (storefront == "us" ? ["us"] : [storefront, "us"])
        for front in storefronts {
            var path: String? = "/v1/catalog/\(front)/charts?types=songs&genre=\(genreID)&limit=50"
            for _ in 0..<2 {
                guard let current = path, let json = await get(current),
                      let results = json["results"] as? [String: Any],
                      let charts = results["songs"] as? [[String: Any]],
                      let chart = charts.first else { break }
                for song in parse(chart["data"] as? [[String: Any]] ?? []) where seen.insert(song.id).inserted {
                    songs.append(song)
                }
                path = chart["next"] as? String
            }
        }
        return songs
    }

    /// Настроение: несколько плейлистов Apple Music по запросу
    private static func moodSongs(_ term: String) async -> [AppleSong] {
        guard let results = try? await AppleCatalog.search(term, limit: 10) else { return [] }
        let editorial = results.playlists.filter { $0.curator.localizedCaseInsensitiveContains("Apple Music") }
        let playlists = Array((editorial.isEmpty ? results.playlists : editorial).prefix(3))
        var songs: [AppleSong] = []
        var seen = Set<String>()
        for playlist in playlists {
            guard let detail = try? await AppleCatalog.playlist(id: playlist.id) else { continue }
            for song in detail.songs.prefix(100) where seen.insert(song.id).inserted {
                songs.append(song)
            }
        }
        return songs
    }

    private static func get(_ path: String) async -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path),
              let response = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response() else { return nil }
        return try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]
    }

    private static func parse(_ items: [[String: Any]]) -> [AppleSong] {
        items.compactMap { item in
            guard (item["type"] as? String) == "songs",
                  let id = item["id"] as? String,
                  let attributes = item["attributes"] as? [String: Any],
                  let title = attributes["name"] as? String,
                  let artist = attributes["artistName"] as? String else { return nil }
            let artwork = attributes["artwork"] as? [String: Any]
            return AppleSong(
                id: id,
                title: title,
                artist: artist,
                album: attributes["albumName"] as? String,
                durationSeconds: (attributes["durationInMillis"] as? Int ?? 0) / 1000,
                artworkTemplate: artwork?["url"] as? String,
                isExplicit: (attributes["contentRating"] as? String) == "explicit"
            )
        }
    }
}
