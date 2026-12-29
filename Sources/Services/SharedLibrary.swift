import Foundation

// Общая медиатека — та, что одинакова на всех устройствах человека. Поля называются так же, как на сервере
// (`server/src/library.mts`) и на Android (`Shared.kt`). Сами песни не передаются: их узнают по номеру ролика или Apple

struct SharedSong: Codable, Equatable {
    var title: String
    var artist: String
    /// Номер ролика YouTube со звуком
    var video: String? = nil
    /// Номер в каталоге Apple
    var apple: String? = nil
    var album: String? = nil
    var seconds: Int? = nil
    var cover: String? = nil
    var explicit: Bool? = nil
    /// Свой файл: сам он остаётся на устройстве, на других песня ищется по названию
    var file: Bool? = nil
    /// Когда добавили, а в истории — когда слушали (миллисекунды)
    var at: Int? = nil
    /// Сколько раз слушали
    var count: Int? = nil

    /// Чем запись отличается от соседних в том же списке
    var key: String { video ?? apple ?? "\(artist)|\(title)" }

    /// О песне узнали больше: нашёлся ролик, номер Apple или обложка — другим устройствам не придётся искать их самим
    func isRicher(than old: SharedSong) -> Bool {
        (old.video == nil && video != nil) || (old.apple == nil && apple != nil) || (old.cover == nil && cover != nil)
    }
}

struct SharedPlaylist: Codable, Equatable {
    let id: String
    var name: String
    var at: Int
    var songs: [SharedSong]
    /// Каким плейлист был до правки: так сервер отличит удалённую песню от той, что появилась на другом устройстве
    var before: [SharedSong]? = nil
}

/// Исполнитель, альбом или плейлист, сохранённый в медиатеку
struct SharedItem: Codable, Equatable {
    let id: String
    /// «artist», «album», «playlist», а на Android ещё «channel»
    let kind: String
    let title: String
    var artist: String? = nil
    var cover: String? = nil
    var year: Int? = nil
    var count: Int? = nil
    var at: Int? = nil
    /// Песни — только у тех альбомов, которые другое устройство само не откроет
    var songs: [SharedSong]? = nil
}

/// Что человек рассказал ассистенту
struct SharedNote: Codable, Equatable {
    let text: String
    var artist: String? = nil
    var song: String? = nil
    var opinion: String? = nil
    var at: Int? = nil
}

/// Любимая радиостанция
struct SharedStation: Codable, Equatable {
    let id: String
    let name: String
    let url: String
    var logo: String? = nil
    var country: String? = nil
    /// Страна двумя буквами
    var code: String? = nil
    var codec: String? = nil
    var bitrate: Int? = nil
    /// Эфир не сплошным потоком, а кусками по списку
    var hls: Bool? = nil
}

/// Песня, которую назвала радиостанция («Что играло»)
struct SharedHeard: Codable, Equatable {
    let text: String
    let station: String
    let at: Int

    var key: String { "\(at) \(station) \(text)" }
}

struct SharedLibrary: Decodable {
    /// Здесь и дальше свежие — первыми
    var favorites: [SharedSong] = []
    var playlists: [SharedPlaylist] = []
    var dislikes: [SharedSong] = []
    var follows: [SharedItem] = []
    var albums: [SharedItem] = []
    var notes: [SharedNote] = []
    var history: [SharedSong] = []
    /// Скачанное и свои файлы на других устройствах: номер устройства → песни
    var songs: [String: [SharedSong]] = [:]
    /// Любимые станции в своём порядке. nil — сервер прежний: ни о них, ни об остальном ниже он не знает
    var stations: [SharedStation]? = nil
    var heard: [SharedHeard]? = nil
    /// См. `SharedExtras`
    var extras: [String: String]? = nil
}

struct SharedDevice: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    /// «iphone», «ipad», «phone», «tablet», «car»
    let kind: String
    var seen: Int = 0
    var isThis: Bool? = nil
}

extension Date {
    init(milliseconds: Int) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int { Int(timeIntervalSince1970 * 1000) }
}

// MARK: - Что изменилось

/// Запись и её местный ключ: по нему видно, что она та же самая, даже если о песне узнали что-то новое
struct ShownRow<Item: Codable>: Codable {
    let key: String
    var item: Item
}

