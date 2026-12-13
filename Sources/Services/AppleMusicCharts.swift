import Foundation
import MusicKit

/// Песня из чарта Apple Music. Играет она из YouTube: пару находим поиском по YouTube Music.
struct AppleChartSong: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let durationSeconds: Int
    /// Ссылка на обложку с «{w}» и «{h}» вместо размеров
    let artworkTemplate: String?

    func artworkURL(size: Int) -> URL? {
        guard let template = artworkTemplate else { return nil }
        let link = template
            .replacingOccurrences(of: "{w}", with: "\(size)")
            .replacingOccurrences(of: "{h}", with: "\(size)")
            .replacingOccurrences(of: "{f}", with: "jpg")
        return URL(string: link)
    }

    var artworkKey: ArtworkKey {
        ArtworkKey(id: "am:" + id, title: title, localCoverURL: nil, youTubeID: nil, remoteURL: artworkURL(size: 600))
    }
}

/// Регион чарта Apple Music: витрина страны или «Мир»
struct AppleChartRegion: Identifiable, Hashable {
    /// Код витрины Apple Music («am», «ru», «us»…) или «global»
    let code: String

    var id: String { code }

    static let global = AppleChartRegion(code: "global")

    static func country(_ code: String) -> AppleChartRegion {
        AppleChartRegion(code: code.lowercased())
    }

    var isGlobal: Bool { code == "global" }

    /// Витрина Apple Music, из которой берём чарт
    var storefront: String { isGlobal ? "us" : code }

    var title: String {
        if isGlobal { return "🌍 Мир" }
        let upper = code.uppercased()
        let name = Locale(identifier: "ru_RU").localizedString(forRegionCode: upper) ?? upper
        return "\(Self.flag(upper)) \(name)"
    }

    /// 🇦🇲 из «AM»
    private static func flag(_ code: String) -> String {
        guard code.count == 2 else { return "🏳️" }
        var result = ""
        for scalar in code.unicodeScalars {
            guard let indicator = UnicodeScalar(127397 + scalar.value) else { return "🏳️" }
            result.unicodeScalars.append(indicator)
        }
        return result
    }

    /// Популярные регионы после своей страны и «Мира»
    static let popular = ["ru", "us", "am", "kz", "by", "ge", "ua", "gb", "de"].map(AppleChartRegion.country)
}

/// Чарты Apple Music: список песен из каталога, воспроизведение — через YouTube
final class AppleMusicChartsModel: ObservableObject {
    static let shared = AppleMusicChartsModel()

    @Published private(set) var region: AppleChartRegion
    /// Страна пользователя: витрина его Apple ID (или регион телефона, пока она неизвестна)
    @Published private(set) var homeRegion: AppleChartRegion
    @Published private(set) var songs: [AppleChartSong] = []
    @Published private(set) var chartTitle: String = ""
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String? = nil
    /// Найденные на YouTube пары: id песни Apple Music → трек YouTube
    @Published private(set) var resolved: [String: YouTubeTrack] = [:]
    /// Песни, которые сейчас ищем по нажатию
    @Published private(set) var resolving: Set<String> = []

    private var cache: [AppleChartRegion: (songs: [AppleChartSong], title: String, date: Date)] = [:]
    private var loadTask: Task<Void, Never>? = nil
    private var resolveTask: Task<Void, Never>? = nil
    private var saveScheduled = false
    /// Очередь, которую мы отдали плееру (чтобы дополнять её, пока она не изменилась)
    private var lastQueueIDs: [String] = []

    /// Выбранный вручную регион (новый ключ: раньше по умолчанию сохранялась Россия)
    private static let regionKey = "appleChartRegionChoice"
    private var homeResolved = false
    /// Глобальный «Топ-100: Мир» — запасной id, если список дневных чартов не пришёл
    private static let globalPlaylistID = "pl.d25f5d1181894928af76c85c967f8f31"

