import Foundation
import Combine

/// По чему узнаём одну и ту же песню в разных местах: id у YouTube, Apple Music и файлов свои,
/// а название и исполнитель общие
protocol SongIdentity {
    var id: String { get }
    var display: TrackText.Display { get }
}

extension PlayerTrack: SongIdentity {}
extension PlaylistTrack: SongIdentity {}
extension LocalTrack: SongIdentity {}
extension YouTubeTrack: SongIdentity {}
extension AppleSong: SongIdentity {
    var display: TrackText.Display { TrackText.Display(title: title, artist: artist) }
}

extension Dislikes.Mark: SongIdentity {
    var id: String { ids.first ?? "" }
    var display: TrackText.Display { TrackText.Display(title: title, artist: artist) }
}

/// 👎 «Не нравится» — одна отметка на все плееры: мини, полный и виджет.
/// Песня с отметкой сама больше не включается: её нет в волне, радио, похожих и миксах, а альбомы
/// и плейлисты идут мимо неё. Если нажать на неё в списке — сыграет.
final class Dislikes: ObservableObject {
    static let shared = Dislikes()

    struct Mark: Codable {
        let title: String
        let artist: String
        /// id песни в плеере и в Apple Music
        let ids: [String]
        /// «исполнитель|название» — та же песня из другого альбома или другим роликом
        let keys: [String]
        let artistKey: String
        let date: Date
        /// ♥, которое сняла отметка: вернётся на своё место вместе с песней
        var favorites: [PlaylistManager.FavoritePlace] = []
    }

    @Published private(set) var marks: [Mark] = []
    /// Файла нет или он не прочитался (см. `PlaylistManager.isUnread`)
    private(set) var isUnread = false

    /// 👎 из «Моей волны», поставленные до общей кнопки: только id песен и счёт по исполнителям
    private var oldSongs: [String]
    private var oldArtists: [String: Int]
    private static let oldSongsKey = "myWaveDislikedSongs"
    private static let oldArtistsKey = "myWaveDislikedArtists"

    /// Узнаёт отмеченные песни. Очередь и подборки проверяют сотни песен, часть — в фоне
    private struct Lookup {
        private let ids: Set<String>
        private let keys: Set<String>
        private let titles: Set<String>

        init(ids: [String], keys: [String]) {
            self.ids = Set(ids)
            self.keys = Set(keys)
            titles = Set(keys.compactMap { $0.split(separator: "|").last.map(String.init) })
        }

        func contains(_ song: SongIdentity) -> Bool {
            guard !(ids.isEmpty && keys.isEmpty) else { return false }
            if ids.contains(Dislikes.plainID(song.id)) { return true }
            let shown = song.display
            // Исполнителя разбираем, только если совпало название: так дешевле
            guard titles.contains(Dislikes.titleKey(shown.title)), let key = Dislikes.key(shown) else { return false }
            return keys.contains(key)
        }
    }
    private var lookup = Lookup(ids: [], keys: [])
    private let lock = NSLock()

