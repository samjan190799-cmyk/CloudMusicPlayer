import Foundation

/// Всё, что бывает общим, — как оно лежит в приложении. Это снимок: списки меняются на главном потоке,
/// а сравнивать и объединять тысячи песен лучше не на нём
struct OwnLibrary {
    /// Вместе с избранным
    var playlists: [Playlist] = []
    var marks: [Dislikes.Mark] = []
    var artists: [FollowedArtist] = []
    var albums: [SavedCollection] = []
    var facts: [MusicMemory.Fact] = []
    var history: [HistoryEntry] = []
    var stations: [LiveStation] = []
    var heard: [LivePlayedSong] = []
    var extras: [String: String] = [:]

    /// Скачанное и свои файлы
    var files: [LocalTrack] = []
    /// Файлы ещё не перечитаны после запуска: показываем то же, что и в прошлый раз, а не «всё удалено»
    var areFilesReady = true
    var isMusicReady = true
    /// Песня Apple Music → ролик, которым она звучит
    var pairs: [String: YouTubeTrack] = [:]

    @MainActor
    static func current() -> OwnLibrary {
        let scanner = DeviceMediaScanner.shared
        return OwnLibrary(
            playlists: PlaylistManager.shared.playlists,
            marks: Dislikes.shared.marks,
            artists: ArtistFollows.shared.artists,
            albums: SavedAlbumsManager.shared.collections,
            facts: MusicMemory.shared.facts,
            history: ListeningHistory.shared.entries,
            stations: LiveRadio.shared.favoriteStations,
            heard: LiveRadio.shared.playedSongs,
            extras: SharedExtras.current(),
            files: DownloadManager.shared.localTracks + scanner.importedTracks + scanner.filesAppTracks + scanner.deviceTracks,
            areFilesReady: areFilesReady,
            isMusicReady: scanner.hasScannedMusic,
            pairs: AppleSongPlayback.shared.resolved
        )
    }

    static var areFilesReady: Bool { DownloadManager.shared.isLibraryLoaded && DeviceMediaScanner.shared.hasScannedFiles }

    var favorites: [PlaylistTrack] {
        playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []
    }

    // MARK: Своё → общее

    /// Каким это устройство видят остальные, кроме скачанного. `dates` — когда поставили ♥, если это уже известно серверу
    func shown(dates: [String: Int]) -> ShownLibrary {
        let speller = Speller(pairs: pairs)
        let rows = Rows()
        // Избранное в приложении — от старых к новым, а общее — наоборот
        let hearts = Array(favorites.reversed())
        let ages = Self.ages(hearts, known: dates)
        var shown = ShownLibrary()
        shown.favorites = rows(hearts, key: { $0.id }, item: { speller.song($0, at: ages[$0.id]) })
        shown.dislikes = rows(marks.reversed(), key: { $0.id.isEmpty ? $0.title : $0.id }, item: speller.song)
        shown.playlists = rows(playlists.filter { $0.id != PlaylistManager.favoritesUUID }, key: { $0.id.uuidString.lowercased() }) {
            SharedPlaylist(id: $0.id.uuidString.lowercased(), name: $0.name, at: $0.createdAt.milliseconds, songs: $0.tracks.compactMap { speller.song($0) })
        }
        shown.follows = rows(artists, key: { $0.id }) {
            SharedItem(id: $0.id, kind: "artist", title: $0.name, cover: $0.item.artworkURL(size: 600)?.absoluteString, at: $0.followedAt.milliseconds)
        }
        shown.albums = rows(albums, key: { $0.id }, item: speller.album)
        shown.notes = rows(facts.reversed(), key: { $0.text }) {
            SharedNote(text: $0.text, artist: $0.artist, song: $0.song, opinion: $0.opinion?.rawValue, at: $0.date.milliseconds)
        }
        shown.history = rows(history, key: { $0.id }) { speller.song($0.track, at: $0.lastPlayed.milliseconds, count: $0.playCount) }
        shown.stations = rows(stations, key: { $0.id }, item: { $0.shared }).map { $0.item }
        shown.heard = rows(heard, key: { $0.shared.key }, item: { $0.shared })
        shown.extras = extras
        return shown
    }