    private static var linksURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppleChartLinks.json")
    }

    private init() {
        let deviceRegion = Locale.current.region?.identifier.lowercased()
        let home = deviceRegion.map(AppleChartRegion.country) ?? .global
        homeRegion = home
        let saved = UserDefaults.standard.string(forKey: Self.regionKey).map { AppleChartRegion(code: $0) }
        region = saved ?? home
        if let data = try? Data(contentsOf: Self.linksURL),
           let links = try? JSONDecoder().decode([String: YouTubeTrack].self, from: data) {
            resolved = links
        }
    }

    static var isAuthorized: Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    // MARK: Загрузка чарта

    /// Своя страна первой, затем «Мир» и популярные
    var regions: [AppleChartRegion] {
        var list = [homeRegion, .global] + AppleChartRegion.popular
        if !list.contains(region) { list.insert(region, at: 1) }
        var seen = Set<String>()
        return list.filter { seen.insert($0.code).inserted }
    }

    func select(_ newRegion: AppleChartRegion) {
        guard newRegion != region || songs.isEmpty else { return }
        region = newRegion
        if newRegion == homeRegion {
            UserDefaults.standard.removeObject(forKey: Self.regionKey)
        } else {
            UserDefaults.standard.set(newRegion.code, forKey: Self.regionKey)
        }
        load()
    }

    func loadIfNeeded() {
        guard Self.isAuthorized else { return }
        if !homeResolved {
            resolveHomeThenLoad()
            return
        }
        if songs.isEmpty && !isLoading {
            load()
        } else if let cached = cache[region], Date().timeIntervalSince(cached.date) > 3600 {
            load(force: true)
        }
    }

    /// Страна витрины Apple ID — по ней открываем чарт по умолчанию
    private func resolveHomeThenLoad() {
        homeResolved = true
        isLoading = true
        Task { [weak self] in
            let code = try? await MusicDataRequest.currentCountryCode
            await MainActor.run {
                guard let self = self else { return }
                if let code = code, !code.isEmpty {
                    let home = AppleChartRegion.country(code)
                    self.homeRegion = home
                    if UserDefaults.standard.string(forKey: Self.regionKey) == nil {
                        self.region = home
                    }
                }
                self.isLoading = false
                self.load()
            }
        }
    }

    func load(force: Bool = false) {
        guard Self.isAuthorized else { return }
        let target = region
        if !force, let cached = cache[target], Date().timeIntervalSince(cached.date) < 3600 {
            songs = cached.songs
            chartTitle = cached.title
            errorMessage = nil
            resolveInBackground()
            return
        }

        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        if cache[target] == nil { songs = [] }

        loadTask = Task { [weak self] in
            let result = await Self.fetchChart(for: target)
            await MainActor.run {
                guard let self = self, !Task.isCancelled, self.region == target else { return }
                self.isLoading = false
                if let result = result, !result.songs.isEmpty {
                    self.cache[target] = (result.songs, result.title, Date())
                    self.songs = result.songs
                    self.chartTitle = result.title
                    self.resolveInBackground()
                } else if self.songs.isEmpty {
                    self.errorMessage = result == nil
                        ? "Apple Music не ответил. Проверьте интернет и попробуйте ещё раз."
                        : "Для региона «\(target.title)» Apple Music не публикует чарт. Выберите другой."
                }
            }
        }
    }

    // MARK: Воспроизведение через YouTube

    /// Играть чарт с песни `index`; если пара на YouTube ещё не найдена — сначала ищем её
    func play(at index: Int) {
        guard songs.indices.contains(index) else { return }
        let song = songs[index]
        if resolved[song.id] != nil {
            startPlayback(from: song)
            return
        }
        guard !resolving.contains(song.id) else { return }
        resolving.insert(song.id)
        Task { [weak self] in
            let outcome = await self?.resolveDetailed(song)
            await MainActor.run {
                guard let self = self else { return }
                self.resolving.remove(song.id)
                if outcome?.track != nil {
                    self.startPlayback(from: song)
                } else {
                    AppRouter.shared.showToast(Self.failureMessage(reachable: outcome?.reachable ?? false), icon: "exclamationmark.triangle.fill")
                }
            }
        }
    }

    /// Скачать песню (ищем пару на YouTube, если нужно)
    func download(_ song: AppleChartSong) {
        if let track = resolved[song.id] {
            DownloadManager.shared.downloadYouTubeTrack(track)
            return
        }
        guard !resolving.contains(song.id) else { return }
        resolving.insert(song.id)
        Task { [weak self] in
            let outcome = await self?.resolveDetailed(song)
            await MainActor.run {
                self?.resolving.remove(song.id)
                if let track = outcome?.track {
                    DownloadManager.shared.downloadYouTubeTrack(track)
                    AppRouter.shared.showToast("Загрузка началась", icon: "arrow.down.circle.fill")
                } else {
                    AppRouter.shared.showToast(Self.failureMessage(reachable: outcome?.reachable ?? false), icon: "exclamationmark.triangle.fill")
                }
            }
        }
    }

    private static func failureMessage(reachable: Bool) -> String {
        reachable ? "Не нашли эту песню на YouTube" : "YouTube не ответил — проверьте интернет и нажмите ещё раз"
    }

    func playerTrack(for track: YouTubeTrack) -> PlayerTrack {
        PlayerTrack(
            id: track.id,
            title: track.title,
            artist: track.uploader,
            sourceName: "YouTube Music",
            localURL: nil,
            remoteURL: nil,
            googleFileId: nil,
            localCoverURL: nil,
            duration: track.duration > 0 ? Double(track.duration) : nil
        )
    }

    /// Очередь — весь чарт по порядку (только песни, для которых уже есть пара на YouTube)
    private var queue: [PlayerTrack] {
        var seen = Set<String>()
        return songs.compactMap { song in
            guard let track = resolved[song.id], seen.insert(track.id).inserted else { return nil }
            return playerTrack(for: track)
        }
    }

    private func startPlayback(from song: AppleChartSong) {
        guard let track = resolved[song.id] else { return }
        let start = playerTrack(for: track)
        let tracks = queue
        HapticManager.shared.triggerImpact(style: .medium)
        TrackActions.playOrToggle(start, in: tracks)
        lastQueueIDs = AudioPlayerManager.shared.activeQueue.map { $0.id }
    }

    /// Когда фоном нашлись новые пары, дополняем «Далее», если сейчас играет этот чарт
    private func refreshUpNextIfPlayingChart() {
        let player = AudioPlayerManager.shared
        // Только если в плеере всё ещё наша очередь без ручных правок и без перемешивания
        guard !lastQueueIDs.isEmpty, !player.isShuffleEnabled,
              let current = player.currentTrack,
              player.activeQueue.map({ $0.id }) == lastQueueIDs else { return }
        let ordered = queue
        guard ordered.count > lastQueueIDs.count,
              let index = ordered.firstIndex(where: { $0.id == current.id }) else { return }
        player.replaceUpNext(with: Array(ordered[(index + 1)...]))
        lastQueueIDs = player.activeQueue.map { $0.id }
    }

    // MARK: Поиск пары на YouTube

    private func resolveInBackground() {
        resolveTask?.cancel()
        let pending = songs.filter { resolved[$0.id] == nil }
        guard !pending.isEmpty else { return }
        let model = self
        resolveTask = Task {
            // По 3 запроса одновременно, сверху вниз
            var index = 0
            while index < pending.count {
                if Task.isCancelled { return }
                let batch = Array(pending[index..<min(index + 3, pending.count)])
                await withTaskGroup(of: Void.self) { group in
                    for song in batch {
                        group.addTask { _ = await model.resolve(song) }
                    }
                }
                index += batch.count
                await MainActor.run { model.refreshUpNextIfPlayingChart() }
            }
        }
    }

    @discardableResult
    func resolve(_ song: AppleChartSong) async -> YouTubeTrack? {
        await resolveDetailed(song).track
    }

    /// Ищет пару на YouTube. `reachable == false` — YouTube не ответил ни на один запрос (сеть), а не «не нашли»
    private func resolveDetailed(_ song: AppleChartSong) async -> (track: YouTubeTrack?, reachable: Bool) {
        let known: YouTubeTrack? = await MainActor.run { self.resolved[song.id] }
        if let known = known { return (known, true) }

        let primaryArtist = Self.primaryArtist(song.artist)
        let clean = Self.cleanTitle(song.title)
        var queries: [String] = []
        for query in ["\(primaryArtist) \(clean)", "\(song.artist) \(song.title)", "\(clean) \(song.artist)"]
        where !queries.contains(query) {
            queries.append(query)
        }

        var reachable = false
        var loose: [YouTubeTrack] = []
        var best: YouTubeTrack? = nil

        // 1. Песни YouTube Music: сначала «исполнитель + название без feat.», потом полные варианты
        for query in queries {
            var result = await YouTubeService.shared.searchMusicSongs(query: query)
            if result == nil {
                // Сбой сети или лимит — одна повторная попытка
                try? await Task.sleep(nanoseconds: 800_000_000)
                result = await YouTubeService.shared.searchMusicSongs(query: query)
            }
            guard let tracks = result?.tracks else { continue }
            reachable = true
            let top = Array(tracks.prefix(6))
            if let strict = Self.strictMatch(top, for: song) {
                best = strict
                break
            }
            if loose.isEmpty { loose = top }
        }

        // 2. Видео YouTube Music (клипы, если песни в каталоге нет)
        if best == nil, let videos = await YouTubeMusicAPI.search(query: queries[0], scope: .videos) {
            reachable = true
            let top = videos.items.prefix(6).map { $0.youTubeTrack }
            if let strict = Self.strictMatch(top, for: song) {
                best = strict
            } else if loose.isEmpty {
                loose = top
            }
        }

        // 3. Ничего точного — лучшее из найденного (название совпадает, иначе первый результат)
        if best == nil {
            best = Self.bestMatch(loose, for: song)
        }
        guard let found = best else { return (nil, reachable) }

        // Название, исполнитель и обложка — из Apple Music, звук — из YouTube
        let track = YouTubeTrack(
            id: found.id,
            title: song.title,
            uploader: song.artist,
            duration: found.duration > 0 ? found.duration : song.durationSeconds,
            thumbnailUrl: song.artworkURL(size: 1000)?.absoluteString ?? found.thumbnailUrl
        )
        YouTubeService.shared.rememberTrack(track)
        await MainActor.run {
            self.resolved[song.id] = track
            self.scheduleSave()
        }
        return (track, true)
    }

    private static func primaryArtist(_ artist: String) -> String {
        let first = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first ?? artist
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? artist : trimmed
    }

    /// Совпадают и название, и исполнитель
    private static func strictMatch(_ candidates: [YouTubeTrack], for song: AppleChartSong) -> YouTubeTrack? {
        let wantedTitle = AppleMusicCatalog.normalized(cleanTitle(song.title))
        let wantedArtist = AppleMusicCatalog.normalized(primaryArtist(song.artist))
        guard !wantedTitle.isEmpty else { return nil }
        return candidates.first { track in
            let title = AppleMusicCatalog.normalized(cleanTitle(track.display.title))
            let artist = AppleMusicCatalog.normalized(track.display.artist + " " + track.uploader + " " + track.title)
            let titleOK = !title.isEmpty && (title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title)
                || AppleMusicCatalog.normalized(track.title).contains(wantedTitle))
            return titleOK && (wantedArtist.isEmpty || artist.contains(wantedArtist))
        }
    }

    /// Совпадает название (с точностью до «feat.» и ремастеров) и исполнитель; иначе — первый результат
    private static func bestMatch(_ candidates: [YouTubeTrack], for song: AppleChartSong) -> YouTubeTrack? {
        let wantedTitle = AppleMusicCatalog.normalized(cleanTitle(song.title))
        let wantedArtist = AppleMusicCatalog.normalized(song.artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first ?? song.artist)

        func titleMatches(_ track: YouTubeTrack) -> Bool {
            let title = AppleMusicCatalog.normalized(cleanTitle(track.display.title))
            guard !title.isEmpty, !wantedTitle.isEmpty else { return false }
            return title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title)
        }
        func artistMatches(_ track: YouTubeTrack) -> Bool {
            let artist = AppleMusicCatalog.normalized(track.display.artist + " " + track.uploader)
            return wantedArtist.isEmpty || artist.contains(wantedArtist)
        }
        func durationClose(_ track: YouTubeTrack) -> Bool {
            song.durationSeconds == 0 || track.duration == 0 || abs(track.duration - song.durationSeconds) <= 20
        }

        return candidates.first { titleMatches($0) && artistMatches($0) && durationClose($0) }
            ?? candidates.first { titleMatches($0) && artistMatches($0) }
            ?? candidates.first { titleMatches($0) }
            ?? candidates.first
    }

    /// Без «(feat. …)», «[Remastered]» и т.п.
    private static func cleanTitle(_ title: String) -> String {
        var result = title
        for opener in ["(", "["] {
            if let range = result.range(of: opener), range.lowerBound > result.startIndex {
                result = String(result[..<range.lowerBound])
            }
        }
        if let range = result.range(of: " feat.", options: .caseInsensitive) ?? result.range(of: " ft.", options: .caseInsensitive) {
            result = String(result[..<range.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self = self else { return }
            self.saveScheduled = false
            var links = self.resolved
            if links.count > 800 {
                // Оставляем пары для текущих чартов
                let keep = Set(self.cache.values.flatMap { $0.songs.map { $0.id } })
                links = links.filter { keep.contains($0.key) }
                self.resolved = links
            }
            if let data = try? JSONEncoder().encode(links) {
                try? data.write(to: Self.linksURL, options: .atomic)
            }
        }
    }

    // MARK: Запросы к Apple Music API

    private static func fetchChart(for region: AppleChartRegion) async -> (songs: [AppleChartSong], title: String)? {
        do {
            if region.isGlobal {
                let playlistID = (try? await globalPlaylistIDFromCharts()) ?? globalPlaylistID
                let songs = try await playlistSongs(id: playlistID, storefront: region.storefront)
                return (songs, "Топ-100: Мир")
            }

            var songs: [AppleChartSong] = []
            var title = "Топ песен"
            var path: String? = "/v1/catalog/\(region.storefront)/charts?types=songs&limit=50"
            // Две страницы по 50 — топ-100
            for _ in 0..<2 {
                guard let current = path, let json = try await get(current),
                      let results = json["results"] as? [String: Any],
                      let charts = results["songs"] as? [[String: Any]],
                      let chart = charts.first else { break }
                if let name = chart["name"] as? String, !name.isEmpty { title = name }
                songs += parseSongs(chart["data"] as? [[String: Any]] ?? [])
                path = chart["next"] as? String
            }
            return (songs, title)
        } catch {
            return nil
        }
    }

    /// id плейлиста «Топ-100: Мир» из списка дневных чартов
    private static func globalPlaylistIDFromCharts() async throws -> String? {
        guard let json = try await get("/v1/catalog/us/charts?types=playlists&with=dailyGlobalTopCharts&limit=50"),
              let results = json["results"] as? [String: Any] else { return nil }
        let groups = (results["dailyGlobalTopCharts"] as? [[String: Any]] ?? []) + (results["playlists"] as? [[String: Any]] ?? [])
        for group in groups {
            for item in group["data"] as? [[String: Any]] ?? [] {
                let attributes = item["attributes"] as? [String: Any]
                let name = (attributes?["name"] as? String ?? "").lowercased()
                if name.contains("global") || name.contains("мир"), let id = item["id"] as? String {
                    return id
                }
            }
        }
        return nil
    }

    private static func playlistSongs(id: String, storefront: String) async throws -> [AppleChartSong] {
        var songs: [AppleChartSong] = []
        var path: String? = "/v1/catalog/\(storefront)/playlists/\(id)/tracks?limit=100"
        for _ in 0..<2 {
            guard let current = path, let json = try await get(current) else { break }
            songs += parseSongs(json["data"] as? [[String: Any]] ?? [])
            path = json["next"] as? String
            if songs.count >= 100 { break }
        }
        return Array(songs.prefix(100))
    }

    private static func get(_ path: String) async throws -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path) else { return nil }
        let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        return try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
    }

    private static func parseSongs(_ items: [[String: Any]]) -> [AppleChartSong] {
        items.compactMap { item in
            guard (item["type"] as? String) == "songs",
                  let id = item["id"] as? String,
                  let attributes = item["attributes"] as? [String: Any],
                  let title = attributes["name"] as? String,
                  let artist = attributes["artistName"] as? String else { return nil }
            let artwork = attributes["artwork"] as? [String: Any]
            let millis = attributes["durationInMillis"] as? Int ?? 0
            return AppleChartSong(
                id: id,
                title: title,
                artist: artist,
                album: attributes["albumName"] as? String,
                durationSeconds: millis / 1000,
                artworkTemplate: artwork?["url"] as? String
            )
        }
    }
}