/// Каким устройство показало себя серверу в прошлый раз. Сравнив с тем, что есть сейчас, видим, что человек добавил
/// и убрал. Чего iPhone показать не умеет (каналы, песни без ролика), того здесь нет — и на сервере оно не пропадёт
struct ShownLibrary: Codable {
    var favorites: [ShownRow<SharedSong>] = []
    var dislikes: [ShownRow<SharedSong>] = []
    var songs: [ShownRow<SharedSong>] = []
    var follows: [ShownRow<SharedItem>] = []
    var albums: [ShownRow<SharedItem>] = []
    var notes: [ShownRow<SharedNote>] = []
    var history: [ShownRow<SharedSong>] = []
    var playlists: [ShownRow<SharedPlaylist>] = []
    /// nil — раздела сервер ещё не видел. По порядку: станции переставляют, а у остального он — по времени
    var stations: [SharedStation]? = nil
    var heard: [ShownRow<SharedHeard>]? = nil
    var extras: [String: String]? = nil

    /// Разделы, где что-то есть
    var filledParts: Set<LibraryPart> {
        let parts: [(LibraryPart, Bool)] = [
            (.playlists, favorites.isEmpty && playlists.isEmpty), (.dislikes, dislikes.isEmpty), (.follows, follows.isEmpty),
            (.albums, albums.isEmpty), (.notes, notes.isEmpty), (.history, history.isEmpty),
            (.stations, (stations ?? []).isEmpty), (.heard, (heard ?? []).isEmpty)
        ]
        return Set(parts.filter { !$0.1 }.map { $0.0 })
    }

    /// Разделы `parts` и скачанное — какими их отправили, остальное — каким оно стало
    func keeping(_ parts: Set<LibraryPart>, from sent: ShownLibrary) -> ShownLibrary {
        var result = self
        result.songs = sent.songs
        for part in parts {
            switch part {
            case .playlists: (result.favorites, result.playlists) = (sent.favorites, sent.playlists)
            case .dislikes: result.dislikes = sent.dislikes
            case .follows: result.follows = sent.follows
            case .albums: result.albums = sent.albums
            case .notes: result.notes = sent.notes
            case .history: result.history = sent.history
            case .stations: result.stations = sent.stations
            case .heard: result.heard = sent.heard
            }
        }
        return result
    }
}

/// Разделы медиатеки: у каждого свой файл на телефоне
enum LibraryPart: String, Codable, CaseIterable {
    /// Избранное лежит вместе с плейлистами
    case playlists, dislikes, follows, albums, notes, history, stations, heard
}

struct SharedChange<Item: Encodable>: Encodable {
    var add: [Item] = []
    var remove: [Item] = []
    /// Песни, о которых узнали больше: добавлять их не нужно, даже если на другом устройстве их уже убрали
    var fill: [Item] = []

    var isEmpty: Bool { add.isEmpty && remove.isEmpty && fill.isEmpty }
}

struct SharedPlaylistChange: Encodable {
    struct Gone: Encodable { let id: String }

    var add: [SharedPlaylist] = []
    var remove: [Gone] = []
    var edit: [SharedPlaylist] = []

    var isEmpty: Bool { add.isEmpty && remove.isEmpty && edit.isEmpty }
}

/// По `was` сервер отличит станцию, которую убрали здесь, от той, что появилась на другом устройстве
struct SharedStationsChange: Encodable {
    let was: [String]
    let now: [SharedStation]
}

struct SharedExtrasChange: Encodable {
    let set: [String: String]
    let remove: [String]
    /// Чужих настроек устройство ещё не видело: свои оно предлагает, а не навязывает
    let isFirst: Bool
}

/// Что изменилось с прошлого раза. Это и уходит на сервер
struct SharedChanges: Encodable {
    var favorites: SharedChange<SharedSong>?
    var dislikes: SharedChange<SharedSong>?
    var songs: SharedChange<SharedSong>?
    var follows: SharedChange<SharedItem>?
    var albums: SharedChange<SharedItem>?
    var notes: SharedChange<SharedNote>?
    var history: SharedChange<SharedSong>?
    var clearsHistory: Bool?
    var playlists: SharedPlaylistChange?
    var stations: SharedStationsChange?
    var heard: SharedChange<SharedHeard>?
    var extras: SharedExtrasChange?
    /// Ролики для песен, которые пришли без них
    var found: [SharedSong]?

    var isEmpty: Bool {
        favorites == nil && dislikes == nil && songs == nil && follows == nil && albums == nil && notes == nil
            && history == nil && clearsHistory == nil && playlists == nil && stations == nil && heard == nil && extras == nil && found == nil
    }