    /// Скачанное и свои файлы. `was` — какими их видели в прошлый раз
    func songs(after was: [ShownRow<SharedSong>]) -> [ShownRow<SharedSong>] {
        guard areFilesReady else { return was }
        let speller = Speller(pairs: pairs)
        let found = Rows()(MusicLibrary.allTracks(downloads: files, imported: [], files: [], device: []), key: { $0.id }, item: speller.song)
        return isMusicReady ? found : found + was.filter { $0.key.hasPrefix(DeviceMediaScanner.musicPrefix) }
    }

    /// Строки списка. Ключ у каждой свой: повторы — это одна и та же песня
    private struct Rows {
        func callAsFunction<Source, Item>(_ list: [Source], key: (Source) -> String, item: (Source) -> Item?) -> [ShownRow<Item>] {
            var seen = Set<String>()
            return list.compactMap { source in
                let key = key(source)
                guard let item = item(source), seen.insert(key).inserted else { return nil }
                return ShownRow(key: key, item: item)
            }
        }
    }

    /// Когда поставили ♥ (`songs` — от новых к старым). У старых записей даты нет, но порядок известен
    static func ages(_ songs: [PlaylistTrack], known: [String: Int], now: Int = Date().milliseconds) -> [String: Int] {
        var result: [String: Int] = [:]
        var limit = max(now, known.values.max() ?? 0)
        for song in songs {
            let date = known[song.id].flatMap { $0 > 0 ? $0 : nil } ?? song.addedAt?.milliseconds
            limit = min(date ?? (limit - 1), limit)
            result[song.id] = limit
        }
        return result
    }

    /// По нему видно, изменился ли раздел: незачем переписывать файлы и перерисовывать экран впустую
    func imprint(of part: LibraryPart) -> [String] {
        switch part {
        case .playlists: return playlists.flatMap { ["\($0.id)", $0.name, "\($0.tracks.count)"] + $0.tracks.map { $0.id } }
        case .dislikes: return marks.map { $0.id }
        case .follows: return artists.map { $0.id }
        case .albums: return albums.map { $0.id }
        case .notes: return facts.map { $0.text }
        case .history: return history.map { "\($0.id) \($0.playCount) \($0.lastPlayed.milliseconds)" }
        case .stations: return stations.flatMap { [$0.id, $0.name, $0.streamURL, $0.favicon ?? ""] }
        case .heard: return heard.map { $0.shared.key }
        }
    }
}

/// Записывает свои песни и альбомы так, чтобы их узнали на других устройствах
struct Speller {
    /// Ролик → номер песни в каталоге Apple. У сингла и альбома номера разные — берём всегда один и тот же
    private let apples: [String: String]
    private let pairs: [String: YouTubeTrack]

    init(pairs: [String: YouTubeTrack]) {
        self.pairs = pairs
        var apples: [String: String] = [:]
        for (id, track) in pairs where Self.isAppleID(id) {
            if let known = apples[track.id], (known.count, known) <= (id.count, id) { continue }
            apples[track.id] = id
        }
        self.apples = apples
    }

    static func isAppleID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 10 && id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func isVideoID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// Ролик, которым звучит песня, если она с YouTube
    static func video(of track: PlaylistTrack) -> String? {
        isYouTubeSource(track.sourceName) && isVideoID(track.id) ? track.id : nil
    }

    /// Можно ли узнать запись на другом устройстве. Эфир радио и свой файл без исполнителя («Track 01») остаются только здесь
    static func isShared(_ track: PlaylistTrack) -> Bool {
        !LiveRadio.isLive(track) && (video(of: track) != nil || Dislikes.key(track.display) != nil)
    }

    func song(_ track: PlaylistTrack, at: Int? = nil, count: Int? = nil) -> SharedSong? {
        guard Self.isShared(track) else { return nil }
        return song(track.display, video: Self.video(of: track), seconds: track.duration, at: at, count: count)
    }

    func song(_ track: LocalTrack) -> SharedSong? {
        let video = track.source == .youtube && Self.isVideoID(track.id) ? track.id : nil
        guard video != nil || Dislikes.key(track.display) != nil else { return nil }
        return song(track.display, video: video, seconds: track.duration, at: track.addedAt.milliseconds, count: nil)
    }

    func song(_ mark: Dislikes.Mark) -> SharedSong? {
        let video = mark.ids.filter { Self.isVideoID($0) }.min()
        let apple = mark.ids.filter { Self.isAppleID($0) }.min()
        guard video != nil || apple != nil || Dislikes.key(mark.display) != nil else { return nil }
        return SharedSong(title: mark.title, artist: Self.artist(mark.artist), video: video, apple: apple ?? video.flatMap { apples[$0] },
                          at: mark.date.milliseconds)
    }

