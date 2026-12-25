import Foundation
import MusicKit

// MARK: - Элементы каталога Apple Music

struct AppleAlbumItem: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let artworkTemplate: String?
    let year: Int?
    let isSingle: Bool

    func artworkURL(size: Int) -> URL? {
        AppleSong(id: id, title: title, artist: artist, album: nil, durationSeconds: 0, artworkTemplate: artworkTemplate)
            .artworkURL(size: size)
    }

    var artworkKey: ArtworkKey {
        ArtworkKey(id: "am-album:" + id, title: title, localCoverURL: nil, youTubeID: nil, remoteURL: artworkURL(size: 600))
    }

    /// «Альбом · 2018» / «Сингл · 2024»
    var subtitle: String {
        var parts = [isSingle ? "Сингл" : "Альбом"]
        if let year = year { parts.append(String(year)) }
        return parts.joined(separator: " · ")
    }

    init(id: String, title: String, artist: String, artworkTemplate: String?, year: Int?, isSingle: Bool) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artworkTemplate = artworkTemplate
        self.year = year
        self.isSingle = isSingle
    }

    init(_ album: Album) {
        self.init(
            id: album.id.rawValue,
            title: album.title,
            artist: album.artistName,
            artworkTemplate: AppleSong.template(album.artwork),
            year: album.releaseDate.map { Calendar.current.component(.year, from: $0) },
            isSingle: album.isSingle ?? false
        )
    }
}

struct AppleArtistItem: Identifiable, Hashable {
    let id: String
    let name: String
    let artworkTemplate: String?

    func artworkURL(size: Int) -> URL? {
        AppleSong(id: id, title: name, artist: name, album: nil, durationSeconds: 0, artworkTemplate: artworkTemplate)
            .artworkURL(size: size)
    }

    var artworkKey: ArtworkKey {
        ArtworkKey(id: "am-artist:" + id, title: name, localCoverURL: nil, youTubeID: nil, remoteURL: artworkURL(size: 500))
    }

    init(id: String, name: String, artworkTemplate: String?) {
        self.id = id
        self.name = name
        self.artworkTemplate = artworkTemplate
    }

    init(_ artist: Artist) {
        self.init(id: artist.id.rawValue, name: artist.name, artworkTemplate: AppleSong.template(artist.artwork))
    }
}

struct ApplePlaylistItem: Identifiable, Hashable {
    let id: String
    let name: String
    let curator: String
    let artworkTemplate: String?

    func artworkURL(size: Int) -> URL? {
        AppleSong(id: id, title: name, artist: curator, album: nil, durationSeconds: 0, artworkTemplate: artworkTemplate)
            .artworkURL(size: size)
    }

    var artworkKey: ArtworkKey {
        ArtworkKey(id: "am-playlist:" + id, title: name, localCoverURL: nil, youTubeID: nil, remoteURL: artworkURL(size: 600))
    }

    init(id: String, name: String, curator: String, artworkTemplate: String?) {
        self.id = id
        self.name = name
        self.curator = curator
        self.artworkTemplate = artworkTemplate
    }

    init(_ playlist: MusicKit.Playlist) {
        self.init(
            id: playlist.id.rawValue,
            name: playlist.name,
            curator: playlist.curatorName ?? "Apple Music",
            artworkTemplate: AppleSong.template(playlist.artwork)
        )
    }
}

// MARK: - Страницы

struct AppleAlbumDetail {
    let item: AppleAlbumItem
    let songs: [AppleSong]
    let artistID: String?
    let genre: String?
    let releaseDate: Date?
    let recordLabel: String?
    let copyright: String?
    let notes: String?
}

struct AppleArtistDetail {
    let item: AppleArtistItem
    let topSongs: [AppleSong]
    let albums: [AppleAlbumItem]
    let singles: [AppleAlbumItem]
    /// Пришла вся дискография, а не первые альбомы
    let isComplete: Bool
}

/// Страница исполнителя. Её части приходят по очереди, и каждую показываем сразу
struct AppleArtistPage {
    var detail: AppleArtistDetail? = nil
    /// Все песни (со всех альбомов и синглов); пока их нет — популярные
    var allSongs: [AppleSong]? = nil
    /// Пришли все песни: дальше страницу загружать не надо
    var isComplete = false
    /// Похожие исполнители — в самом низу страницы
    var similar: [AppleArtistItem] = []
}

