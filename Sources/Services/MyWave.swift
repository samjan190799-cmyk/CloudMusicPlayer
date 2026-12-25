import Foundation
import MusicKit

/// Характер «Моей волны» (как в Яндекс Музыке)
enum WaveStyle: String, CaseIterable, Identifiable {
    case favorite
    case discover
    case popular

    var id: String { rawValue }

    var title: String {
        switch self {
        case .favorite: return "Любимое"
        case .discover: return "Незнакомое"
        case .popular: return "Популярное"
        }
    }

    var caption: String {
        switch self {
        case .favorite: return "Ваши исполнители и похожие на них"
        case .discover: return "Новые для вас исполнители в вашем стиле"
        case .popular: return "Хиты, которые подходят под ваш вкус"
        }
    }

    /// Доли: песни ваших исполнителей / похожих / из чарта страны
    var mix: (seeds: Double, similar: Double, chart: Double) {
        switch self {
        case .favorite: return (0.65, 0.35, 0)
        case .discover: return (0.1, 0.9, 0)
        case .popular: return (0.3, 0.25, 0.45)
        }
    }
}

/// Исполнитель, на котором строится волна, и его «вес» во вкусе
struct WaveSeed {
    let key: String
    var name: String
    var appleID: String?
    var weight: Double
}

/// Снимок вкуса: избранное, история, подписки, медиатека и отметки «не нравится»
struct WaveTaste {
    var seeds: [WaveSeed] = []
    /// «исполнитель|название» песен, которые человек уже знает (для «Незнакомого»)
    var knownSongs: Set<String> = []
    /// Исполнители, которых волна больше не ставит
    var dislikedArtists: Set<String> = []
    /// Исполнители, у которых 👎 больше, чем ♥: ИИ их не предлагает
    var coolArtists: Set<String> = []
    var recent: Set<String> = []

    var isEmpty: Bool { seeds.isEmpty }
}

/// Песня каталога с жанрами (по ним «Популярное» выбирает хиты под вкус)
struct WaveSong {
    let song: AppleSong
    let genres: [String]
}

/// «Моя волна»: бесконечный поток под вкус. Песни и похожие исполнители — из Apple Music,
/// звук — из YouTube (`AppleSongPlayback`), ♥ и «не нравится» подстраивают следующие песни.
final class MyWave: ObservableObject {
    static let shared = MyWave()
    static let context = "wave"

    @Published private(set) var isLoading = false
    @Published private(set) var style: WaveStyle

    /// Песни, которые ещё не попали в очередь
    private var pool: [AppleSong] = []
    private var queuedIDs: Set<String> = []
    private var refilling = false
    private var generation = 0
    /// Что уже предлагал ИИ и что звучало в волне («исполнитель — название») — чтобы не повторялся
    private var playedNames: [String] = []

    private static let styleKey = "myWaveStyle"
    private static let recentKey = "myWaveRecent"

    private init() {
        style = WaveStyle(rawValue: UserDefaults.standard.string(forKey: Self.styleKey) ?? "") ?? .favorite
        AppleSongPlayback.shared.addNearEndHandler { [weak self] context in
            guard context == Self.context else { return }
            self?.refill()
        }
    }

    /// Волна сейчас в плеере
    var isActive: Bool {
        let playback = AppleSongPlayback.shared
        return playback.playingContext == Self.context && playback.currentTrackInPlayingList
    }

    // MARK: Управление

    func toggle() {
        if isActive, AudioPlayerManager.shared.currentTrack != nil {
            HapticManager.shared.triggerImpact(style: .light)
            AudioPlayerManager.shared.togglePlayPause()
            return
        }
        start()
    }

    func select(_ newStyle: WaveStyle) {
        guard newStyle != style else { return }
        style = newStyle
        UserDefaults.standard.set(newStyle.rawValue, forKey: Self.styleKey)
        // Как в Яндексе: смена характера сразу перестраивает играющую волну (и ту, что ещё собирается)
        if isLoading {
            generation += 1
            isLoading = false
            start()
        } else if isActive {
            start()
        }
    }