    private func song(_ shown: TrackText.Display, video: String?, seconds: Double?, at: Int?, count: Int?) -> SharedSong? {
        guard !shown.title.isEmpty else { return nil }
        return SharedSong(
            title: shown.title, artist: Self.artist(shown.artist), video: video, apple: video.flatMap { apples[$0] },
            seconds: seconds.flatMap { $0 >= 1 && $0 < 86_400 ? Int($0.rounded()) : nil },
            cover: video.flatMap { KnownCovers.template(for: $0) }.flatMap { AppleCover.url($0, side: 600)?.absoluteString },
            file: video == nil ? true : nil, at: at, count: count
        )
    }

    private static func artist(_ name: String) -> String {
        TrackText.isPlaceholder(artist: name) ? "" : name
    }

    func album(_ collection: SavedCollection) -> SharedItem? {
        guard !collection.title.isEmpty else { return nil }
        let id = collection.appleID ?? collection.id
        // Альбом каталога Apple и плейлист YouTube Android откроет сам, остальное — только вместе с песнями
        let songs: [SharedSong]?
        if Self.isAppleID(id) || id.hasPrefix("VL") {
            songs = nil
        } else if let own = collection.appleSongs {
            songs = own.map { song in
                SharedSong(title: song.title, artist: song.artist, video: pairs[song.id]?.id, apple: Self.isAppleID(song.id) ? song.id : nil,
                           album: song.album, seconds: song.durationSeconds > 0 ? song.durationSeconds : nil,
                           cover: song.artworkURL(size: 600)?.absoluteString, explicit: song.isExplicit == true ? true : nil)
            }
        } else {
            songs = collection.tracks.compactMap { song($0) }
        }
        return SharedItem(
            id: id, kind: collection.kind == .playlist ? "playlist" : "album", title: collection.title, artist: collection.artist,
            cover: collection.coverURLString, year: collection.appleYear, count: collection.appleSongs?.count ?? collection.tracks.count,
            at: collection.savedAt.milliseconds, songs: songs
        )
    }
}

extension SharedSong {
    /// «исполнитель|название» — по нему узнаётся песня, у которой ролика ещё нет или он другой
    var name: String? { Dislikes.key(TrackText.Display(title: title, artist: artist)) }

    /// Песня для списков Apple Music в приложении: там звук ищется сам
    var appleSong: AppleSong {
        AppleSong(
            id: apple ?? (video == nil ? "name:" : "yt:") + key, title: title, artist: artist, album: album, durationSeconds: seconds ?? 0,
            artworkTemplate: Self.template(cover), isExplicit: explicit
        )
    }

    /// Чем она звучит, если это уже известно
    var track: YouTubeTrack? {
        video.map { id in
            YouTubeTrack(id: id, title: title, uploader: artist, duration: seconds ?? 0, thumbnailUrl: cover ?? "https://img.youtube.com/vi/\(id)/hqdefault.jpg")
        }
    }

    /// «…/600x600bb.jpg» → «…/{w}x{h}bb.jpg». Чужая картинка своего размера не меняет
    static func template(_ cover: String?) -> String? {
        cover.map { AppleCover.template($0)?.replacingOccurrences(of: "{s}x{s}", with: "{w}x{h}") ?? $0 }
    }
}

// MARK: - Общее → своё

/// Пришедшая медиатека глазами этого устройства. Свои песни остаются собой: у них есть файл, обложка и найденный звук
struct Arrival {
    /// Что поставить вместо своего
    private(set) var library: OwnLibrary
    /// Песни ♥ и плейлистов, у которых нет ролика: приложению их пока не показать
    private(set) var silent: [SharedSong] = []
    /// Исполнители и альбомы не из каталога Apple: их ещё нужно в нём найти
    private(set) var strangers: [SharedItem] = []
    /// Песня избранного → когда ей поставили ♥
    private(set) var dates: [String: Int] = [:]
    /// Чем звучат песни каталога Apple: звук уже нашли на другом устройстве, и ♥ горит у них во всех списках
    private(set) var pairs: [String: YouTubeTrack] = [:]

