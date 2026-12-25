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
    /// Исполнители, которых волна больше не ставит: много 👎 или попросили ассистента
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
final class MyWave: ObservableObject, EndlessSource {
    static let shared = MyWave()
    static let context = "wave"

    @Published private(set) var isLoading = false
    @Published private(set) var style: WaveStyle

    /// Песни, которые ещё не попали в очередь
    private var pool: [AppleSong] = []
    /// id песен, которые уже звучали или стоят в очереди, по порядку
    private var queuedIDs: [String] = []
    private var refilling = false
    private var generation = 0
    /// Что уже предлагал ИИ и что звучало в волне («исполнитель — название») — чтобы не повторялся
    private var playedNames: [String] = []

    /// Начало волны, подобранное заранее
    private struct Opening {
        let style: WaveStyle
        let seeds: [WaveSeed]
        let songs: [AppleSong]
        let date = Date()
    }
    private var opening: Opening? = nil

    private static let styleKey = "myWaveStyle"
    private static let recentKey = "myWaveRecent"

    private init() {
        style = WaveStyle(rawValue: UserDefaults.standard.string(forKey: Self.styleKey) ?? "") ?? .favorite
    }

    /// Волна сейчас в плеере
    var isActive: Bool {
        AppleSongPlayback.shared.isPlaying(context: Self.context)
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

    /// Открыта главная — первые песни подбираем заранее: нажали «Мою волну» — музыка идёт сразу
    @MainActor func prepare() async {
        guard AppleCatalog.isAvailable, !isLoading, !isActive, freshOpening == nil else { return }
        let chosen = style
        let taste = Self.currentTaste()
        let seeds = Self.pickSeeds(from: taste.seeds)
        let songs = await Self.openingSongs(style: taste.isEmpty ? .popular : chosen, seeds: seeds, taste: taste)
        // Пока подбирали, волну уже включили или главную закрыли
        guard !songs.isEmpty, !Task.isCancelled, !isLoading, !isActive else { return }
        opening = Opening(style: chosen, seeds: seeds, songs: songs)
        AppleSongPlayback.shared.prefetch(songs, limit: 3)
    }

    /// Подобранное заранее ещё годится: характер волны тот же, прошло меньше часа
    private var freshOpening: Opening? {
        opening.flatMap { $0.style == style && Date().timeIntervalSince($0.date) < 3600 ? $0 : nil }
    }

    /// Песни для начала: немного исполнителей — чтобы музыка началась быстро, остальных догрузим
    private static func openingSongs(style: WaveStyle, seeds: [WaveSeed], taste: WaveTaste) async -> [AppleSong] {
        await withDeadline(30) {
            await WaveBuilder.batch(style: style, seeds: Array(seeds.prefix(5)), taste: taste, size: 24)
        } ?? []
    }

    func start() {
        guard !isLoading else { return }
        isLoading = true
        refilling = false
        generation += 1
        let current = generation
        HapticManager.shared.triggerImpact(style: .medium)
        let taste = Self.currentTaste()
        let style = taste.isEmpty ? .popular : self.style
        // Подбирали, когда о вкусе ещё ничего не знали, а теперь знаем, — подбираем заново
        let ready = freshOpening.flatMap { $0.seeds.isEmpty == taste.isEmpty ? $0 : nil }
        opening = nil
        let seeds = ready?.seeds ?? Self.pickSeeds(from: taste.seeds)
        // ИИ (ключ из Настроек → ИИ) подбирает песни по избранному — параллельно с подбором по каталогу
        let useAI = WaveAI.isAvailable && !taste.isEmpty
        let profile = useAI ? WaveAI.profile(taste: taste) : WaveAI.Profile()
        playedNames = []
        let aiTask = Task { await Self.aiSuggestions(enabled: useAI, style: style, profile: profile, exclude: [], count: 25) }

        Task { [weak self] in
            var catalog = ready?.songs.filter { $0.isWelcome } ?? []
            if catalog.isEmpty { catalog = await Self.openingSongs(style: style, seeds: seeds, taste: taste) }
            // Музыка ИИ не ждёт: он думает 5–10 с, и его песни встанут следующими. Ждём, только если каталог ничего не дал
            let suggested = await withDeadline(catalog.isEmpty ? 20 : 0.05) { await aiTask.value }
            let quick = Self.blend(ai: suggested ?? [], catalog: catalog)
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
                self.queuedIDs = quick.map { $0.id }
                self.playedNames = quick.map { "\($0.artist) — \($0.title)" }
                Self.remember(first)
                AudioPlayerManager.shared.isShuffleEnabled = false
                // Крутилка — пока не найдётся звук первой песни
                AppleSongPlayback.shared.playFirstAvailable(first, context: Self.context) { _ in
                    guard self.generation == current else { return }
                    self.isLoading = false
                    guard suggested == nil else { return }
                    Task { @MainActor in
                        let late = await aiTask.value
                        if self.generation == current { self.putNext(late) }
                    }
                }
            }
            guard seeds.count > 5 else { return }
            let more = await withDeadline(40) {
                await WaveBuilder.batch(style: style, seeds: Array(seeds.dropFirst(5)), taste: taste, size: 30)
            } ?? []
            await MainActor.run {
                guard let self = self, self.generation == current else { return }
                self.pool.append(contentsOf: more.filter { !self.queuedIDs.contains($0.id) })
                self.pool = WaveBuilder.arrange(self.pool)
            }
        }
    }