    func start() {
        guard !isLoading else { return }
        isLoading = true
        generation += 1
        let current = generation
        HapticManager.shared.triggerImpact(style: .medium)
        let taste = Self.currentTaste()
        let style = taste.isEmpty ? .popular : self.style
        let seeds = Self.pickSeeds(from: taste.seeds)
        // ИИ (ключ из Настроек → ИИ) подбирает песни по избранному — параллельно с подбором по каталогу
        let useAI = WaveAI.isAvailable && !taste.isEmpty
        let profile = useAI ? WaveAI.profile(taste: taste) : WaveAI.Profile()
        playedNames = []
        let startedAt = Date()
        let pending = PendingSongs()
        let aiTask = Task { () -> [AppleSong] in
            let songs = await Self.aiSuggestions(enabled: useAI, style: style, profile: profile, exclude: [], count: 25)
            await pending.set(songs)
            return songs
        }

        Task { [weak self] in
            // Сначала немного исполнителей — чтобы музыка началась быстро, остальное догрузим
            let catalogQuick = await WaveBuilder.batch(style: style, seeds: Array(seeds.prefix(5)), taste: taste, size: 24)
            // Ответа ИИ ждём не дольше ~7 с от начала: дольше — музыка начнётся по каталогу, а песни ИИ встанут следом
            var aiFirst: [AppleSong]? = nil
            if useAI {
                while Date().timeIntervalSince(startedAt) < 7 {
                    if let ready = await pending.get() {
                        aiFirst = ready
                        break
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
            let quick = Self.blend(ai: aiFirst ?? [], catalog: catalogQuick)
            if useAI && aiFirst == nil {
                Task { [weak self] in
                    let late = await aiTask.value
                    await MainActor.run {
                        guard let self = self, self.generation == current else { return }
                        let fresh = late.filter { !self.queuedIDs.contains($0.id) }
                        self.pool.insert(contentsOf: fresh, at: 0)
                    }
                }
            }
            await MainActor.run {
                guard let self = self, self.generation == current else { return }
                guard !quick.isEmpty else {
                    self.isLoading = false
                    AppRouter.shared.showToast("Не получилось собрать волну — проверьте интернет", icon: "exclamationmark.triangle.fill")
                    return
                }
                if taste.isEmpty {
                    AppRouter.shared.showToast("Начнём с популярного — ставьте ♥, и волна подстроится", icon: "sparkles")
                }
                let first = Array(quick.prefix(12))
                self.pool = Array(quick.dropFirst(12))
                self.queuedIDs = Set(quick.map { $0.id })
                self.playedNames = quick.map { "\($0.artist) — \($0.title)" }
                Self.remember(first)
                AudioPlayerManager.shared.isShuffleEnabled = false
                // Крутилка — пока не найдётся звук первой песни
                AppleSongPlayback.shared.playFirstAvailable(first, context: Self.context) { _ in
                    if self.generation == current { self.isLoading = false }
                }
            }
            guard seeds.count > 5 else { return }
            let more = await WaveBuilder.batch(style: style, seeds: Array(seeds.dropFirst(5)), taste: taste, size: 30)
            await MainActor.run {
                guard let self = self, self.generation == current else { return }
                self.pool.append(contentsOf: more.filter { !self.queuedIDs.contains($0.id) })
                self.pool = WaveBuilder.arrange(self.pool)
            }
        }
    }

    /// Подложить песен в конец, когда очередь подходит к концу
    private func refill() {
        guard !refilling else { return }
        if pool.count >= 8 {
            pushFromPool()
            return
        }
        refilling = true
        let current = generation
        var taste = Self.currentTaste()
        taste.recent.formUnion(queuedIDs)
        let style = taste.isEmpty ? .popular : self.style
        let seeds = Self.pickSeeds(from: taste.seeds)
        let useAI = WaveAI.isAvailable && !taste.isEmpty
        let profile = useAI ? WaveAI.profile(taste: taste) : WaveAI.Profile()
        let exclude = playedNames
        Task { [weak self] in
            async let catalog = WaveBuilder.batch(style: style, seeds: seeds, taste: taste, size: 30)
            async let suggested = Self.aiSuggestions(enabled: useAI, style: style, profile: profile, exclude: exclude, count: 20)
            let more = Self.blend(ai: await suggested, catalog: await catalog)
            await MainActor.run {
                guard let self = self else { return }
                self.refilling = false
                guard self.generation == current else { return }
                self.pool.append(contentsOf: more.filter { !self.queuedIDs.contains($0.id) })
                self.pushFromPool()
            }
        }
    }

    private func pushFromPool() {
        let batch = Array(pool.prefix(10))
        guard !batch.isEmpty else { return }
        pool.removeFirst(batch.count)
        batch.forEach { queuedIDs.insert($0.id) }
        playedNames.append(contentsOf: batch.map { "\($0.artist) — \($0.title)" })
        Self.remember(batch)
        AppleSongPlayback.shared.appendToPlayingList(batch, context: Self.context)
    }

    // MARK: ИИ

    /// Песни от ИИ (или пусто, если ИИ нет) — отдельной функцией, чтобы не писать `await` в условном выражении
    private static func aiSuggestions(enabled: Bool, style: WaveStyle, profile: WaveAI.Profile,
                                      exclude: [String], count: Int) async -> [AppleSong] {
        guard enabled else { return [] }
        return await WaveAI.suggestions(style: style, profile: profile, exclude: exclude, count: count)
    }

    /// Две песни от ИИ, одна по каталогу (похожие исполнители, их хиты) — без повторов; один исполнитель не подряд
    static func blend(ai: [AppleSong], catalog: [AppleSong]) -> [AppleSong] {
        guard !ai.isEmpty else { return catalog }
        var result: [AppleSong] = []
        var seen = Set<String>()
        func add(_ song: AppleSong) {
            if seen.insert(WaveBuilder.songKey(artist: song.artist, title: song.title)).inserted {
                result.append(song)
            }
        }
        var aiLeft = ai[...]
        var catalogLeft = catalog[...]
        while !aiLeft.isEmpty || !catalogLeft.isEmpty {
            for _ in 0..<2 { if let song = aiLeft.popFirst() { add(song) } }
            if let song = catalogLeft.popFirst() { add(song) }
        }
        return WaveBuilder.arrangeKeepingOrder(result)
    }

    // MARK: Не нравится

    /// Песне поставили 👎 (`Dislikes`): из запаса уходит она сама, а если исполнителя больше не ставим — и его песни.
    /// true — исполнитель ушёл из волны именно с этой отметкой
    func songDisliked(artistKey: String, removedLikes: Int) -> Bool {
        let dislikes = Dislikes.shared.artistCounts[artistKey] ?? 0
        let likes = Self.favoriteTracks().filter { WaveBuilder.artistKey(Self.display($0)?.artist ?? "") == artistKey }.count
        let isFollowed = Self.followedArtists().contains(artistKey)
        let isOut = !artistKey.isEmpty && Self.outweighs(dislikes: dislikes, likes: likes, isFollowed: isFollowed, atLeast: 2)
        pool.removeAll { song in
            Dislikes.shared.contains(song) || (isOut && WaveBuilder.artistKey(song.artist) == artistKey)
        }
        let wasOut = Self.outweighs(dislikes: dislikes - 1, likes: likes + removedLikes, isFollowed: isFollowed, atLeast: 2)
        return isOut && !wasOut
    }

    /// 👎 ставят в любом плеере, и у любимого исполнителя бывают неудачные песни: он уходит, только если
    /// отметок больше, чем ♥, и на него не подписаны
    private static func outweighs(dislikes: Int, likes: Int, isFollowed: Bool, atLeast: Int) -> Bool {
        dislikes >= atLeast && dislikes > likes && !isFollowed
    }

    private static func favoriteTracks() -> [PlaylistTrack] {
        PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []
    }

    private static func followedArtists() -> Set<String> {
        Set(ArtistFollows.shared.artists.map { WaveBuilder.artistKey($0.name) })
    }

    /// Подписи для вкуса: из Apple Music, если известны; эфир и аудиокниги вкус не показывают
    private static func display(_ track: PlaylistTrack) -> TrackText.Display? {
        guard track.sourceName != "Аудиокниги", !LiveRadio.isLive(track) else { return nil }
        if let info = NowPlayingAppleInfo.shared.cached(for: track.id) {
            return TrackText.Display(title: info.title, artist: info.artist)
        }
        return track.display
    }

    // MARK: Вкус

    /// Снимок вкуса (на главном потоке: читает избранное, историю и подписки)
    static func currentTaste() -> WaveTaste {
        var taste = WaveTaste()
        var seeds: [String: WaveSeed] = [:]

        func add(_ rawArtist: String, appleID: String? = nil, weight: Double) {
            let name = WaveBuilder.primaryArtist(rawArtist)
            let key = WaveBuilder.artistKey(name)
            guard !key.isEmpty, !WaveBuilder.placeholderArtists.contains(key) else { return }
            var seed = seeds[key] ?? WaveSeed(key: key, name: name, appleID: nil, weight: 0)
            seed.weight += weight
            if let appleID = appleID { seed.appleID = appleID }
            seeds[key] = seed
        }

        for artist in ArtistFollows.shared.artists {
            add(artist.name, appleID: artist.id, weight: 6)
        }
        var likes: [String: Int] = [:]
        for track in favoriteTracks() {
            guard let shown = display(track) else { continue }
            add(shown.artist, weight: 3)
            likes[WaveBuilder.artistKey(shown.artist), default: 0] += 1
            taste.knownSongs.insert(WaveBuilder.songKey(artist: shown.artist, title: shown.title))
        }
        for (index, entry) in ListeningHistory.shared.entries.prefix(400).enumerated() {
            guard let shown = display(entry.track) else { continue }
            // Недавнее весит больше: вкус меняется
            let recency = index < 40 ? 1.5 : 1.0
            add(shown.artist, weight: Double(min(entry.playCount, 6)) * recency)
            taste.knownSongs.insert(WaveBuilder.songKey(artist: shown.artist, title: shown.title))
        }
        for track in LibraryStore.shared.tracks.prefix(2000) {
            add(track.display.artist, weight: 0.3)
        }

        let dislikes = Dislikes.shared.artistCounts
        let followed = followedArtists()
        func artists(withDislikes atLeast: Int) -> Set<String> {
            Set(dislikes.filter { key, count in
                outweighs(dislikes: count, likes: likes[key] ?? 0, isFollowed: followed.contains(key), atLeast: atLeast)
            }.keys)
        }
        taste.dislikedArtists = artists(withDislikes: 2)
        taste.coolArtists = artists(withDislikes: 1)
        taste.recent = Set(UserDefaults.standard.stringArray(forKey: recentKey) ?? [])
        taste.seeds = seeds.values
            .filter { !taste.dislikedArtists.contains($0.key) }
            .map { seed in
                // Исполнитель с 👎 звучит реже — тем реже, чем меньше у него ♥
                var adjusted = seed
                if let count = dislikes[seed.key] {
                    adjusted.weight *= 1 - 0.6 * Double(count) / Double(count + (likes[seed.key] ?? 0))
                }
                return adjusted
            }
            .sorted { $0.weight > $1.weight }
        return taste
    }

    /// Главные исполнители + случайные из остальных, чтобы волна не повторялась
    private static func pickSeeds(from seeds: [WaveSeed]) -> [WaveSeed] {
        let top = Array(seeds.prefix(6)).shuffled()
        let rest = Array(seeds.dropFirst(6).prefix(40)).shuffled().prefix(8)
        return top + rest
    }

    /// Запомнить, что уже звучало (чтобы следующие волны были свежими)
    private static func remember(_ songs: [AppleSong]) {
        var recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        recent.append(contentsOf: songs.map { $0.id })
        UserDefaults.standard.set(Array(recent.suffix(300)), forKey: recentKey)
    }
}

// MARK: - Сборка волны

enum WaveBuilder {
    static let placeholderArtists: Set<String> = [
        "", "неизвестныйисполнитель", "unknownartist", "unknown", "variousartists", "youtube",
        "youtubemusic", "радио", "медиатека", "googledrive", "яндексдиск", "telegram", "загрузки"
    ]

    /// Основной исполнитель: «Macan & A.V.G feat. X» → «Macan», «Artist - Topic» → «Artist»
    static func primaryArtist(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: " - Topic", with: "")
        for separator in [" feat.", " feat ", " ft.", " ft ", ", ", " & ", " x ", " и ", " vs.", " vs ", " with "] {
            if let range = name.range(of: separator, options: .caseInsensitive), range.lowerBound > name.startIndex {
                name = String(name[..<range.lowerBound])
            }
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func artistKey(_ artist: String) -> String {
        AppleMusicCatalog.normalized(primaryArtist(artist))
    }

    static func songKey(artist: String, title: String) -> String {
        var clean = title
        if let bracket = clean.firstIndex(where: { $0 == "(" || $0 == "[" }), bracket > clean.startIndex {
            clean = String(clean[..<bracket])
        }
        return artistKey(artist) + "|" + AppleMusicCatalog.normalized(clean)
    }

    /// Собрать порцию песен под характер волны
    static func batch(style: WaveStyle, seeds: [WaveSeed], taste: WaveTaste, size: Int) async -> [AppleSong] {
        let catalog = WaveCatalog.shared
        // 1. Свои исполнители: их популярные песни и похожие исполнители
        var seedSongs: [WaveSong] = []
        var similar: [(id: String, name: String)] = []
        let seedKeys = Set(taste.seeds.map { $0.key })
        await withTaskGroup(of: WaveCatalog.ArtistView?.self) { group in
            for seed in seeds.prefix(10) {
                group.addTask {
                    guard let id = await catalog.artistID(for: seed) else { return nil }
                    return await catalog.view(artistID: id)
                }
            }
            for await view in group {
                guard let view = view else { continue }
                seedSongs.append(contentsOf: view.topSongs)
                similar.append(contentsOf: view.similar)
            }
        }

        // 2. Похожие исполнители, которых нет среди своих (для «Незнакомого» — особенно)
        var similarSongs: [WaveSong] = []
        if style.mix.similar > 0 {
            var seen = Set<String>()
            let fresh = similar
                .filter { !seedKeys.contains(artistKey($0.name)) && !taste.dislikedArtists.contains(artistKey($0.name)) }
                .filter { seen.insert($0.id).inserted }
                .shuffled()
                .prefix(style == .discover ? 10 : 6)
            await withTaskGroup(of: WaveCatalog.ArtistView?.self) { group in
                for artist in fresh {
                    group.addTask { await catalog.view(artistID: artist.id) }
                }
                for await view in group {
                    if let view = view { similarSongs.append(contentsOf: view.topSongs) }
                }
            }
        }

        // 3. Чарт страны (для «Популярного» и если вкус ещё не известен)
        var chartSongs: [WaveSong] = []
        if style.mix.chart > 0 || (seedSongs.isEmpty && similarSongs.isEmpty) {
            chartSongs = await catalog.chartSongs()
            let tasteGenres = Dictionary(grouping: (seedSongs + similarSongs).flatMap { $0.genres }, by: { $0 })
                .mapValues { $0.count }
            if !tasteGenres.isEmpty {
                // Хиты в жанрах, которые человек слушает, — вперёд
                chartSongs.sort { lhs, rhs in
                    lhs.genres.reduce(0) { $0 + (tasteGenres[$1] ?? 0) } > rhs.genres.reduce(0) { $0 + (tasteGenres[$1] ?? 0) }
                }
                chartSongs = Array(chartSongs.prefix(40))
            }
        }

        // Фильтры: «не нравится», уже звучало недавно, для «Незнакомого» — знакомые песни
        func clean(_ list: [WaveSong], dropKnown: Bool) -> [AppleSong] {
            var seen = Set<String>()
            let base = list.map { $0.song }.filter { song in
                !Dislikes.shared.contains(song)
                    && ContentFilter.allows(song)
                    && !taste.dislikedArtists.contains(artistKey(song.artist))
                    && (!dropKnown || !taste.knownSongs.contains(songKey(artist: song.artist, title: song.title)))
                    && seen.insert(song.id).inserted
            }
            let fresh = base.filter { !taste.recent.contains($0.id) }
            // Если свежего мало (небольшой вкус) — разрешаем повторы
            return fresh.count >= 8 ? fresh : base
        }
        let dropKnown = style == .discover
        let ownPart = clean(seedSongs, dropKnown: dropKnown).shuffled()
        let similarPart = clean(similarSongs, dropKnown: dropKnown).shuffled()
        let chartPart = clean(chartSongs, dropKnown: false)

        let mix = style.mix
        var picked: [AppleSong] = []
        var perArtist: [String: Int] = [:]
        var taken = Set<String>()

        func take(from list: [AppleSong], count: Int) {
            var added = 0
            for song in list where added < count {
                let key = artistKey(song.artist)
                guard (perArtist[key] ?? 0) < 3, taken.insert(song.id).inserted else { continue }
                perArtist[key, default: 0] += 1
                picked.append(song)
                added += 1
            }
        }
        take(from: ownPart, count: Int((Double(size) * mix.seeds).rounded()))
        take(from: similarPart, count: Int((Double(size) * mix.similar).rounded()))
        take(from: chartPart, count: Int((Double(size) * mix.chart).rounded()))
        // Где-то не хватило — добираем из остального
        if picked.count < size {
            take(from: similarPart + ownPart + chartPart, count: size - picked.count)
        }
        print("MyWave: \(style.title) — исполнителей \(seeds.count), их песен \(ownPart.count), похожих \(similarPart.count), из чарта \(chartPart.count) → \(picked.count)")
        return arrange(picked)
    }

    /// Не перемешивая, развести подряд идущие песни одного исполнителя
    static func arrangeKeepingOrder(_ songs: [AppleSong]) -> [AppleSong] {
        var remaining = songs
        var result: [AppleSong] = []
        var lastArtists: [String] = []
        while !remaining.isEmpty {
            let index = remaining.firstIndex { !lastArtists.suffix(2).contains(artistKey($0.artist)) } ?? 0
            let song = remaining.remove(at: index)
            result.append(song)
            lastArtists.append(artistKey(song.artist))
        }
        return result
    }

    /// Перемешать так, чтобы один исполнитель не звучал подряд
    static func arrange(_ songs: [AppleSong]) -> [AppleSong] {
        var remaining = songs.shuffled()
        var result: [AppleSong] = []
        var lastArtists: [String] = []
        while !remaining.isEmpty {
            let index = remaining.firstIndex { !lastArtists.suffix(2).contains(artistKey($0.artist)) } ?? 0
            let song = remaining.remove(at: index)
            result.append(song)
            lastArtists.append(artistKey(song.artist))
        }
        return result
    }
}

// MARK: - Каталог Apple Music для волны

/// Запросы к Apple Music с кэшем: id исполнителей, их популярные песни и похожие исполнители, чарт страны
actor WaveCatalog {
    static let shared = WaveCatalog()

    struct ArtistView {
        let topSongs: [WaveSong]
        let similar: [(id: String, name: String)]
    }

    private var storefront: String? = nil
    private var views: [String: (date: Date, view: ArtistView)] = [:]
    private var chart: (date: Date, songs: [WaveSong])? = nil
    /// Имя → id исполнителя в Apple Music («» — не нашли, больше не ищем)
    private var artistIDs: [String: String]

    private static let artistIDsKey = "myWaveArtistIDs"

    init() {
        artistIDs = UserDefaults.standard.dictionary(forKey: Self.artistIDsKey) as? [String: String] ?? [:]
    }

    func artistID(for seed: WaveSeed) async -> String? {
        if let id = seed.appleID { return id }
        if let known = artistIDs[seed.key] { return known.isEmpty ? nil : known }
        var request = MusicCatalogSearchRequest(term: seed.name, types: [Artist.self])
        request.limit = 5
        guard let response = try? await request.response() else { return nil }
        let artists = Array(response.artists)
        let match = artists.first { AppleMusicCatalog.normalized($0.name) == seed.key }
            ?? artists.first { artist in
                let key = AppleMusicCatalog.normalized(artist.name)
                return !key.isEmpty && (key.hasPrefix(seed.key) || seed.key.hasPrefix(key))
            }
        let id = match?.id.rawValue ?? ""
        artistIDs[seed.key] = id
        UserDefaults.standard.set(artistIDs, forKey: Self.artistIDsKey)
        return id.isEmpty ? nil : id
    }

    func view(artistID: String) async -> ArtistView? {
        if let cached = views[artistID], Date().timeIntervalSince(cached.date) < 6 * 3600 {
            return cached.view
        }
        let front = await storefrontCode()
        let json = await Self.get("/v1/catalog/\(front)/artists/\(artistID)?views=top-songs,similar-artists")
        let artistViews = ((json?["data"] as? [[String: Any]])?.first?["views"] as? [String: Any]) ?? [:]
        let top = (artistViews["top-songs"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let similarItems = (artistViews["similar-artists"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let similar: [(id: String, name: String)] = similarItems.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = (item["attributes"] as? [String: Any])?["name"] as? String else { return nil }
            return (id, name)
        }
        var topSongs = Self.parseSongs(top)
        if topSongs.isEmpty {
            topSongs = await Self.topSongsViaMusicKit(artistID: artistID)
        }
        guard !topSongs.isEmpty || !similar.isEmpty else { return nil }
        let view = ArtistView(topSongs: topSongs, similar: similar)
        views[artistID] = (Date(), view)
        return view
    }

    /// Запасной путь: популярные песни исполнителя через MusicKit
    private static func topSongsViaMusicKit(artistID: String) async -> [WaveSong] {
        let request = MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: MusicItemID(artistID))
        guard let base = try? await request.response().items.first,
              let artist = try? await base.with([.topSongs]),
              let songs = artist.topSongs else { return [] }
        return songs.map { song in
            WaveSong(song: AppleSong(song), genres: song.genreNames.filter { $0 != "Music" && $0 != "Музыка" })
        }
    }

    func chartSongs() async -> [WaveSong] {
        if let cached = chart, Date().timeIntervalSince(cached.date) < 3600 {
            return cached.songs
        }
        let front = await storefrontCode()
        guard let json = await Self.get("/v1/catalog/\(front)/charts?types=songs&limit=50"),
              let results = json["results"] as? [String: Any],
              let charts = results["songs"] as? [[String: Any]],
              let first = charts.first else { return chart?.songs ?? [] }
        let songs = Self.parseSongs(first["data"] as? [[String: Any]] ?? [])
        if !songs.isEmpty { chart = (Date(), songs) }
        return songs
    }

    /// Страна сменилась («Мой регион»): забываем чарт и подборки прежней страны
    func resetRegion() {
        chart = nil
        views = [:]
    }

    private func storefrontCode() async -> String {
        if let chosen = AppleMusicChartsModel.regionOverride { return chosen }
        if let storefront = storefront { return storefront }
        let code = (try? await MusicDataRequest.currentCountryCode) ?? UserDefaults.standard.string(forKey: "appleStorefrontCode") ?? "us"
        storefront = code
        return code
    }

    private static func get(_ path: String) async -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path),
              let response = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response() else { return nil }
        return try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]
    }

    private static func parseSongs(_ items: [[String: Any]]) -> [WaveSong] {
        items.compactMap { item in
            guard (item["type"] as? String) == "songs",
                  let id = item["id"] as? String,
                  let attributes = item["attributes"] as? [String: Any],
                  let title = attributes["name"] as? String,
                  let artist = attributes["artistName"] as? String else { return nil }
            let artwork = attributes["artwork"] as? [String: Any]
            let millis = attributes["durationInMillis"] as? Int ?? 0
            let song = AppleSong(
                id: id,
                title: title,
                artist: artist,
                album: attributes["albumName"] as? String,
                durationSeconds: millis / 1000,
                artworkTemplate: artwork?["url"] as? String,
                isExplicit: (attributes["contentRating"] as? String) == "explicit"
            )
            // «Музыка» — общий жанр у всех, по нему не сравниваем
            let genres = (attributes["genreNames"] as? [String] ?? []).filter { $0 != "Music" && $0 != "Музыка" }
            return WaveSong(song: song, genres: genres)
        }
    }
}