    /// `lost` — разделы, чьи файлы на телефоне пропали: из них ничего не удаляем. `isFirst` — см. `SharedExtrasChange`
    init(from was: ShownLibrary, to now: ShownLibrary, lost: Set<LibraryPart> = [], found: [SharedSong] = [], isFirst: Bool = false) {
        let isRicher = { (new: SharedSong, old: SharedSong) in new.isRicher(than: old) }
        favorites = Self.change(was.favorites, now.favorites, isLost: lost.contains(.playlists), isRicher: isRicher)
        dislikes = Self.change(was.dislikes, now.dislikes, isLost: lost.contains(.dislikes), isRicher: isRicher)
        songs = Self.change(was.songs, now.songs, isLost: false, isRicher: isRicher)
        follows = Self.change(was.follows, now.follows, isLost: lost.contains(.follows))
        albums = Self.change(was.albums, now.albums, isLost: lost.contains(.albums))
        notes = Self.change(was.notes, now.notes, isLost: lost.contains(.notes))
        let isCleared = !lost.contains(.history) && Self.isCleared(was.history, now.history)
        history = Self.history(isCleared ? [] : was.history, now.history)
        clearsHistory = isCleared ? true : nil
        playlists = Self.playlists(was.playlists, now.playlists, isLost: lost.contains(.playlists))
        let (before, after) = (lost.contains(.stations) ? [] : was.stations ?? [], now.stations ?? [])
        stations = before == after ? nil : .init(was: before.map { $0.id }, now: after)
        heard = Self.change(was.heard ?? [], now.heard ?? [], isLost: lost.contains(.heard))
        extras = Self.extras(was.extras ?? [:], now.extras ?? [:], isFirst: isFirst)
        self.found = found.isEmpty ? nil : found
    }

    private static func extras(_ was: [String: String], _ now: [String: String], isFirst: Bool) -> SharedExtrasChange? {
        let new = now.filter { was[$0.key] != $0.value }
        let gone = was.keys.filter { now[$0] == nil }
        return new.isEmpty && gone.isEmpty ? nil : .init(set: new, remove: gone.sorted(), isFirst: isFirst)
    }

    private static func change<Item>(_ was: [ShownRow<Item>], _ now: [ShownRow<Item>], isLost: Bool,
                                     isRicher: (_ new: Item, _ old: Item) -> Bool = { _, _ in false }) -> SharedChange<Item>? {
        let old = index(was)
        var change = SharedChange<Item>()
        for row in now {
            guard let before = old[row.key] else {
                change.add.append(row.item)
                continue
            }
            if isRicher(row.item, before) { change.fill.append(row.item) }
        }
        if !isLost {
            let left = Set(now.map { $0.key })
            change.remove = was.filter { !left.contains($0.key) }.map { $0.item }
        }
        return change.isEmpty ? nil : change
    }

    /// Прослушивания складываются: отправляем, сколько прибавилось
    private static func history(_ was: [ShownRow<SharedSong>], _ now: [ShownRow<SharedSong>]) -> SharedChange<SharedSong>? {
        let old = index(was)
        let add = now.compactMap { row -> SharedSong? in
            let before = old[row.key]
            var song = row.item
            let more = (song.count ?? 1) - (before?.count ?? 0)
            guard more > 0, song.at != before?.at else { return nil }
            song.count = more
            return song
        }
        return add.isEmpty ? nil : SharedChange(add: add)
    }

    /// Историю очистили — и, может быть, уже успели что-то включить. Поодиночке записи не исчезают, а тут из прежних
    /// не осталось ни одной нетронутой, и не потому, что все эти песни включили ещё раз
    private static func isCleared(_ was: [ShownRow<SharedSong>], _ now: [ShownRow<SharedSong>]) -> Bool {
        let new = index(now)
        return !was.isEmpty && !was.contains { new[$0.key]?.at == $0.item.at }
            && was.contains { (new[$0.key]?.count ?? 0) <= ($0.item.count ?? 1) }
    }

    private static func playlists(_ was: [ShownRow<SharedPlaylist>], _ now: [ShownRow<SharedPlaylist>], isLost: Bool) -> SharedPlaylistChange? {
        let old = index(was)
        var change = SharedPlaylistChange()
        for row in now {
            guard let before = old[row.key] else {
                change.add.append(row.item)
                continue
            }
            guard row.item.name != before.name || isEdited(before.songs, row.item.songs) else { continue }
            var edited = row.item
            // Имя не меняли — не отправляем: вдруг его поменяли на другом устройстве
            if edited.name == before.name { edited.name = "" }
            edited.before = before.songs
            change.edit.append(edited)
        }
        if !isLost {
            let left = Set(now.map { $0.key })
            change.remove = was.filter { !left.contains($0.key) }.map { .init(id: $0.item.id) }
        }
        return change.isEmpty ? nil : change
    }

    private static func isEdited(_ before: [SharedSong], _ after: [SharedSong]) -> Bool {
        before.count != after.count || zip(before, after).contains { $0.key != $1.key || $1.isRicher(than: $0) }
    }

    private static func index<Item>(_ rows: [ShownRow<Item>]) -> [String: Item] {
        Dictionary(rows.map { ($0.key, $0.item) }, uniquingKeysWith: { first, _ in first })
    }
}