    /// ИИ ответил, когда музыка уже играет: его песни встают сразу за следующей — её звук уже готов
    private func putNext(_ suggested: [AppleSong]) {
        guard isActive else { return }
        let playback = AppleSongPlayback.shared
        let waiting = playback.upcomingSongs
        let playing = AudioPlayerManager.shared.currentTrack.flatMap { playback.playingSong(forTrackID: $0.id) }
        let staying = Set(([playing, waiting.first].compactMap { $0 }).map { WaveBuilder.songKey(artist: $0.artist, title: $0.title) })
        let new = suggested.filter { song in
            !queuedIDs.contains(song.id) && !staying.contains(WaveBuilder.songKey(artist: song.artist, title: song.title))
        }
        guard !new.isEmpty else { return }
        let rest = Self.blend(ai: new, catalog: Array(waiting.dropFirst()) + pool)
        let songs = WaveBuilder.arrangeKeepingOrder(Array(waiting.prefix(1)) + rest)
        let next = Array(songs.prefix(max(waiting.count, 10)))
        pool = Array(songs.dropFirst(next.count))
        queuedIDs.append(contentsOf: new.map { $0.id })
        playedNames.append(contentsOf: new.map { "\($0.artist) — \($0.title)" })
        Self.remember(next)
        playback.replaceUpcoming(with: next, context: Self.context)
    }

    /// Подложить песен в конец, когда очередь подходит к концу
    func addSongs() {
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
        Task { @MainActor [weak self] in
            // Без срока один зависший запрос остановил бы волну навсегда
            let more = await withDeadline(40) { () -> [AppleSong]? in
                async let catalog = WaveBuilder.batch(style: style, seeds: seeds, taste: taste, size: 30)
                async let suggested = Self.aiSuggestions(enabled: useAI, style: style, profile: profile, exclude: exclude, count: 20)
                return Self.blend(ai: await suggested, catalog: await catalog)
            } ?? []
            guard let self = self, self.generation == current else { return }
            self.pool.append(contentsOf: self.fresh(more))
            if self.pool.isEmpty { self.pool = await Self.similarOnYouTube() }
            guard self.generation == current else { return }
            self.refilling = false
            self.pushFromPool()
        }
    }