    private let was: OwnLibrary
    /// Все свои песни: по номеру ролика или файла и по названию
    private var book: [String: PlaylistTrack] = [:]
    private var named: [String: PlaylistTrack] = [:]
    private var heard = Set<String>()

    init(_ shared: SharedLibrary, over was: OwnLibrary) {
        self.was = was
        library = was
        for track in was.playlists.flatMap({ $0.tracks }) + was.history.map({ $0.track }) + was.files.map({ $0.toPlayerTrack().toPlaylistTrack() })
        where !LiveRadio.isLive(track) {
            if book[track.id] == nil { book[track.id] = track }
            if let name = Dislikes.key(track.display), named[name] == nil { named[name] = track }
        }
        library.playlists = playlists(shared)
        for song in (shared.favorites + shared.playlists.flatMap { $0.songs }).prefix(1500) {
            guard let apple = song.apple, let track = song.track, was.pairs[apple] == nil, pairs[apple] == nil else { continue }
            pairs[apple] = track
        }
        library.pairs.merge(pairs) { own, _ in own }
        library.marks = marks(shared.dislikes)
        library.history = history(shared.history)
        library.artists = artists(shared.follows)
        library.albums = albums(shared.albums)
        library.facts = facts(shared.notes)
        if let list = shared.stations { library.stations = stations(list) }
        if let songs = shared.heard { library.heard = heard(songs) }
    }

