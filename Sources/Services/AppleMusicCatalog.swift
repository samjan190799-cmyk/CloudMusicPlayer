import Foundation
import MusicKit

/// Данные песни из каталога Apple Music (только метаданные — воспроизведение не используется)
struct AppleMusicSongInfo: Codable, Equatable, Sendable {
    let title: String
    let artist: String
    let album: String?
    /// Ссылка на обложку с «{s}» вместо размера
    let artworkTemplate: String?
    let releaseDate: Date?
    let genre: String?
    let trackNumber: Int?
    let url: String?

    func artworkURL(size: Int) -> URL? {
        artworkTemplate.flatMap { URL(string: $0.replacingOccurrences(of: "{s}", with: "\(size)")) }
    }
}

/// Данные альбома из каталога Apple Music
struct AppleMusicAlbumInfo: Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let releaseDate: Date?
    let trackCount: Int
    let recordLabel: String?
    let copyright: String?
    let genre: String?
    /// Редакционное описание Apple Music
    let notes: String?
    let url: URL?
}

/// Видео-обложка альбома Apple Music (HLS-потоки): квадратная и вертикальная 3:4
struct AppleMusicMotion: Equatable, Sendable {
    let square: URL?
    let tall: URL?
}

/// Каталог Apple Music через MusicKit: официальные обложки, альбомы, годы, жанры и описания.
/// Подписка не нужна — нужен только доступ к Apple Music (системный запрос) и включённая служба MusicKit у App ID.
actor AppleMusicCatalog {
    static let shared = AppleMusicCatalog()
    /// Ключ настройки «Обложки и данные из Apple Music»
    static let settingKey = "appleMusicMetadata"

    /// Обложки и точные названия из каталога включены в настройках
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    /// Можно ли сейчас обращаться к каталогу: включено в настройках и пользователь разрешил доступ
    static var isActive: Bool {
        isEnabled && MusicAuthorization.currentStatus == .authorized
    }

    private var songs: [String: AppleMusicSongInfo] = [:]
    /// Чего в Apple Music нет и когда это выяснили. Помним две недели: иначе редкие песни искались бы заново
    /// при каждом запуске, а их обложка всё это время ждала бы
    private var misses: [String: Date] = [:]
    private var albums: [String: AppleMusicAlbumInfo] = [:]
    private var albumMisses: Set<String> = []
    private var inFlight: [String: Task<SongLookup, Never>] = [:]
    /// Сколько мест ждут песню, которую ищем
    private var wanted: [String: Int] = [:]
    private var saveScheduled = false
    /// После ошибки каталога (нет сети, не включена служба MusicKit) делаем паузу, чтобы не тормозить загрузку обложек
    private var pausedUntil: Date? = nil
    private var motions: [String: AppleMusicMotion] = [:]
    private var motionMisses: Set<String> = []

    private enum SongLookup: Sendable {
        case found(AppleMusicSongInfo)
        case notFound
        case failed
        /// Не искали: пока песня ждала очереди, её строку пролистали
        case skipped
    }

    private var isPaused: Bool {
        guard let until = pausedUntil else { return false }
        return until > Date()
    }

    // Не больше 4 запросов к каталогу одновременно
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private static var cacheURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppleMusicCache.json")
    }

    private static var missesURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppleMusicMisses.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.cacheURL),
           let decoded = try? JSONDecoder().decode([String: AppleMusicSongInfo].self, from: data) {
            songs = decoded
        }
        if let data = try? Data(contentsOf: Self.missesURL),
           let decoded = try? JSONDecoder().decode([String: Date].self, from: data) {
            misses = decoded.filter { Date().timeIntervalSince($0.value) < 14 * 24 * 3600 }
        }
    }

    // MARK: Песня

    /// Песня по названию и исполнителю (результат кэшируется на устройстве)
    func song(title: String, artist: String) async -> AppleMusicSongInfo? {
        if case .found(let info) = await lookup(title: title, artist: artist) { return info }
        return nil
    }

    enum Cover {
        /// Ссылка на обложку (любого размера)
        case found(String)
        /// В Apple Music такой песни нет
        case absent
        /// Каталог сейчас не ответил — спросить потом ещё раз
        case unknown
    }

    /// Официальная обложка песни
    func cover(title: String, artist: String) async -> Cover {
        switch await lookup(title: title, artist: artist) {
        case .found(let info):
            return info.artworkURL(size: 1000).map { .found($0.absoluteString) } ?? .absent
        case .notFound:
            return .absent
        case .failed, .skipped:
            return .unknown
        }
    }

    private func lookup(title: String, artist: String) async -> SongLookup {
        let key = Self.key(title, artist)
        guard !key.isEmpty else { return .notFound }
        while true {
            if let cached = songs[key] { return .found(cached) }
            if misses[key] != nil { return .notFound }
            guard Self.isActive, !isPaused else { return .failed }

            let search = inFlight[key] ?? startSearch(key, title: title, artist: artist)
            wanted[key, default: 0] += 1
            let result = await withTaskCancellationHandler {
                await search.value
            } onCancel: {
                Task { await self.loseInterest(in: key) }
            }
            // Строку пролистали, и поиск пропустили, но она снова на экране — ищем
            if case .skipped = result, !Task.isCancelled { continue }
            return result
        }
    }

    /// Поиск один на всех, кто ждёт эту песню
    private func startSearch(_ key: String, title: String, artist: String) -> Task<SongLookup, Never> {
        let search = Task<SongLookup, Never> {
            await self.acquire()
            // Пока песня ждала очереди, её строку могли пролистать — тогда искать незачем
            var result = SongLookup.skipped
            if self.wanted[key, default: 0] > 0 {
                result = await withDeadline(8) {
                    guard AppleMusicCatalog.isActive else { return SongLookup.failed }
                    do {
                        return try await AppleMusicCatalog.searchSong(title: title, artist: artist).map(SongLookup.found) ?? .notFound
                    } catch {
                        return .failed
                    }
                } ?? .failed
            }
            self.release()
            self.finish(key, with: result)
            return result
        }
        inFlight[key] = search
        return search
    }

    private func finish(_ key: String, with result: SongLookup) {
        inFlight[key] = nil
        wanted[key] = nil
        switch result {
        case .found(let info):
            songs[key] = info
            scheduleSave()
        case .notFound:
            misses[key] = Date()
            scheduleSave()
        case .failed:
            pausedUntil = Date().addingTimeInterval(120)
        case .skipped:
            break
        }
    }

    private func loseInterest(in key: String) {
        guard let count = wanted[key] else { return }
        wanted[key] = max(count - 1, 0)
    }

    /// Что уже известно об этих песнях — без запросов к каталогу (жанр и год для ассистента)
    func known(_ list: [(title: String, artist: String)]) -> [AppleMusicSongInfo?] {
        list.map { songs[Self.key($0.title, $0.artist)] }
    }

    // MARK: Альбом

    func album(title: String, artist: String) async -> AppleMusicAlbumInfo? {
        let key = Self.key(title, artist)
        guard !key.isEmpty else { return nil }
        if let cached = albums[key] { return cached }
        guard Self.isActive, !isPaused, !albumMisses.contains(key) else { return nil }

        await acquire()
        defer { release() }
        do {
            if let info = try await Self.searchAlbum(title: title, artist: artist) {
                albums[key] = info
                return info
            }
            albumMisses.insert(key)
        } catch {
            // Закрыли экран — это не ошибка каталога
            if !Task.isCancelled {
                pausedUntil = Date().addingTimeInterval(120)
            }
        }
        return nil
    }

    // MARK: Видео-обложка

    /// Анимированная обложка альбома, к которому относится песня (есть не у всех альбомов).
    /// Поле `editorialVideo` не описано в документации Apple Music API — если Apple его уберёт, просто вернётся nil.
    func motion(title: String, artist: String) async -> AppleMusicMotion? {
        guard let song = await song(title: title, artist: artist),
              let albumTitle = song.album, !albumTitle.isEmpty,
              let album = await album(title: albumTitle, artist: song.artist) else { return nil }
        if let cached = motions[album.id] { return cached }
        guard Self.isActive, !isPaused, !motionMisses.contains(album.id) else { return nil }

        await acquire()
        defer { release() }
        let found: AppleMusicMotion?
        do {
            guard let code = await AppleStorefront.code() else { return nil }
            found = try await Self.fetchMotion(albumID: album.id, storefront: code)
        } catch {
            if Task.isCancelled { return nil }
            found = nil
        }
        if let found = found {
            motions[album.id] = found
        } else {
            motionMisses.insert(album.id)
        }
        return found
    }

    private static func fetchMotion(albumID: String, storefront: String) async throws -> AppleMusicMotion? {
        guard isActive else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.music.apple.com"
        components.path = "/v1/catalog/\(storefront)/albums/\(albumID)"
        components.queryItems = [URLQueryItem(name: "extend", value: "editorialVideo")]
        guard let url = components.url else { return nil }

        let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        guard let json = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              let items = json["data"] as? [[String: Any]],
              let attributes = items.first?["attributes"] as? [String: Any],
              let videos = attributes["editorialVideo"] as? [String: Any] else { return nil }

        func video(_ preferred: [String], containing word: String) -> URL? {
            let others = videos.keys.filter { $0.lowercased().contains(word) && !preferred.contains($0) }.sorted()
            for key in preferred + others {
                if let entry = videos[key] as? [String: Any],
                   let link = entry["video"] as? String,
                   let url = URL(string: link) {
                    return url
                }
            }
            return nil
        }

        let square = video(["motionSquareVideo1x1", "motionDetailSquare"], containing: "square")
        let tall = video(["motionTallVideo3x4", "motionDetailTall"], containing: "tall")
        guard square != nil || tall != nil else { return nil }
        return AppleMusicMotion(square: square, tall: tall)
    }

    /// Сбросить «не найдено» и паузу — после выдачи доступа или включения настройки
    func resetMisses() {
        misses.removeAll()
        try? FileManager.default.removeItem(at: Self.missesURL)
        albumMisses.removeAll()
        motionMisses.removeAll()
        pausedUntil = nil
    }

    /// Песня и её альбом — для «Истории трека»
    func story(title: String, artist: String) async -> (song: AppleMusicSongInfo, album: AppleMusicAlbumInfo?)? {
        guard let song = await song(title: title, artist: artist) else { return nil }
        var album: AppleMusicAlbumInfo? = nil
        if let albumTitle = song.album, !albumTitle.isEmpty {
            album = await self.album(title: albumTitle, artist: song.artist)
        }
        return (song, album)
    }

    // MARK: Запросы к каталогу

    private static func searchSong(title: String, artist: String) async throws -> AppleMusicSongInfo? {
        guard isActive else { return nil }
        var request = MusicCatalogSearchRequest(term: "\(artist) \(title)", types: [Song.self])
        request.limit = 8
        let response = try await request.response()

        let wantedTitle = normalized(title)
        let wantedArtist = normalized(artist)
        let best = response.songs.first { song in
            matches(normalized(song.title), wantedTitle) && artistMatches(normalized(song.artistName), wantedArtist)
        }
        guard let song = best else { return nil }
        return AppleMusicSongInfo(
            title: song.title,
            artist: song.artistName,
            album: song.albumTitle,
            artworkTemplate: template(song.artwork),
            releaseDate: song.releaseDate,
            genre: song.genreNames.first { $0 != "Music" && $0 != "Музыка" } ?? song.genreNames.first,
            trackNumber: song.trackNumber,
            url: song.url?.absoluteString
        )
    }

    private static func searchAlbum(title: String, artist: String) async throws -> AppleMusicAlbumInfo? {
        guard isActive else { return nil }
        var request = MusicCatalogSearchRequest(term: "\(artist) \(title)", types: [Album.self])
        request.limit = 8
        let response = try await request.response()

        let wantedTitle = normalized(title)
        let wantedArtist = normalized(artist)
        guard let found = response.albums.first(where: { album in
            matches(normalized(album.title), wantedTitle) && artistMatches(normalized(album.artistName), wantedArtist)
        }) else { return nil }

        // В выдаче поиска не все поля: описание и лейбл берём из полной карточки альбома
        var album = found
        let fullRequest = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: found.id)
        if let full = try? await fullRequest.response().items.first {
            album = full
        }
        let notes = album.editorialNotes?.standard ?? album.editorialNotes?.short
        return AppleMusicAlbumInfo(
            id: album.id.rawValue,
            title: album.title,
            artist: album.artistName,
            releaseDate: album.releaseDate,
            trackCount: album.trackCount,
            recordLabel: album.recordLabelName,
            copyright: album.copyright,
            genre: album.genreNames.first { $0 != "Music" && $0 != "Музыка" } ?? album.genreNames.first,
            notes: notes.map(cleanNotes),
            url: album.url
        )
    }

    // MARK: Вспомогательное

    private func acquire() async {
        if active < 4 {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        if waiters.isEmpty {
            active = max(active - 1, 0)
        } else {
            // Сначала последние: это строки, которые сейчас на экране, а первые уже пролистали
            waiters.removeLast().resume()
        }
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await self?.save()
        }
    }

    private func save() {
        saveScheduled = false
        if let data = try? JSONEncoder().encode(songs) {
            try? data.write(to: Self.cacheURL, options: .atomic)
        }
        if let data = try? JSONEncoder().encode(misses) {
            try? data.write(to: Self.missesURL, options: .atomic)
        }
    }

    private static func template(_ artwork: Artwork?) -> String? {
        guard let url = artwork?.url(width: 1000, height: 1000)?.absoluteString else { return nil }
        return url.replacingOccurrences(of: "1000x1000", with: "{s}x{s}")
    }

    private static func key(_ title: String, _ artist: String) -> String {
        let normalizedTitle = normalized(title)
        guard !normalizedTitle.isEmpty else { return "" }
        return normalizedTitle + "|" + normalized(artist)
    }

    static func normalized(_ text: String) -> String {
        NameMatching.normalized(text)
    }

    /// Названия совпадают или одно начинается с другого («Fall» и «Fall (Remastered)»)
    private static func matches(_ candidate: String, _ wanted: String) -> Bool {
        guard !candidate.isEmpty, !wanted.isEmpty else { return false }
        return candidate == wanted || candidate.hasPrefix(wanted) || wanted.hasPrefix(candidate)
    }

    /// Исполнитель совпадает частично («Eminem» и «EminemMusic», «Miyagi & Andy Panda» и «Miyagi»)
    private static func artistMatches(_ candidate: String, _ wanted: String) -> Bool {
        guard !wanted.isEmpty else { return true }
        guard !candidate.isEmpty else { return false }
        return candidate.contains(wanted) || wanted.contains(candidate)
    }

    /// Описание Apple Music иногда приходит с HTML-разметкой
    private static func cleanNotes(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<br>", with: "\n")
        result = result.replacingOccurrences(of: "<br/>", with: "\n")
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