    /// Что из найденного ещё не звучало. Всё уже звучало (вкус пока маленький) — то, что звучало давно: волна не кончается
    private func fresh(_ songs: [AppleSong]) -> [AppleSong] {
        let new = songs.filter { !queuedIDs.contains($0.id) }
        guard new.isEmpty else { return new }
        let recent = Set(queuedIDs.suffix(15))
        let old = Dictionary(queuedIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        return songs.filter { !recent.contains($0.id) }.sorted { (old[$0.id] ?? 0) < (old[$1.id] ?? 0) }
    }

    /// Каталог молчит или в нём всё уже было — продолжаем тем, что включил бы после этой песни сам YouTube
    @MainActor private static func similarOnYouTube() async -> [AppleSong] {
        guard let track = AudioPlayerManager.shared.currentTrack, !AppleSongPlayback.isPlaceholder(track.id),
              let videos = await withDeadline(15, { await YouTubeChannelAPI.mix(videoID: track.id) }) else { return [] }
        let songs = videos.filter { $0.id != track.id && RadioSongs.isSong($0) }.map { (video: $0, song: RadioSongs.song(from: $0)) }
        songs.forEach { AppleSongPlayback.shared.preset(RadioSongs.track(for: $0.song, video: $0.video), for: $0.song.id) }
        return RadioSongs.curate(songs.map { $0.song })
    }

    private func pushFromPool() {
        let batch = Array(pool.prefix(10))
        guard !batch.isEmpty else { return }
        pool.removeFirst(batch.count)
        let ids = Set(batch.map { $0.id })
        queuedIDs.removeAll { ids.contains($0) }
        queuedIDs.append(contentsOf: batch.map { $0.id })
        playedNames.append(contentsOf: batch.map { "\($0.artist) — \($0.title)" })
        Self.remember(batch)
        AppleSongPlayback.shared.appendToPlayingList(batch, context: Self.context)
    }

    // MARK: Пока играет

    /// Волна запоминает песни раньше — когда ставит их в очередь
    func songStarted(_ song: AppleSong) {}

    /// Очередь волны вернулась после перезапуска приложения
    func restore(context: String, upcoming: [AppleSong]) {
        generation += 1
        refilling = false
        pool = []
        queuedIDs = upcoming.map { $0.id }
        playedNames = upcoming.map { "\($0.artist) — \($0.title)" }
    }

    /// ♥ слышно сразу: следующими встают песни этого исполнителя и похожих на него
    func favoriteChanged(_ song: AppleSong, trackID: String, isFavorite: Bool) {
        guard isFavorite else { return }
        let current = generation
        let taste = Self.currentTaste()
        let key = WaveBuilder.artistKey(song.artist)
        guard let seed = taste.seeds.first(where: { $0.key == key }) else { return }
        Task { @MainActor [weak self] in
            let similar = await withDeadline(20) {
                await WaveBuilder.batch(style: .favorite, seeds: [seed], taste: taste, size: 8)
            } ?? []
            guard let self = self, self.generation == current, self.isActive else { return }
            let playback = AppleSongPlayback.shared
            let waiting = playback.upcomingSongs
            let new = similar.filter { !self.queuedIDs.contains($0.id) }.prefix(6)
            guard !new.isEmpty else { return }
            self.queuedIDs.append(contentsOf: new.map { $0.id })
            Self.remember(Array(new))
            // Через одну с тем, что уже ждало: один исполнитель не должен звучать подряд
            var songs: [AppleSong] = []
            for index in 0..<max(new.count, waiting.count) {
                if new.indices.contains(index) { songs.append(new[index]) }
                if waiting.indices.contains(index) { songs.append(waiting[index]) }
            }
            playback.replaceUpcoming(with: WaveBuilder.arrangeKeepingOrder(songs), context: Self.context)
        }
    }

    func tasteChanged() {
        opening = nil
        pool.removeAll { !$0.isWelcome }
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
        var opinions = Self.artistOpinions()
        let isOut = !artistKey.isEmpty && opinions.isOut(artistKey)
        opening = nil
        pool.removeAll { song in
            Dislikes.shared.contains(song) || (isOut && WaveBuilder.artistKey(song.artist) == artistKey)
        }
        opinions.dislikes[artistKey, default: 1] -= 1
        opinions.likes[artistKey, default: 0] += removedLikes
        return isOut && !opinions.isOut(artistKey)
    }

    /// Песни с ♥, свежие в конце
    static func favorites() -> [TrackText.Display] {
        (PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []).compactMap(display)
    }

    /// ♥, подписки, 👎 и просьбы ассистенту по исполнителям (на главном потоке)
    static func artistOpinions() -> ArtistOpinions {
        var opinions = ArtistOpinions(dislikes: Dislikes.shared.artistCounts)
        opinions.banned = Set(MusicMemory.shared.artists(.ban).map(WaveBuilder.artistKey))
        for song in favorites() {
            opinions.likes[WaveBuilder.artistKey(song.artist), default: 0] += 1
        }
        opinions.favorites = Set((MusicMemory.shared.artists(.love) + ArtistFollows.shared.artists.map { $0.name }).map(WaveBuilder.artistKey))
        return opinions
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
        for name in MusicMemory.shared.artists(.love) {
            add(name, weight: 6)
        }
        for song in favorites() {
            add(song.artist, weight: 3)
            taste.knownSongs.insert(WaveBuilder.songKey(artist: song.artist, title: song.title))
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

        let opinions = artistOpinions()
        let doubted = Set(opinions.dislikes.keys).union(opinions.banned)
        taste.dislikedArtists = doubted.filter { opinions.isOut($0) }
        taste.coolArtists = doubted.filter { opinions.isOut($0, dislikes: 1) }
        taste.recent = Set(UserDefaults.standard.stringArray(forKey: recentKey) ?? [])
        taste.seeds = seeds.values
            .filter { !taste.dislikedArtists.contains($0.key) }
            .map { seed in
                // Исполнитель с 👎 звучит реже — тем реже, чем меньше у него ♥
                var adjusted = seed
                if let count = opinions.dislikes[seed.key] {
                    adjusted.weight *= 1 - 0.6 * Double(count) / Double(count + (opinions.likes[seed.key] ?? 0))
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

    private static let artistSeparators = [" feat.", " feat ", " ft.", " ft ", ", ", " & ", " x ", " и ", " vs.", " vs ", " with "]

    /// Все, кто назван исполнителями: «Macan & A.V.G feat. X» → Macan, A.V.G и X
    static func artists(in raw: String) -> [String] {
        var text = raw.replacingOccurrences(of: " - Topic", with: "")
        for separator in artistSeparators {
            text = text.replacingOccurrences(of: separator, with: "\u{1F}", options: .caseInsensitive)
        }
        return text.components(separatedBy: "\u{1F}").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Основной исполнитель: «Macan & A.V.G feat. X» → «Macan», «Artist - Topic» → «Artist»
    static func primaryArtist(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: " - Topic", with: "")
        for separator in artistSeparators {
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
        // Чарт страны для «Популярного» — вместе с исполнителями, а не после них
        async let hits = style.mix.chart > 0 ? catalog.chartSongs() : []

        // 1. Свои исполнители: их популярные песни и похожие исполнители
        let own = await firstAnswers(to: Array(seeds.prefix(10))) { seed -> WaveCatalog.ArtistView? in
            guard let id = await catalog.artistID(for: seed) else { return nil }
            return await catalog.view(artistID: id)
        }
        let seedSongs = own.flatMap { $0.topSongs }
        let similar = own.flatMap { $0.similar }
        let seedKeys = Set(taste.seeds.map { $0.key })

        // 2. Похожие исполнители, которых нет среди своих (для «Незнакомого» — особенно)
        var similarSongs: [WaveSong] = []
        if style.mix.similar > 0 {
            var seen = Set<String>()
            let fresh = similar
                .filter { !seedKeys.contains(artistKey($0.name)) && !taste.dislikedArtists.contains(artistKey($0.name)) }
                .filter { seen.insert($0.id).inserted }
                .shuffled()
                .prefix(style == .discover ? 10 : 6)
            similarSongs = await firstAnswers(to: Array(fresh)) { await catalog.view(artistID: $0.id) }.flatMap { $0.topSongs }
        }

        // 3. Чарт страны (для «Популярного» и если больше ничего не нашлось)
        var chartSongs = await hits
        if chartSongs.isEmpty, seedSongs.isEmpty, similarSongs.isEmpty { chartSongs = await catalog.chartSongs() }
        if !chartSongs.isEmpty {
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
                song.isWelcome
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
        guard let response = await withDeadline(10, { [request] in try? await request.response() }) else { return nil }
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
        return await AppleStorefront.code() ?? "us"
    }

    private static func get(_ path: String) async -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path),
              let response = await withDeadline(10, { try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response() }) else { return nil }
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