    /// Сначала — точные совпадения, потом — по названию: своя песня не должна достаться чужой строке
    private func place(_ songs: [SharedSong], among own: [PlaylistTrack]) -> [(song: SharedSong, track: PlaylistTrack?)] {
        var free = Dictionary(own.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func take(_ id: String?) -> PlaylistTrack? { id.flatMap { free.removeValue(forKey: $0) } }
        var found = songs.map { take($0.video) ?? take($0.apple.flatMap { was.pairs[$0]?.id }) }
        var left: [String: PlaylistTrack] = [:]
        for track in own where free[track.id] != nil {
            if let name = Dislikes.key(track.display), left[name] == nil { left[name] = track }
        }
        var taken = Set(found.compactMap { $0?.id })
        return songs.indices.compactMap { index in
            if found[index] == nil {
                found[index] = songs[index].name.flatMap { left.removeValue(forKey: $0) } ?? open(songs[index])
                // Эта песня в списке уже есть
                if let track = found[index], !taken.insert(track.id).inserted { return nil }
            }
            return (songs[index], found[index])
        }
    }

    /// nil — звук ещё не нашли ни на одном устройстве
    private func open(_ song: SharedSong) -> PlaylistTrack? {
        var track: PlaylistTrack
        if let id = song.video ?? song.apple.flatMap({ was.pairs[$0]?.id }) {
            track = book[id] ?? PlaylistTrack(
                id: id, title: song.title, artist: song.artist.isEmpty ? TrackText.unknownArtist : song.artist, sourceName: "YouTube Music",
                localRelativePath: nil, remoteURLString: nil, googleFileId: nil, duration: song.seconds.map(Double.init)
            )
        } else if let own = song.name.flatMap({ named[$0] }) {
            track = own
        } else {
            return nil
        }
        track.addedAt = song.at.map(Date.init(milliseconds:))
        return track
    }

    /// Песни, которые есть чем сыграть. Остальные — в `silent`
    private mutating func sounding(_ songs: [(song: SharedSong, track: PlaylistTrack?)]) -> [PlaylistTrack] {
        songs.compactMap { song, track in
            if track == nil, heard.insert(song.key).inserted { silent.append(song) }
            return track
        }
    }

    private mutating func playlists(_ shared: SharedLibrary) -> [Playlist] {
        var lists = Dictionary(shared.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [Playlist] = []
        // Свои — на прежних местах, новые — в конце, как и созданные здесь
        for var playlist in was.playlists {
            if playlist.id == PlaylistManager.favoritesUUID {
                let hearts = place(shared.favorites, among: playlist.tracks)
                for case let (song, track?) in hearts { dates[track.id] = song.at }
                playlist.tracks = withLocal(sounding(hearts).reversed(), from: playlist.tracks)
            } else if let list = lists.removeValue(forKey: playlist.id.uuidString.lowercased()) {
                playlist.name = list.name
                playlist.tracks = withLocal(sounding(place(list.songs, among: playlist.tracks)), from: playlist.tracks)
            } else {
                continue
            }
            result.append(playlist)
        }
        for list in shared.playlists.reversed() {
            guard lists[list.id] != nil, let id = UUID(uuidString: list.id) else { continue }
            result.append(Playlist(id: id, name: list.name, tracks: sounding(place(list.songs, among: [])), createdAt: Date(milliseconds: list.at)))
        }
        return result
    }

    /// Чего на других устройствах не узнать (эфир радио, файл без исполнителя), остаётся на месте — после той же песни
    private func withLocal(_ tracks: [PlaylistTrack], from old: [PlaylistTrack]) -> [PlaylistTrack] {
        let ids = Set(tracks.map { $0.id })
        var followers: [String: [PlaylistTrack]] = [:]
        var last = ""
        for track in old {
            if ids.contains(track.id) {
                last = track.id
            } else if !Speller.isShared(track) {
                followers[last, default: []].append(track)
            }
        }
        guard !followers.isEmpty else { return tracks }
        return (followers[""] ?? []) + tracks.flatMap { [$0] + (followers[$0.id] ?? []) }
    }

    private func marks(_ songs: [SharedSong]) -> [Dislikes.Mark] {
        var byID: [String: Int] = [:]
        var byName: [String: Int] = [:]
        for (index, mark) in was.marks.enumerated() {
            for id in mark.ids { byID[id] = index }
            for key in mark.keys { byName[key] = index }
        }
        var taken = Set<Int>()
        let shared = songs.compactMap { song -> Dislikes.Mark? in
            guard let index = song.video.flatMap({ byID[$0] }) ?? song.apple.flatMap({ byID[$0] }) ?? song.name.flatMap({ byName[$0] }) else {
                return Dislikes.mark(title: song.title, artist: song.artist, ids: [song.video, song.apple].compactMap { $0 },
                                     date: Date(milliseconds: song.at ?? 0))
            }
            return taken.insert(index).inserted ? was.marks[index] : nil
        }
        let speller = Speller(pairs: [:])
        return was.marks.filter { speller.song($0) == nil } + shared.reversed()
    }

    private func history(_ songs: [SharedSong]) -> [HistoryEntry] {
        let old = Dictionary(was.history.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shared = place(songs, among: was.history.map { $0.track }).compactMap { song, track -> HistoryEntry? in
            guard let track = track else { return nil }
            return HistoryEntry(track: track, lastPlayed: Date(milliseconds: song.at ?? 0), playCount: song.count ?? 1, firstPlayed: old[track.id]?.firstPlayed)
        }
        let local = was.history.filter { !Speller.isShared($0.track) }
        guard !local.isEmpty else { return shared }
        return (shared + local).sorted { $0.lastPlayed > $1.lastPlayed }
    }

    private mutating func artists(_ items: [SharedItem]) -> [FollowedArtist] {
        let byID = Dictionary(was.artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byName = Dictionary(was.artists.map { (Dislikes.artistKey($0.name), $0) }, uniquingKeysWith: { first, _ in first })
        var taken = Set<String>()
        // Каналы YouTube iPhone не показывает: на них подписаны на Android, там они и останутся
        return items.reversed().compactMap { item -> FollowedArtist? in
            guard item.kind == "artist" else { return nil }
            var artist = byID[item.id] ?? byName[Dislikes.artistKey(item.title)]
            if artist == nil {
                guard Speller.isAppleID(item.id) else {
                    strangers.append(item)
                    return nil
                }
                artist = FollowedArtist(id: item.id, name: item.title, artworkTemplate: SharedSong.template(item.cover),
                                        followedAt: Date(milliseconds: item.at ?? 0), latestRelease: nil)
            }
            return artist.flatMap { taken.insert($0.id).inserted ? $0 : nil }
        }
    }

    private mutating func albums(_ items: [SharedItem]) -> [SavedCollection] {
        func name(_ kind: String, _ artist: String, _ title: String) -> String {
            [kind, Dislikes.artistKey(artist), AppleMusicCatalog.normalized(title)].joined(separator: "|")
        }
        func kind(_ album: SavedCollection) -> String { album.kind == .playlist ? "playlist" : "album" }
        let byID = Dictionary(was.albums.map { ($0.appleID ?? $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byName = Dictionary(was.albums.map { (name(kind($0), $0.artist, $0.title), $0) }, uniquingKeysWith: { first, _ in first })
        var taken = Set<String>()
        return items.compactMap { item -> SavedCollection? in
            guard let album = byID[item.id] ?? byName[name(item.kind, item.artist ?? "", item.title)] ?? SavedCollection(item) else {
                strangers.append(item)
                return nil
            }
            return taken.insert(album.id).inserted ? album : nil
        }
    }

    private func facts(_ notes: [SharedNote]) -> [MusicMemory.Fact] {
        let old = Dictionary(was.facts.map { (AppleMusicCatalog.normalized($0.text), $0) }, uniquingKeysWith: { first, _ in first })
        return notes.reversed().map { note in
            old[AppleMusicCatalog.normalized(note.text)] ?? MusicMemory.Fact(
                text: note.text, artist: note.artist, song: note.song, opinion: note.opinion.flatMap(MusicMemory.Opinion.init),
                date: Date(milliseconds: note.at ?? 0)
            )
        }
    }

    /// Станции, которые сервер не принял бы, остаются здесь
    private func stations(_ shared: [SharedStation]) -> [LiveStation] {
        let own = Dictionary(was.stations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return shared.map { LiveStation($0, own: own[$0.id]) } + was.stations.filter { $0.shared == nil }
    }

    /// Время сервер мог поправить, если часы iPhone спешат, поэтому свою запись узнаём с запасом — тем же, что у сервера
    private func heard(_ songs: [SharedHeard]) -> [LivePlayedSong] {
        var own = Dictionary(grouping: was.heard) { [$0.stationName, $0.text] }
        return songs.map { song in
            let name = [song.station, song.text]
            guard let index = own[name]?.firstIndex(where: { abs($0.shared.at - song.at) < 10 * 60_000 }), let known = own[name]?.remove(at: index) else {
                return LivePlayedSong(id: UUID(), text: song.text, stationTrackID: "", stationName: song.station, date: Date(milliseconds: song.at))
            }
            guard known.shared.at != song.at else { return known }
            return LivePlayedSong(id: known.id, text: song.text, stationTrackID: known.stationTrackID, stationName: song.station,
                                  date: Date(milliseconds: song.at), saved: known.saved)
        }
    }
}

extension LiveStation {
    /// Какой её увидят другие устройства. nil — сервер такую не примет: адрес не из интернета
    var shared: SharedStation? {
        let link = streamURL.lowercased()
        let isBlank = [id, name].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard link.range(of: "^https?://[^\\s/]", options: .regularExpression) != nil, link.utf16.count <= 2000, id.utf16.count <= 100, !isBlank else { return nil }
        return SharedStation(
            id: id, name: name, url: streamURL, logo: faviconURL?.absoluteString, country: country.isEmpty ? nil : country,
            code: countryCode.isEmpty ? nil : countryCode.uppercased(), codec: codec.isEmpty ? nil : codec, bitrate: bitrate > 0 ? bitrate : nil,
            hls: link.contains(".m3u8") ? true : nil
        )
    }

    init(_ station: SharedStation, own: LiveStation?) {
        self.init(
            id: station.id, name: station.name, streamURL: station.url, favicon: station.logo ?? own?.favicon, tags: own?.tags ?? "",
            country: station.country ?? "", countryCode: station.code ?? "", codec: station.codec ?? "", bitrate: station.bitrate ?? 0, votes: own?.votes ?? 0
        )
    }
}

extension LivePlayedSong {
    /// Время округляем: в `Date` миллисекунды хранятся неточно, а по ним узнаётся запись
    var shared: SharedHeard { SharedHeard(text: text, station: stationName, at: Int((date.timeIntervalSince1970 * 1000).rounded())) }
}

/// Мелочи, настроенные под себя, а не под телефон: порядок жанров, станций и разделов, фильтры, заметки к песням.
/// Для сервера это просто «ключ — текст». Android и компьютер берут отсюда порядок и фильтры, остальное не трогают
@MainActor
enum SharedExtras {
    private nonisolated static let order = "order."
    private nonisolated static let note = "note."
    private nonisolated static let filters = ["filter.explicit": ContentFilter.explicitKey, "filter.dark": ContentFilter.darkKey]
    /// Другое сервер не примет
    private nonisolated static func isFit(_ key: String, _ text: String) -> Bool {
        text.utf16.count <= 4000 && key.range(of: "^[A-Za-z][A-Za-z0-9_.:-]{0,99}$", options: .regularExpression) != nil
    }

    /// Только то, что человек настроил сам
    static func current() -> [String: String] {
        var result: [String: String] = [:]
        for (key, ids) in CustomOrder.shared.orders where !ids.isEmpty {
            result[order + key] = (try? JSONEncoder().encode(ids)).flatMap { String(data: $0, encoding: .utf8) }
        }
        // Заметка к своему файлу без самого файла не нужна
        for (id, text) in SongNotes.shared.notes where Speller.isVideoID(id) { result[note + id] = text }
        for (key, own) in filters {
            if let isOn = UserDefaults.standard.object(forKey: own) as? Bool { result[key] = isOn ? "true" : "false" }
        }
        return result.filter { isFit($0.key, $0.value) }
    }

    /// Каким устройство показывает себя серверу: незнакомое — как было
    nonisolated static func shown(_ own: [String: String], known: [String: String]) -> [String: String] {
        known.filter { !$0.key.hasPrefix(order) && !$0.key.hasPrefix(note) }.merging(own) { _, own in own }
    }

    /// `sent` — какими настройки были до запроса. Изменили их за это время — остаются здешние, они уйдут следующей сверкой
    static func install(_ next: [String: String], over sent: [String: String]) {
        let now = current()
        var (orders, notes) = (CustomOrder.shared.orders, SongNotes.shared.notes)
        for key in Set(now.keys).union(next.keys) where now[key] == sent[key] && now[key] != next[key] {
            let text = next[key]
            if key.hasPrefix(order) {
                let ids = text.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }
                // Не прочиталось — остаётся свой порядок
                if ids != nil || text == nil { orders[String(key.dropFirst(order.count))] = ids }
            } else if key.hasPrefix(note) {
                notes[String(key.dropFirst(note.count))] = text
            } else if let own = filters[key], let text = text {
                UserDefaults.standard.set(text == "true", forKey: own)
            }
        }
        CustomOrder.shared.replace(with: orders)
        SongNotes.shared.replace(with: notes)
    }

    /// Человек вышел и всё своё убрал. Заметки к своим файлам остаются вместе с ними
    static func clear() {
        CustomOrder.shared.replace(with: [:])
        SongNotes.shared.replace(with: SongNotes.shared.notes.filter { !Speller.isVideoID($0.key) })
        for own in filters.values { UserDefaults.standard.removeObject(forKey: own) }
    }
}

extension SavedCollection {
    /// Альбом или плейлист, сохранённый на другом устройстве. nil — его нет ни в каталоге Apple, ни на YouTube
    init?(_ item: SharedItem) {
        let isPlaylist = item.kind == "playlist"
        let isApple = isPlaylist ? item.id.hasPrefix("pl.") : Speller.isAppleID(item.id)
        guard isApple || item.id.hasPrefix("VL") || item.id.hasPrefix("MPRE") else { return nil }
        let count = item.count ?? item.songs?.count ?? 0
        self.init(
            id: isApple ? (isPlaylist ? SavedAlbumsManager.applePlaylistKey(item.id) : SavedAlbumsManager.appleAlbumKey(item.id)) : item.id,
            kind: isPlaylist ? .playlist : .album,
            title: item.title,
            artist: item.artist ?? "",
            artistBrowseId: nil,
            subtitle: isPlaylist ? (count > 0 ? "Плейлист · \(Formatters.tracks(count))" : "Плейлист") : [item.year.map(String.init), "Альбом"].compactMap { $0 }.joined(separator: " · "),
            coverURLString: item.cover,
            localCoverPath: nil,
            tracks: isApple ? [] : (item.songs ?? []).compactMap { song in
                song.video.map {
                    PlaylistTrack(id: $0, title: song.title, artist: song.artist, sourceName: "YouTube Music", localRelativePath: nil,
                                  remoteURLString: nil, googleFileId: nil, duration: song.seconds.map(Double.init))
                }
            },
            savedAt: Date(milliseconds: item.at ?? 0),
            appleID: isApple ? item.id : nil,
            appleArtworkTemplate: isApple ? SharedSong.template(item.cover) : nil,
            // Песни придут с самой страницей, а у плейлиста они известны сразу
            appleSongs: isApple ? item.songs?.map { $0.appleSong } : nil,
            appleYear: item.year
        )
    }
}
