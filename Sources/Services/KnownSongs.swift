import Foundation

/// Песни, которые человек уже знает: «Незнакомое» их не ставит.
///
/// Одну и ту же песню каталоги и YouTube подписывают по-разному: «Арам Асатрян» и «Aram Asatryan», с гостями и без,
/// «Исполнитель - Название» на чужом канале. Буква в букву такие подписи не совпадают, и песни с ♥ звучали
/// как незнакомые. Поэтому узнаём песню по ролику, а если он другой — по названию и исполнителю с точностью до написания
final class KnownSongs: @unchecked Sendable {
    private struct Song: Hashable {
        let title: String
        let artist: String
    }

    /// Подпись, разобранная для сравнения
    private struct Label {
        let song: Song
        /// «исполнитель|название» (`WaveBuilder.songKey`)
        let key: String
        let titles: [String]
    }

    private struct Index {
        var keys: Set<String> = []
        /// Название → песни, которые так называются
        var songs: [String: [Song]] = [:]
    }

    private var songs: Set<Song> = []
    private var videos: Set<String> = []
    /// Собирается при первом вопросе: складывают песни на главном потоке, а спрашивают обычно в фоне
    private var index: Index?
    private let lock = NSLock()

    /// `video` — ролик YouTube, которым звучит песня
    func insert(title: String, artist: String, video: String? = nil) {
        lock.withLock {
            songs.insert(Song(title: title, artist: artist))
            if let video = video { videos.insert(video) }
            index = nil
        }
    }

    /// `shown` — подпись из Apple Music, если она известна
    func insert(_ track: PlaylistTrack, shown: TrackText.Display? = nil) {
        insert(title: track.title, artist: track.artist, video: Speller.video(of: track))
        if let shown = shown { insert(title: shown.title, artist: shown.artist) }
    }

    /// Разобрать подписи заранее, в фоне: их бывает несколько тысяч, и первый вопрос на главном потоке подвесил бы экран
    func warmUp() {
        _ = ready()
    }

    func contains(video: String) -> Bool {
        lock.withLock { videos.contains(video) }
    }

    /// Можно спрашивать с любого потока
    func contains(_ song: AppleSong) -> Bool {
        if let video = RadioSongs.video(of: song), contains(video: video.id) { return true }
        let known = ready()
        if known.keys.contains(WaveBuilder.songKey(song)) { return true }
        let asked = Song(title: song.title, artist: song.artist)
        return Self.titles(of: asked).contains { title in
            (known.songs[title] ?? []).contains { Self.isNamed(asked.artist, in: $0) || Self.isNamed($0.artist, in: asked) }
        }
    }

    private func ready() -> Index {
        lock.withLock { () -> Index in
            if let index = index { return index }
            var built = Index()
            for song in songs {
                let label = Self.label(of: song)
                built.keys.insert(label.key)
                for title in label.titles { built.songs[title, default: []].append(label.song) }
            }
            index = built
            return built
        }
    }

    // MARK: Разбор подписи

    /// Уже разобранные подписи: снимок вкуса каждый раз новый, а песни в нём почти те же
    private static var labels: [Song: Label] = [:]
    private static let labelsLock = NSLock()

    private static func label(of saved: Song) -> Label {
        if let known = labelsLock.withLock({ labels[saved] }) { return known }
        let shown = TrackText.display(title: saved.title, artist: saved.artist)
        let song = Song(title: shown.title, artist: shown.artist)
        let label = Label(song: song, key: WaveBuilder.songKey(artist: song.artist, title: song.title), titles: titles(of: song))
        labelsLock.withLock { labels[saved] = label }
        return label
    }

    /// Названия песни в одном написании: основное, в скобках и по обе стороны от « - », без гостей и без имени самого исполнителя
    private static func titles(of song: Song) -> [String] {
        // «Shakira- Antologia»: пробел у тире забывают, а без него название от исполнителя не отделить
        let title = song.title.replacingOccurrences(of: "\\s[-–—]\\s*|[-–—]\\s+", with: " - ", options: .regularExpression)
        let parts = NameMatching.titleParts(title).map { NameMatching.nameKey(Dislikes.withoutGuests($0)) }.filter { !$0.isEmpty }
        let artists = names(in: song.artist)
        let titles = parts.filter { !artists.contains($0) }
        if !titles.isEmpty { return titles }
        // Песня названа именем исполнителя или одними знаками («?»)
        return parts.isEmpty ? [song.title.lowercased()] : parts
    }

    /// Исполнитель назван в подписи — на канале или в самом названии («Исполнитель - Название» на чужом канале, «feat. …»)
    private static func isNamed(_ artist: String, in song: Song) -> Bool {
        let signed = names(in: song.artist).union(NameMatching.titleParts(song.title).flatMap { names(in: $0) })
        return !signed.isDisjoint(with: names(in: artist))
            || NameMatching.contains("\(song.artist) \(song.title)", WaveBuilder.primaryArtist(artist))
    }

    private static func names(in text: String) -> Set<String> {
        Set(WaveBuilder.artists(in: text).map { NameMatching.nameKey($0) }).subtracting([""])
    }
}