    private var lastPress = Date.distantPast

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Dislikes.json")
    }

    private init() {
        oldSongs = UserDefaults.standard.stringArray(forKey: Self.oldSongsKey) ?? []
        oldArtists = UserDefaults.standard.dictionary(forKey: Self.oldArtistsKey) as? [String: Int] ?? [:]
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode([Mark].self, from: data) {
            marks = saved
        } else {
            isUnread = true
        }
        rebuildLookup()
    }

    // MARK: Проверка

    /// У эфира отмечать нечего (это станция), а глава аудиокниги с 👎 выпала бы из книги
    static func canMark(_ track: PlayerTrack) -> Bool {
        !LiveRadio.isLive(track) && track.sourceName != "Аудиокниги"
    }

    /// Можно спрашивать с любого потока
    func contains(_ song: SongIdentity) -> Bool {
        lock.withLock { lookup }.contains(song)
    }

    /// Сколько песен каждого исполнителя отмечено (ключ — `WaveBuilder.artistKey`)
    var artistCounts: [String: Int] {
        var counts = oldArtists
        for mark in marks where !mark.artistKey.isEmpty {
            counts[mark.artistKey, default: 0] += 1
        }
        return counts
    }

    // MARK: Отметить и снять

    /// Кнопка 👎 в плеере: отметить и включить следующую песню, у отмеченной — снять отметку
    func toggle(_ track: PlayerTrack) {
        // Второе касание двойного нажатия пришлось бы уже на следующую песню
        guard Date().timeIntervalSince(lastPress) > 0.8 else { return }
        lastPress = Date()
        if contains(track) {
            remove(track)
        } else {
            mark(track)
        }
    }

    /// Отметить песню. Если она сейчас играет — включается следующая
    func mark(_ track: PlayerTrack) {
        guard Self.canMark(track), !contains(track) else { return }
        let shown = NowPlayingAppleInfo.shared.display(for: track)
        let artistKey = Self.artistKey(shown.artist)
        var mark = Mark(
            title: shown.title,
            artist: shown.artist,
            ids: Self.ids(of: track),
            keys: Array(Set([shown, track.display].compactMap(Self.key))),
            artistKey: artistKey,
            date: Date()
        )
        // Та же песня могла попасть в избранное и в очередь другой загрузкой
        let same = Lookup(ids: mark.ids, keys: mark.keys)
        mark.favorites = PlaylistManager.shared.takeFavorites(where: same.contains)
        marks.append(mark)
        saveMarks()

        let player = AudioPlayerManager.shared
        let isArtistOut = MyWave.shared.songDisliked(artistKey: artistKey, removedLikes: mark.favorites.count)
        let undoOnRadio = RadioPlayer.shared.songDisliked(track)
        // Радио подбирает следующие песни заново, а этого исполнителя убирает из очереди сразу.
        // Волна — только когда он ушёл из неё совсем. Песни, которые поставили в очередь сами, остаются
        let skipsArtist = !artistKey.isEmpty && (undoOnRadio != nil || (isArtistOut && MyWave.shared.isActive))
        let place = player.leaveDisliked(track) { other in
            same.contains(other)
                || (skipsArtist && !player.isHandPicked(other.id) && Self.artistKey(other.display.artist) == artistKey)
        }
        HapticManager.shared.triggerImpact(style: .medium)

        let message: String
        if isArtistOut {
            message = "\(Self.short(WaveBuilder.primaryArtist(shown.artist))) больше не будет в радио и «Моей волне»"
        } else {
            message = "«\(Self.short(shown.title))» больше не включим"
                + (mark.favorites.isEmpty ? "" : ", из избранного убрали") + (undoOnRadio == nil ? "" : ", похожего будет меньше")
        }
        AppRouter.shared.showToast(message, icon: "hand.thumbsdown.fill", action: .init(title: "Вернуть") {
            self.unmark(track)
            undoOnRadio?()
            HapticManager.shared.triggerImpact(style: .light)
            player.bringBack(track, to: place)
        })
    }

    /// Снять отметку: из плеера, где она уже горит, или из меню песни
    func remove(_ song: SongIdentity) {
        let isFavoriteAgain = unmark(song)
        HapticManager.shared.triggerImpact(style: .light)
        AppRouter.shared.showToast(isFavoriteAgain ? "Отметка снята, песня снова в избранном" : "Отметка «не нравится» снята", icon: "hand.thumbsdown")
    }

    /// Песне поставили ♥ — отметка больше не нужна
    func favoriteAdded(_ track: PlaylistTrack) {
        guard contains(track) else { return }
        unmark(track, restoresFavorite: false)
    }

    /// true — вместе с отметкой вернулось ♥, которое она сняла
    @discardableResult
    private func unmark(_ song: SongIdentity, restoresFavorite: Bool = true) -> Bool {
        let removed = marks.filter { Lookup(ids: $0.ids, keys: $0.keys).contains(song) }
        marks.removeAll { mark in removed.contains { $0.ids == mark.ids } }

        // Старая отметка волны: id трека и id песни Apple Music лежат в одном списке
        let ids = Set(Self.ids(of: song) + removed.flatMap { $0.ids })
        if oldSongs.contains(where: { ids.contains(Self.plainID($0)) }) {
            oldSongs.removeAll { ids.contains(Self.plainID($0)) }
            let artistKey = Self.artistKey(song.display.artist)
            if let count = oldArtists[artistKey] { oldArtists[artistKey] = count > 1 ? count - 1 : nil }
            UserDefaults.standard.set(oldSongs, forKey: Self.oldSongsKey)
            UserDefaults.standard.set(oldArtists, forKey: Self.oldArtistsKey)
        }
        saveMarks()

        let favorites = restoresFavorite ? removed.flatMap { $0.favorites } : []
        PlaylistManager.shared.restoreFavorites(favorites)
        AudioPlayerManager.shared.updateSharedPlayerState()
        return !favorites.isEmpty
    }

    /// Отметка с другого устройства. Номера у песни может и не быть — тогда её узнают по названию
    static func mark(title: String, artist: String, ids: [String], date: Date) -> Mark {
        let shown = TrackText.Display(title: title, artist: artist)
        let key = key(shown)
        return Mark(title: title, artist: artist, ids: ids.isEmpty ? ["name:" + (key ?? title)] : ids,
                    keys: [key].compactMap { $0 }, artistKey: artistKey(artist), date: date)
    }

    /// Отметки, собранные со всех устройств. Песню, которая уже звучит, не прерываем
    func replace(with next: [Mark]) {
        marks = next
        saveMarks()
    }

    private func saveMarks() {
        rebuildLookup()
        guard let data = try? JSONEncoder().encode(marks) else { return }
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func rebuildLookup() {
        let next = Lookup(ids: marks.flatMap { $0.ids } + oldSongs.map(Self.plainID), keys: marks.flatMap { $0.keys })
        lock.withLock { lookup = next }
    }

    // MARK: Как узнаём песню

    /// id без пометок источника: заглушка «am:123» — песня Apple Music 123, песня радио «yt:abc» — ролик abc,
    /// запись пользователя «own:abc» — трек abc
    private static func plainID(_ id: String) -> String {
        var id = id
        for prefix in [AppleSongPlayback.placeholderPrefix, "yt:", AppleSongPlayback.ownPrefix] where id.hasPrefix(prefix) {
            id = String(id.dropFirst(prefix.count))
        }
        return id
    }

    private static func ids(of song: SongIdentity) -> [String] {
        let id = plainID(song.id)
        return Array(Set([id] + AppleSongPlayback.shared.songIDs(playedBy: id).map(plainID)))
    }

    /// Без исполнителя песню по названию не узнать: «Track 01» бывает в каждом альбоме
    static func key(_ shown: TrackText.Display) -> String? {
        let artist = artistKey(shown.artist)
        let title = titleKey(shown.title)
        return artist.isEmpty || title.isEmpty ? nil : artist + "|" + title
    }

    /// Пусто — вместо исполнителя название сервиса или «Неизвестный исполнитель»
    static func artistKey(_ artist: String) -> String {
        let key = WaveBuilder.artistKey(artist)
        return WaveBuilder.placeholderArtists.contains(key) || TrackText.isPlaceholder(artist: artist) ? "" : key
    }

    /// «На дне (feat. Егор Крид)» и «На дне» — одна песня, а «(Remix)» и «(Live)» — уже другие записи
    private static let guestRegex = try? NSRegularExpression(
        pattern: "\\s*[\\(\\[]\\s*(feat|ft|featuring|with|при уч)\\b[^\\)\\]]*[\\)\\]]|\\s+(feat|ft|featuring)\\b.*$",
        options: [.caseInsensitive]
    )

    static func withoutGuests(_ title: String) -> String {
        let range = NSRange(title.startIndex..., in: title)
        return guestRegex?.stringByReplacingMatches(in: title, options: [], range: range, withTemplate: "") ?? title
    }

    private static func titleKey(_ title: String) -> String {
        AppleMusicCatalog.normalized(withoutGuests(title))
    }

    /// Длинное название не должно вытеснить из сообщения его смысл
    private static func short(_ text: String) -> String {
        text.count > 24 ? text.prefix(23).trimmingCharacters(in: .whitespaces) + "…" : text
    }
}
