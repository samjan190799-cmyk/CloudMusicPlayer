import Foundation
import MusicKit
import SwiftUI

/// Радиостанция: бесконечный поток песен по жанру или настроению.
/// Песни — из плейлистов YouTube по запросам станции, подписи и обложки — из Apple Music.
struct RadioStation: Identifiable, Hashable {
    enum Kind: Hashable {
        /// Жанр Apple Music (id жанра для чартов — запасного источника песен)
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

    /// Запросы для поиска плейлистов YouTube — из них станция берёт песни. Кончились плейлисты первого — идём по второму
    var youTubeQueries: [String] {
        Self.queries[id] ?? [title + " хиты", title + " песни"]
    }

    private static let queries: [String: [String]] = [
        "rrupop": ["русская поп музыка хиты", "русские хиты новинки", "русские поп песни клипы"],
        "rrurap": ["русский рэп хиты", "русский рэп новинки", "русский хип хоп лучшее"],
        "schanson": ["шансон песни клипы", "михаил круг песни", "русский шансон лучшие песни клип"],
        "g18": ["hip hop hits", "rap hits", "hip hop classics"],
        "g14": ["pop hits", "top pop songs", "pop classics"],
        "g21": ["rock hits", "classic rock songs", "modern rock songs"],
        "g7": ["electronic music hits", "edm hits", "electronic music songs"],
        "g17": ["dance hits", "dance pop songs", "eurodance hits"],
        "ptechhouse": ["tech house hits", "tech house tracks", "tech house songs"],
        "ptechno": ["peak time techno tracks", "melodic techno tracks", "techno classics detroit berlin"],
        "g15": ["r&b hits", "rnb songs", "90s r&b hits"],
        "g20": ["alternative rock hits", "indie rock songs", "alternative songs"],
        "g1153": ["metal hits", "heavy metal songs", "metal songs"],
        "g11": ["jazz classics", "vocal jazz songs", "smooth jazz songs"],
        "g5": ["classical music best", "famous classical music pieces", "classical piano pieces"],
        "g24": ["reggae hits", "reggae classics songs", "modern reggae songs"],
        "g12": ["latin hits", "reggaeton hits", "latin pop songs"],
        "g51": ["kpop hits", "kpop songs", "kpop mv playlist"],
        "g16": ["movie soundtracks", "best movie songs", "film score themes"],
        "mchill": ["chill music", "chill songs", "indie chill songs"],
        "mworkout": ["energetic songs", "workout songs", "feel good songs"],
        "mgym": ["gym music", "gym songs", "gym motivation songs"],
        "mparty": ["best party songs of all time", "club party hits 2000s 2010s", "summer party hits"],
        "mfocus": ["chill lofi hip hop tracks", "deep focus songs", "instrumental songs for studying"],
        "mdrive": ["road trip songs", "driving songs", "car music songs"],
        "mlove": ["love songs", "romantic songs", "best love songs"],
        "msad": ["sad songs", "heartbreak songs", "emotional songs"],
        "msleep": ["calm songs to fall asleep to", "yiruma einaudi piano songs", "soft acoustic songs calm"]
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

    /// Настроения; запрос — для запасных плейлистов Apple Music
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

/// Радио по жанру и настроению: запускает станцию, а та сама подбирает песни и подстраивается под ♥ и 👎
/// (`RadioSession` — откуда песни, `RadioMix` — какая следующая)
final class RadioPlayer: ObservableObject, EndlessSource {
    static let shared = RadioPlayer()

    @Published private(set) var activeStation: RadioStation? = nil
    @Published private(set) var loadingStationID: String? = nil
    /// Жанры, для которых в стране пользователя есть чарт (сначала — все известные)
    @Published private(set) var genres: [RadioStation] = RadioStation.genres.filter { ContentFilter.allows($0) }

    /// Играющая станция и та, что ещё загружается
    private(set) var session: RadioSession? = nil
    private var starting: RadioSession? = nil
    private var genresLoaded = false

    /// Станция сейчас играет (а не просто была запущена раньше)
    func isPlaying(_ station: RadioStation) -> Bool {
        activeStation?.id == station.id && AppleSongPlayback.shared.isPlaying(context: station.context)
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
        guard loadingStationID != station.id else { return }
        loadingStationID = station.id
        HapticManager.shared.triggerImpact(style: .medium)
        starting?.close()
        let session = RadioSession(station: station)
        starting = session
        let queueNumber = AudioPlayerManager.shared.queueNumber
        Task { @MainActor [weak self] in
            let first = await session.begin()
            // Пока станция загружалась, выбрали другую
            guard let self = self, self.starting === session else { return }
            self.starting = nil
            self.loadingStationID = nil
            // …или включили песню из другого места
            guard AudioPlayerManager.shared.queueNumber == queueNumber else { return }
            guard !first.isEmpty else {
                let message = session.hadSongs
                    ? "В «\(station.title)» не нашлось подходящих песен — фильтр в Настройках → Фильтр песен"
                    : "Радио «\(station.title)» сейчас недоступно"
                AppRouter.shared.showToast(message, icon: "exclamationmark.triangle.fill")
                return
            }
            let previous = (session: self.session, station: self.activeStation)
            self.session = session
            self.activeStation = station
            AudioPlayerManager.shared.isShuffleEnabled = false
            AppleSongPlayback.shared.playFirstAvailable(first, context: station.context) { isStarted in
                if isStarted {
                    AppRouter.shared.showToast("Радио «\(station.title)»", icon: "dot.radiowaves.left.and.right")
                } else if self.session === session {
                    // Звука не нашлось — прежняя станция, если она играет, продолжает
                    self.session = previous.session
                    self.activeStation = previous.station
                }
            }
        }
    }

    // MARK: Пока играет

    func addSongs() {
        session?.work()
    }

    func songStarted(_ song: AppleSong) {
        session?.songStarted(song)
    }

    func favoriteChanged(_ song: AppleSong, trackID: String, isFavorite: Bool) {
        guard isFavorite else {
            session?.songUnliked(song, videoID: trackID)
            return
        }
        guard session?.songLiked(song, videoID: trackID) == true else { return }
        // Кнопка ♥ показывает своё сообщение — это следом, вместо него
        DispatchQueue.main.async {
            AppRouter.shared.showToast("В избранном — дальше будет больше похожего", icon: "heart.fill")
        }
    }

    func tasteChanged() {
        session?.replan()
    }

    /// Песне станции поставили 👎 (`Dislikes`). Возвращает, как это отменить; nil — радио не играет или песня не его
    func songDisliked(_ track: PlayerTrack) -> (() -> Void)? {
        guard let station = activeStation, let session = session, isPlaying(station),
              let song = AppleSongPlayback.shared.playingSong(forTrackID: track.id) else { return nil }
        return session.songDisliked(song, videoID: track.id)
    }

    func restore(context: String, upcoming: [AppleSong]) {
        guard let station = (RadioStation.genres + RadioStation.moods).first(where: { $0.context == context }) else { return }
        let session = RadioSession(station: station)
        self.session = session
        activeStation = station
        session.resume(upcoming: upcoming)
    }

    /// Забыть, что звучало и нравилось на станции. Если она играет — продолжит с чистого листа
    func forget(_ stationID: String) {
        if session?.station.id == stationID { session?.forget() }
        RadioMemoryStore.shared.forget(stationID)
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

    // MARK: Песни из Apple Music (если YouTube ничего не дал)

    fileprivate static func appleSongs(for station: RadioStation) async -> [AppleSong] {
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
                isExplicit: (attributes["contentRating"] as? String) == "explicit",
                genres: attributes["genreNames"] as? [String]
            )
        }
    }
}

extension RadioStation {
    /// Запасной путь: жанровые чарты и плейлисты Apple Music
    func appleSongs() async -> [AppleSong] {
        await RadioPlayer.appleSongs(for: self)
    }
}