struct ApplePlaylistDetail {
    let item: ApplePlaylistItem
    let songs: [AppleSong]
    let notes: String?
}

struct AppleSearchResults {
    var songs: [AppleSong] = []
    var albums: [AppleAlbumItem] = []
    var artists: [AppleArtistItem] = []
    var playlists: [ApplePlaylistItem] = []

    var isEmpty: Bool {
        songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty
    }
}

// MARK: - Запросы

/// Страна Apple ID. Меняется раз в годы, поэтому берём известную с прошлого запуска, а не ждём сети перед каждым
/// запросом. Раз за запуск узнаём заново
enum AppleStorefront {
    static let key = "appleStorefrontCode"
    private static let lock = NSLock()
    private static var question: Task<String?, Never>? = nil

    /// Страна без ожидания, если она уже известна. nil — неизвестна, и Apple Music не ответил
    static func code() async -> String? {
        let asked = ask()
        if let known = UserDefaults.standard.string(forKey: key), !known.isEmpty { return known }
        return await asked.value
    }

    /// Страна сейчас. nil — Apple Music не ответил
    static func current() async -> String? {
        await ask().value
    }

    /// Вопрос один на всех, кто ждёт ответа; не ответили — в следующий раз спросим снова
    private static func ask() -> Task<String?, Never> {
        lock.withLock {
            if let question = question { return question }
            let started = Task<String?, Never> {
                guard let code = try? await MusicDataRequest.currentCountryCode, !code.isEmpty else {
                    lock.withLock { question = nil }
                    return nil
                }
                UserDefaults.standard.set(code.lowercased(), forKey: key)
                return code.lowercased()
            }
            question = started
            return started
        }
    }
}

/// Каталог Apple Music: поиск и страницы. Звук песен — из YouTube (`AppleSongPlayback`).
enum AppleCatalog {
    static let recentAlbums = RecentPages<AppleAlbumDetail>()
    static let recentArtists = RecentPages<AppleArtistPage>()
    static let recentPlaylists = RecentPages<ApplePlaylistDetail>()

    static var isAvailable: Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    static func search(_ term: String, limit: Int = 25) async throws -> AppleSearchResults {
        var request = MusicCatalogSearchRequest(
            term: term,
            types: [Song.self, Album.self, Artist.self, MusicKit.Playlist.self]
        )
        request.limit = limit
        let response = try await request.response()
        return AppleSearchResults(
            songs: response.songs.map(AppleSong.init),
            albums: response.albums.map(AppleAlbumItem.init),
            artists: response.artists.map(AppleArtistItem.init),
            playlists: response.playlists.map(ApplePlaylistItem.init)
        )
    }

    static func song(id: String) async throws -> AppleSong? {
        let request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
        return try await request.response().items.first.map { AppleSong($0) }
    }

    static func album(id: String) async throws -> AppleAlbumDetail? {
        var request = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(id))
        // Песни и исполнитель — тем же запросом: раньше за ними шёл второй
        request.properties = [.tracks, .artists]
        guard var album = try await request.response().items.first else { return nil }
        if album.tracks == nil { album = try await album.with([.tracks, .artists]) }
        var songs: [AppleSong] = []
        if let tracks = album.tracks {
            songs = try await allSongs(from: tracks, limit: 300)
        }
        let notes = album.editorialNotes?.standard ?? album.editorialNotes?.short
        return AppleAlbumDetail(
            item: AppleAlbumItem(album),
            songs: songs,
            artistID: album.artists?.first?.id.rawValue,
            genre: album.genreNames.first { $0 != "Music" && $0 != "Музыка" } ?? album.genreNames.first,
            releaseDate: album.releaseDate,
            recordLabel: album.recordLabelName,
            copyright: album.copyright,
            notes: notes.map(cleanNotes)
        )
    }

    /// Исполнитель со всей дискографией. Популярные песни и первые альбомы приходят первым же ответом —
    /// `onFirst` получает их сразу, не дожидаясь остальных альбомов
    static func artist(id: String, onFirst: (AppleArtistDetail) async -> Void = { _ in }) async throws -> AppleArtistDetail? {
        var request = MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: MusicItemID(id))
        request.properties = [.topSongs, .albums]
        guard var artist = try await request.response().items.first else { return nil }
        if artist.albums == nil { artist = try await artist.with([.topSongs, .albums]) }

        let topSongs = artist.topSongs.map { $0.map(AppleSong.init) } ?? []
        var albums: [AppleAlbumItem] = []
        func detail(isComplete: Bool) -> AppleArtistDetail {
            let items = albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
            return AppleArtistDetail(
                item: AppleArtistItem(artist),
                topSongs: topSongs,
                albums: items.filter { !$0.isSingle },
                singles: items.filter { $0.isSingle },
                isComplete: isComplete
            )
        }
        if var batch = artist.albums {
            albums += batch.map(AppleAlbumItem.init)
            if batch.hasNextBatch { await onFirst(detail(isComplete: false)) }
            // Вся дискография: первым ответом приходят 25 релизов, дальше берём по 100
            var pages = 0
            while batch.hasNextBatch, pages < 3 {
                let last = batch
                guard let next = try await twice({ try await last.nextBatch(limit: 100) }) else { break }
                albums += next.map(AppleAlbumItem.init)
                batch = next
                pages += 1
            }
        }
        return detail(isComplete: true)
    }

    /// Один сбой — не повод остаться без страницы: спрашиваем ещё раз
    private static func twice<Answer>(_ request: () async throws -> Answer) async throws -> Answer {
        if let answer = try? await request() { return answer }
        try await Task.sleep(nanoseconds: 500_000_000)
        return try await request()
    }

    /// Похожие исполнители (блок «Похожие артисты» на странице исполнителя в Apple Music)
    static func similarArtists(of artistID: String) async -> [AppleArtistItem] {
        let front = await AppleStorefront.code() ?? "us"
        guard let url = URL(string: "https://api.music.apple.com/v1/catalog/\(front)/artists/\(artistID)?views=similar-artists"),
              let response = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response(),
              let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any] else { return [] }
        let views = ((json["data"] as? [[String: Any]])?.first?["views"] as? [String: Any]) ?? [:]
        let items = (views["similar-artists"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        var seen = Set<String>([artistID])
        var result: [AppleArtistItem] = []
        for item in items {
            guard let id = item["id"] as? String,
                  let attributes = item["attributes"] as? [String: Any],
                  let name = attributes["name"] as? String,
                  seen.insert(id).inserted else { continue }
            // Ссылка на обложку уже с «{w}x{h}» вместо размеров
            let template = (attributes["artwork"] as? [String: Any])?["url"] as? String
            result.append(AppleArtistItem(id: id, name: name, artworkTemplate: template))
        }
        return Array(result.prefix(15))
    }

    /// Все песни исполнителя: треки всех его альбомов и синглов (Apple Music API не отдаёт «все песни» одним списком).
    /// Сначала популярные (в порядке Apple), дальше — альбомы от новых к старым; одна и та же песня
    /// с сингла и с альбома — один раз. `isComplete == false` — на часть запросов Apple Music не ответил
    static func allSongs(of detail: AppleArtistDetail) async -> (songs: [AppleSong], isComplete: Bool) {
        let releases = detail.albums + detail.singles
        guard !releases.isEmpty else { return (detail.topSongs, true) }
        let front = await AppleStorefront.code() ?? "us"

        // По 20 релизов в запросе, вместе с треками
        var tracksByAlbum: [String: [AppleSong]] = [:]
        var isComplete = true
        let chunks = stride(from: 0, to: releases.count, by: 20).map { Array(releases[$0..<min($0 + 20, releases.count)]) }
        await withTaskGroup(of: [String: [AppleSong]]?.self) { group in
            for chunk in chunks {
                group.addTask { await albumTracks(ids: chunk.map { $0.id }, storefront: front) }
            }
            for await part in group {
                if let part = part { tracksByAlbum.merge(part) { first, _ in first } } else { isComplete = false }
            }
        }

        var result: [AppleSong] = []
        var seenIDs = Set<String>()
        var seenTitles: [String: [Int]] = [:]
        func add(_ song: AppleSong) {
            guard seenIDs.insert(song.id).inserted else { return }
            let key = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(song.title))
            // Та же песня (название и длина ±3 с) уже есть — с другого релиза
            if let lengths = seenTitles[key], lengths.contains(where: { abs($0 - song.durationSeconds) <= 3 }) { return }
            seenTitles[key, default: []].append(song.durationSeconds)
            result.append(song)
        }
        detail.topSongs.forEach(add)
        // Альбомы раньше синглов: у песни с альбома правильная обложка и место в дискографии
        for release in detail.albums + detail.singles {
            tracksByAlbum[release.id]?.forEach(add)
        }
        return (result, isComplete)
    }

    /// Треки нескольких релизов одним запросом Apple Music API. nil — не ответил
    private static func albumTracks(ids: [String], storefront: String) async -> [String: [AppleSong]]? {
        let joined = ids.joined(separator: ",")
        guard let url = URL(string: "https://api.music.apple.com/v1/catalog/\(storefront)/albums?ids=\(joined)&include=tracks") else { return nil }
        var answer = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        if answer == nil {
            // Сбой на одном запросе — это сразу двадцать релизов: спрашиваем ещё раз
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            answer = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        }
        guard let response = answer,
              let json = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let albums = json["data"] as? [[String: Any]] else { return nil }
        var result: [String: [AppleSong]] = [:]
        for album in albums {
            guard let id = album["id"] as? String else { continue }
            let albumName = (album["attributes"] as? [String: Any])?["name"] as? String
            let tracks = ((album["relationships"] as? [String: Any])?["tracks"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
            result[id] = tracks.compactMap { item -> AppleSong? in
                guard (item["type"] as? String) == "songs",
                      let songID = item["id"] as? String,
                      let attributes = item["attributes"] as? [String: Any],
                      let title = attributes["name"] as? String,
                      let artist = attributes["artistName"] as? String else { return nil }
                let artwork = attributes["artwork"] as? [String: Any]
                var song = AppleSong(
                    id: songID,
                    title: title,
                    artist: artist,
                    album: attributes["albumName"] as? String ?? albumName,
                    durationSeconds: (attributes["durationInMillis"] as? Int ?? 0) / 1000,
                    artworkTemplate: artwork?["url"] as? String
                )
                song.trackNumber = attributes["trackNumber"] as? Int
                song.isExplicit = (attributes["contentRating"] as? String) == "explicit"
                return song
            }
        }
        return result
    }

    static func playlist(id: String) async throws -> ApplePlaylistDetail? {
        var request = MusicCatalogResourceRequest<MusicKit.Playlist>(matching: \.id, equalTo: MusicItemID(id))
        request.properties = [.tracks]
        guard var playlist = try await request.response().items.first else { return nil }
        if playlist.tracks == nil { playlist = try await playlist.with([.tracks]) }
        var songs: [AppleSong] = []
        if let tracks = playlist.tracks {
            songs = try await allSongs(from: tracks, limit: 300)
        }
        return ApplePlaylistDetail(
            item: ApplePlaylistItem(playlist),
            songs: songs,
            notes: playlist.standardDescription.map(cleanNotes)
        )
    }

    /// Песни из треков (клипы пропускаем) со всеми страницами до `limit`
    private static func allSongs(from tracks: MusicItemCollection<Track>, limit: Int) async throws -> [AppleSong] {
        var songs: [AppleSong] = []
        var batch = tracks
        func append(_ collection: MusicItemCollection<Track>) {
            for track in collection {
                if case .song(let song) = track {
                    songs.append(AppleSong(song))
                }
            }
        }
        append(batch)
        // Плейлист приходит по 100 песен, следующую порцию просим побольше
        while songs.count < limit, batch.hasNextBatch {
            let last = batch
            guard let next = try await twice({ try await last.nextBatch(limit: 300) }) else { break }
            append(next)
            batch = next
        }
        return songs
    }

    /// Описание Apple Music иногда приходит с HTML-разметкой
    static func cleanNotes(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<br />", with: "\n").replacingOccurrences(of: "<br>", with: "\n")
        while let open = result.range(of: "<"), let close = result.range(of: ">", range: open.upperBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
