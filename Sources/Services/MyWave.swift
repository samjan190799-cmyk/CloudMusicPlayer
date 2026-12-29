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
    /// Песни, которые человек уже знает: с ♥, из истории, своих плейлистов и медиатеки (для «Незнакомого»)
    var knownSongs = KnownSongs()
    /// Из них — только с ♥
    var favoriteSongs = KnownSongs()
    /// Исполнители, которых волна больше не ставит: много 👎 или попросили ассистента
    var dislikedArtists: Set<String> = []
    /// Исполнители, у которых 👎 больше, чем ♥: ИИ их не предлагает
    var coolArtists: Set<String> = []
    /// Что звучало в последних волнах («исполнитель|название»)
    var recent: Set<String> = []
    /// Ролики песен с ♥ и из истории: с них YouTube подскажет похожее, если промолчат каталоги
    var videos: [String] = []

    var isEmpty: Bool { seeds.isEmpty }
}

/// Песня каталога с жанрами (по ним «Популярное» выбирает хиты под вкус)
struct WaveSong {
    let song: AppleSong
    let genres: [String]
}

extension WaveSong {
    init(_ song: AppleSong) {
        self.init(song: song, genres: song.genres ?? [])
    }
}

/// «Моя волна»: бесконечный поток под вкус. Песни и похожие исполнители — из каталогов (`WaveCatalog`): из Apple Music,
/// а у кого доступа к нему нет — из открытых всем; звук — из YouTube (`AppleSongPlayback`). Молчат каталоги — волна играет
/// запас: свои песни и те, с которыми приходят станции. ♥ и «не нравится» подстраивают следующие песни.
final class MyWave: ObservableObject, EndlessSource {
    static let shared = MyWave()
    static let context = "wave"

    @Published private(set) var isLoading = false
    @Published private(set) var style: WaveStyle

    /// Песни, которые ещё не попали в очередь
    private var pool: [AppleSong] = []
    /// Песни («исполнитель|название»), которые уже звучали или стоят в очереди, по порядку. По id не сравнить:
    /// у одной песни в разных каталогах они разные
    private var queued: [String] = []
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

    /// Сколько ждать каталоги, прежде чем начать с запаса, с. Промолчали — в следующий раз ждём меньше
    private static var startPatience = 7.0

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
        guard !isLoading, !isActive, freshOpening == nil else { return }
        let chosen = style
        let taste = Self.currentTaste()
        let seeds = Self.pickSeeds(from: taste.seeds)
        let songs = await Self.openingSongs(style: taste.isEmpty ? .popular : chosen, seeds: seeds, taste: taste)
        if songs.count < 8, !Task.isCancelled { Self.startPatience = 3 }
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
        let prepared = ready?.songs.filter { $0.isWelcome } ?? []
        let search = Task { () -> [AppleSong] in
            guard prepared.isEmpty else { return prepared }
            return await Self.openingSongs(style: style, seeds: seeds, taste: taste)
        }

        Task { @MainActor [weak self] in
            var songs = await withDeadline(Self.startPatience) { await search.value } ?? []
            Self.startPatience = songs.count < 8 ? 3 : 7
            // Каталоги молчат или отвечают слишком долго: начинаем с того, что под рукой, а найденное встанет следом.
            // Не отвечает поиск YouTube — звук найденного взять негде: тоже начинаем с запаса
            let isSilent = AppleSongPlayback.shared.isSearchSilent
            let isStock = songs.count < 8 || isSilent
            if isStock { songs = WaveBuilder.unique((isSilent ? [] : songs) + Self.stock(style: style, taste: taste, count: 24)) }
            // Музыка ИИ не ждёт: он думает 5–10 с, и его песни встанут следующими. Ждём, только если больше ничего нет
            let suggested = await withDeadline(songs.isEmpty ? 20 : 0.05) { await aiTask.value }
            // Пока подобранное заранее ждало, песню могли услышать или поставить ей ♥
            let quick = Self.unheard(Self.blend(ai: suggested ?? [], catalog: songs), style: style, taste: taste)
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
            self.queued = quick.map(WaveBuilder.songKey)
            self.playedNames = quick.map { "\($0.artist) — \($0.title)" }
            Self.remember(first)
            AudioPlayerManager.shared.isShuffleEnabled = false
            // Крутилка — пока не найдётся звук первой песни
            let spare = isStock ? [] : Self.stock(style: style, taste: taste, count: 4)
            AppleSongPlayback.shared.playFirstAvailable(first, context: Self.context, spare: spare) { isStarted in
                guard self.generation == current else { return }
                self.isLoading = false
                // Ролик первой песни узнали только сейчас, а на нём может стоять ♥
                if isStarted, style == .discover, let track = AudioPlayerManager.shared.currentTrack,
                   PlaylistManager.shared.isTrackFavorite(trackId: track.id) {
                    AudioPlayerManager.shared.nextTrack()
                }
                guard suggested == nil else { return }
                Task { @MainActor in
                    let late = await aiTask.value
                    if self.generation == current { self.putNext(Self.unheard(late, style: style, taste: taste)) }
                }
            }
            await self.fillPool(current, late: isStock ? search : nil, style: style, seeds: Array(seeds.dropFirst(5)), taste: taste)
        }
    }

    /// Музыка уже играет — подбираем остальное: по исполнителям, до которых в начале не дошли, и то, что каталоги
    /// не успели прислать к началу (`late`)
    @MainActor private func fillPool(_ current: Int, late: Task<[AppleSong], Never>?, style: WaveStyle, seeds: [WaveSeed], taste: WaveTaste) async {
        var found = await late?.value ?? []
        if !seeds.isEmpty {
            found += await withDeadline(40) { await WaveBuilder.batch(style: style, seeds: seeds, taste: taste, size: 30) } ?? []
        }
        guard generation == current else { return }
        let new = Self.unheard(WaveBuilder.unique(found.filter { !queued.contains(WaveBuilder.songKey($0)) }), style: style, taste: taste)
        // Начинали с запаса, а каталоги всё-таки ответили: песни под вкус встают сразу за следующей
        if late != nil, new.count >= 8, isActive, !AppleSongPlayback.shared.isSearchSilent {
            pool = []
            putNext(new)
        } else {
            pool = WaveBuilder.arrange(WaveBuilder.unique(pool + new))
        }
    }

    /// YouTube перестал отвечать на поиск. В очереди остаются песни, звук которых уже найден, и запас, а остальные
    /// вернутся, когда поиск заработает: иначе волна натыкалась бы на них и замолкала
    @MainActor func keepKnownSongs() {
        guard isActive else { return }
        let playback = AppleSongPlayback.shared
        let waiting = playback.upcomingSongs
        let known = waiting.filter { playback.resolved[$0.id] != nil }
        guard known.count < waiting.count else { return }
        let unknown = waiting.filter { playback.resolved[$0.id] == nil }
        let keys = unknown.map(WaveBuilder.songKey)
        queued.removeAll { keys.contains($0) }
        pool = WaveBuilder.unique(pool + unknown)
        let taste = Self.currentTaste()
        let spare = fresh(Self.stock(style: taste.isEmpty ? .popular : style, taste: taste, count: 20))
        queued.append(contentsOf: spare.map(WaveBuilder.songKey))
        playback.replaceUpcoming(with: WaveBuilder.arrange(known + spare), context: Self.context)
    }

    /// ИИ ответил, когда музыка уже играет: его песни встают сразу за следующей — её звук уже готов
    private func putNext(_ suggested: [AppleSong]) {
        guard isActive else { return }
        let playback = AppleSongPlayback.shared
        guard !playback.isSearchSilent else {
            pool = WaveBuilder.unique(suggested + pool)
            return
        }
        let waiting = playback.upcomingSongs
        let playing = AudioPlayerManager.shared.currentTrack.flatMap { playback.playingSong(forTrackID: $0.id) }
        let staying = queued + [playing, waiting.first].compactMap { $0 }.map(WaveBuilder.songKey)
        let new = suggested.filter { !staying.contains(WaveBuilder.songKey($0)) }
        guard !new.isEmpty else { return }
        let rest = Self.blend(ai: new, catalog: Array(waiting.dropFirst()) + pool)
        let songs = WaveBuilder.arrangeKeepingOrder(Array(waiting.prefix(1)) + rest)
        let next = Array(songs.prefix(max(waiting.count, 10)))
        pool = Array(songs.dropFirst(next.count))
        queued.append(contentsOf: new.map(WaveBuilder.songKey))
        playedNames.append(contentsOf: new.map { "\($0.artist) — \($0.title)" })
        Self.remember(next)
        playback.replaceUpcoming(with: next, context: Self.context)
    }

    /// Подложить песен в конец, когда очередь подходит к концу
    func addSongs() {
        guard !refilling else { return }
        let isSilent = AppleSongPlayback.shared.isSearchSilent
        if pool.count >= 8, !isSilent {
            pushFromPool()
            return
        }
        var currentTaste = Self.currentTaste()
        currentTaste.recent.formUnion(queued)
        let taste = currentTaste
        let style = taste.isEmpty ? .popular : self.style
        if isSilent {
            push(Array(fresh(Self.stock(style: style, taste: taste, count: 20)).prefix(10)))
            return
        }
        refilling = true
        let current = generation
        let seeds = Self.pickSeeds(from: taste.seeds)
        let useAI = WaveAI.isAvailable && !taste.isEmpty
        let profile = useAI ? WaveAI.profile(taste: taste) : WaveAI.Profile()
        let exclude = playedNames
        // Без срока один зависший запрос остановил бы волну навсегда
        let search = Task { () -> [AppleSong] in
            await withDeadline(40) { () -> [AppleSong]? in
                async let catalog = WaveBuilder.batch(style: style, seeds: seeds, taste: taste, size: 30)
                async let suggested = Self.aiSuggestions(enabled: useAI, style: style, profile: profile, exclude: exclude, count: 20)
                return Self.blend(ai: await suggested, catalog: await catalog)
            } ?? []
        }
        Task { @MainActor [weak self] in
            // Каталоги думают, а музыка вот-вот замолчит — продолжаем запасом, найденное встанет следом
            while await withDeadline(5, { _ = await search.value; return true }) == nil {
                guard let self = self, self.generation == current else { return }
                guard self.isActive, AudioPlayerManager.shared.upNext.count < 3 else { continue }
                if self.pool.isEmpty { self.pool = self.fresh(Self.stock(style: style, taste: taste, count: 20)) }
                self.pushFromPool()
            }
            let found = await search.value
            guard let self = self, self.generation == current else { return }
            self.pool = WaveBuilder.unique(self.pool + self.fresh(Self.unheard(found, style: style, taste: taste)))
            // Каталоги молчат или в них всё уже было — продолжаем тем, что включил бы после этой песни сам YouTube,
            // а если молчит и он — запасом
            if self.pool.isEmpty {
                let near = await WaveBuilder.around([AudioPlayerManager.shared.currentTrack?.id].compactMap { $0 })
                self.pool = Self.unheard(near, style: style, taste: taste)
            }
            guard self.generation == current else { return }
            if self.pool.isEmpty { self.pool = self.fresh(Self.stock(style: style, taste: taste, count: 60)) }
            self.refilling = false
            self.pushFromPool()
        }
    }

    /// Что из найденного ещё не звучало. Всё уже звучало (вкус пока маленький) — то, что звучало давно: волна не кончается
    private func fresh(_ songs: [AppleSong]) -> [AppleSong] {
        let new = songs.filter { !queued.contains(WaveBuilder.songKey($0)) }
        guard new.isEmpty else { return new }
        let recent = Set(queued.suffix(15))
        let old = Dictionary(queued.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        return songs.map { (song: $0, key: WaveBuilder.songKey($0)) }.filter { !recent.contains($0.key) }
            .sorted { (old[$0.key] ?? 0) < (old[$1.key] ?? 0) }.map { $0.song }
    }

    /// «Незнакомое» — только песни, которых человек ещё не знает; через эту проверку проходит всё, что попадает в очередь.
    /// Незнакомых не осталось — те, что он слышал, но без ♥: волна не должна замолчать. Другие характеры берут всё
    static func unheard(_ songs: [AppleSong], style: WaveStyle, taste: WaveTaste) -> [AppleSong] {
        guard style == .discover else { return songs }
        let pairs = AppleSongPlayback.shared.resolved
        func isKnown(_ song: AppleSong, in known: KnownSongs) -> Bool {
            if known.contains(song) { return true }
            // Названия разные, а ролик, которым песня зазвучит, — тот самый
            guard let pair = pairs[song.id] else { return false }
            return known.contains(video: pair.id)
        }
        let new = songs.filter { !isKnown($0, in: taste.knownSongs) }
        return new.isEmpty ? songs.filter { !isKnown($0, in: taste.favoriteSongs) } : new
    }

    /// Песни, которым не нужны ни каталоги, ни подсказки YouTube: свои и те, с которыми на телефон приходят станции, —
    /// ближайшие ко вкусу
    private static func stock(style: WaveStyle, taste: WaveTaste, count: Int) -> [AppleSong] {
        func fit(_ songs: [AppleSong]) -> [AppleSong] {
            RadioSongs.curate(songs.shuffled()).filter { !taste.dislikedArtists.contains(WaveBuilder.artistKey($0.artist)) }
        }
        var own: [AppleSong] = []
        if style != .discover {
            let tracks = favoriteTracks() + ListeningHistory.shared.entries.prefix(100).map { $0.track }
            own = Array(fit(tracks.compactMap(ownSong)).prefix(count / 2))
        }
        var near: [AppleSong] = []
        for (place, station) in RadioStarters.near(taste.seeds).enumerated() {
            near += fit(RadioStarters.songs(for: station)).prefix(count / (place + 1))
        }
        let others = unheard(near, style: style, taste: taste).shuffled().prefix(count - own.count)
        print("MyWave: каталоги молчат, из запаса — своих \(own.count), популярных \(others.count)")
        return WaveBuilder.arrange(WaveBuilder.unique(own + others))
    }

    /// Песня из избранного или истории: звук у неё уже есть
    private static func ownSong(_ track: PlaylistTrack) -> AppleSong? {
        guard let shown = display(track) else { return nil }
        guard let video = Speller.video(of: track) else { return AppleSongPlayback.ownSong(track.toPlayerTrack(), shown: shown) }
        return RadioSongs.song(videoID: video, title: shown.title, artist: shown.artist, seconds: Int(track.duration ?? 0))
    }

    private func pushFromPool() {
        let batch = Array(pool.prefix(10))
        pool.removeFirst(batch.count)
        push(batch)
    }

    private func push(_ batch: [AppleSong]) {
        guard !batch.isEmpty else { return }
        let keys = batch.map(WaveBuilder.songKey)
        queued.removeAll { keys.contains($0) }
        queued.append(contentsOf: keys)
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
        queued = upcoming.map(WaveBuilder.songKey)
        playedNames = upcoming.map { "\($0.artist) — \($0.title)" }
    }

    /// ♥ слышно сразу: следующими встают песни этого исполнителя и похожих на него
    func favoriteChanged(_ song: AppleSong, trackID: String, isFavorite: Bool) {
        guard isFavorite else { return }
        let current = generation
        let taste = Self.currentTaste()
        let style = self.style
        // В запасе может ждать та же песня под другой подписью
        pool = Self.unheard(pool, style: style, taste: taste)
        let key = WaveBuilder.artistKey(song.artist)
        guard let seed = taste.seeds.first(where: { $0.key == key }) else { return }
        Task { @MainActor [weak self] in
            // В «Незнакомом» и похожее — только новое: раньше отсюда приходили песни, у которых уже есть ♥
            let found = await withDeadline(20) {
                await WaveBuilder.batch(style: .favorite, seeds: [seed], taste: taste, size: 8, onlyNew: style == .discover)
            } ?? []
            let similar = Self.unheard(found, style: style, taste: taste)
            guard let self = self, self.generation == current, self.isActive else { return }
            let playback = AppleSongPlayback.shared
            let waiting = playback.upcomingSongs
            let new = similar.filter { !self.queued.contains(WaveBuilder.songKey($0)) }.prefix(6)
            guard !new.isEmpty else { return }
            self.queued.append(contentsOf: new.map(WaveBuilder.songKey))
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

    /// Нашёлся ролик песни, и на нём уже стоит ♥: по названию её не узнали, а песня та самая — в «Незнакомом» ей не место
    func pairFound(_ song: AppleSong, video: String) {
        guard style == .discover, isActive, PlaylistManager.shared.isTrackFavorite(trackId: video) else { return }
        let playback = AppleSongPlayback.shared
        let waiting = playback.upcomingSongs
        let staying = waiting.filter { $0.id != song.id }
        guard staying.count < waiting.count else { return }
        playback.replaceUpcoming(with: staying, context: Self.context)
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
            if seen.insert(WaveBuilder.songKey(song)).inserted {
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
        favoriteTracks().compactMap(display)
    }

    private static func favoriteTracks() -> [PlaylistTrack] {
        PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []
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
        for track in favoriteTracks() {
            guard let shown = display(track) else { continue }
            add(shown.artist, weight: 3)
            taste.favoriteSongs.insert(track, shown: shown)
            taste.knownSongs.insert(track, shown: shown)
        }
        for (index, entry) in ListeningHistory.shared.entries.prefix(400).enumerated() {
            guard let shown = display(entry.track) else { continue }
            // Недавнее весит больше: вкус меняется
            let recency = index < 40 ? 1.5 : 1.0
            add(shown.artist, weight: Double(min(entry.playCount, 6)) * recency)
            taste.knownSongs.insert(entry.track, shown: shown)
        }
        for playlist in PlaylistManager.shared.playlists where playlist.id != PlaylistManager.favoritesUUID {
            for track in playlist.tracks { taste.knownSongs.insert(track) }
        }
        for track in LibraryStore.shared.tracks.prefix(2000) {
            add(track.display.artist, weight: 0.3)
            taste.knownSongs.insert(title: track.title, artist: track.artist ?? "", video: track.source == .youtube ? track.id : nil)
        }

        let opinions = artistOpinions()
        let doubted = Set(opinions.dislikes.keys).union(opinions.banned)
        taste.dislikedArtists = doubted.filter { opinions.isOut($0) }
        taste.coolArtists = doubted.filter { opinions.isOut($0, dislikes: 1) }
        taste.recent = Set(UserDefaults.standard.stringArray(forKey: recentKey) ?? [])
        taste.videos = (favoriteTracks().suffix(60) + ListeningHistory.shared.entries.prefix(60).map { $0.track }).compactMap(Speller.video)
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
        recent.append(contentsOf: songs.map(WaveBuilder.songKey))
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

    static func songKey(_ song: AppleSong) -> String {
        songKey(artist: song.artist, title: song.title)
    }

    /// Без повторов: одна песня приходит из разных каталогов под разными id
    static func unique(_ songs: [AppleSong]) -> [AppleSong] {
        var seen = Set<String>()
        return songs.filter { seen.insert(songKey($0)).inserted }
    }

    private static func hits() async -> [WaveSong] {
        await withDeadline(8) { await WaveCatalog.shared.chartSongs() } ?? []
    }

    /// Что сам YouTube включил бы после этих роликов
    static func around(_ videos: [String]) async -> [AppleSong] {
        let ids = Array(videos.filter { !AppleSongPlayback.isPlaceholder($0) }.prefix(3))
        guard !ids.isEmpty else { return [] }
        let found = await withDeadline(15) { await firstAnswers(to: ids) { await YouTubeChannelAPI.mix(videoID: $0) } } ?? []
        return RadioSongs.curate(found.flatMap { $0 }.filter { !ids.contains($0.id) && RadioSongs.isSong($0) }.map { RadioSongs.song(from: $0) })
    }

    /// Собрать порцию песен под характер волны. У каждой части два источника: каталоги и YouTube открываются не каждой
    /// сети и не в каждой стране. `onlyNew` — без песен, которые человек уже знает («Незнакомое» и так собирается без них)
    static func batch(style: WaveStyle, seeds: [WaveSeed], taste: WaveTaste, size: Int, onlyNew: Bool = false) async -> [AppleSong] {
        let dropsKnown = onlyNew || style == .discover
        // Подписи знакомых песен разбираем, пока отвечают каталоги: потом о них спросят и с главного потока
        if dropsKnown { Task { taste.knownSongs.warmUp() } }
        let catalog = WaveCatalog.shared
        // Чарт страны для «Популярного» — вместе с исполнителями, а не после них
        async let popular = style.mix.chart > 0 ? hits() : []

        // 1. Свои исполнители: их популярные песни и похожие исполнители
        let own = await firstAnswers(to: Array(seeds.prefix(10))) { await catalog.artist($0.name, id: $0.appleID) }
        var seedSongs = own.flatMap { $0.topSongs }
        // Об исполнителях каталоги молчат — их песни есть и в поиске iTunes, но он отвечает по одному
        if seedSongs.isEmpty {
            for seed in seeds.prefix(3) {
                seedSongs += (await withDeadline(4) { await OpenCatalog.shared.appleSongs(by: seed.name) } ?? []).map { WaveSong($0) }
            }
        }
        let similar = own.flatMap { $0.similar.prefix(10) }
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
            similarSongs = await firstAnswers(to: Array(fresh)) { await catalog.artist($0.name, id: $0.id, needsSimilar: false) }.flatMap { $0.topSongs }
            if similarSongs.isEmpty { similarSongs = await around(taste.videos.shuffled()).map { WaveSong($0) } }
        }

        // 3. Чарт страны (для «Популярного» и если больше ничего не нашлось)
        var chartSongs = await popular
        if style.mix.chart == 0, seedSongs.isEmpty, similarSongs.isEmpty { chartSongs = await hits() }
        if !chartSongs.isEmpty {
            let tasteGenres = Dictionary(grouping: (seedSongs + similarSongs).flatMap { $0.genres }, by: { $0 })
                .mapValues { $0.count }
            if !tasteGenres.isEmpty {
                // Хиты в жанрах, которые человек слушает, — вперёд
                chartSongs.sort { lhs, rhs in
                    lhs.genres.reduce(0) { $0 + (tasteGenres[$1] ?? 0) } > rhs.genres.reduce(0) { $0 + (tasteGenres[$1] ?? 0) }
                }
                chartSongs = Array(chartSongs.prefix(40))
            } else if !own.isEmpty {
                // Жанров открытые каталоги не знают — вперёд хиты своих и похожих исполнителей
                let close = seedKeys.union(similar.map { artistKey($0.name) })
                func isClose(_ item: WaveSong) -> Bool { close.contains(artistKey(item.song.artist)) }
                chartSongs = Array((chartSongs.filter(isClose) + chartSongs.filter { !isClose($0) }).prefix(50))
            }
        }

        // Фильтры: «не нравится», уже звучало недавно, для «Незнакомого» — знакомые песни, откуда бы они ни пришли
        func clean(_ list: [WaveSong]) -> [AppleSong] {
            let base = RadioSongs.curate(list.map { $0.song }).filter { song in
                !taste.dislikedArtists.contains(artistKey(song.artist)) && (!dropsKnown || !taste.knownSongs.contains(song))
            }
            // Раньше здесь помнили id песен Apple Music
            let fresh = base.filter { !taste.recent.contains(songKey($0)) && !taste.recent.contains($0.id) }
            // Если свежего мало (небольшой вкус) — разрешаем повторы
            return fresh.count >= 8 ? fresh : base
        }
        let ownPart = clean(seedSongs).shuffled()
        let similarPart = clean(similarSongs).shuffled()
        let chartPart = clean(chartSongs)

        let mix = style.mix
        var picked: [AppleSong] = []
        var perArtist: [String: Int] = [:]
        var taken = Set<String>()

        func take(from list: [AppleSong], count: Int) {
            var added = 0
            for song in list where added < count {
                let key = artistKey(song.artist)
                guard (perArtist[key] ?? 0) < 3, taken.insert(songKey(song)).inserted else { continue }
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

// MARK: - Каталог волны

/// Исполнители, их популярные песни, похожие на них и чарт страны — с кэшем. Сначала спрашиваем Apple Music, а нет к нему
/// доступа, молчит он или не знает исполнителя — каталоги, открытые всем
actor WaveCatalog {
    static let shared = WaveCatalog()

    struct ArtistView {
        let topSongs: [WaveSong]
        let similar: [(id: String, name: String)]
    }

    private var views: [String: (date: Date, view: ArtistView)] = [:]
    private var chart: (date: Date, songs: [WaveSong])? = nil

    /// nil — такого исполнителя не нашли или никто не ответил. `id` — если он уже известен (Apple Music или «dz:…»)
    func artist(_ name: String, id: String? = nil, needsSimilar: Bool = true) async -> ArtistView? {
        let key = id ?? WaveBuilder.artistKey(name)
        if let known = views[key], Date().timeIntervalSince(known.date) < 6 * 3600, !needsSimilar || !known.view.similar.isEmpty {
            return known.view
        }
        var view: ArtistView? = nil
        let isOpenID = id?.hasPrefix(OpenCatalog.prefix) == true
        if AppleAnswers.isOpen, !isOpenID {
            let askedAt = Date()
            let answer = await AppleWave.shared.artist(name, id: id)
            AppleAnswers.note(isAnswered: answer != nil, askedAt: askedAt)
            view = answer
        }
        if view?.topSongs.isEmpty ?? true {
            view = await Self.openArtist(name, id: isOpenID ? id : nil, needsSimilar: needsSimilar) ?? view
        }
        guard let found = view, !found.topSongs.isEmpty || !found.similar.isEmpty else { return nil }
        views[key] = (Date(), found)
        return found
    }

    private static func openArtist(_ name: String, id: String?, needsSimilar: Bool) async -> ArtistView? {
        var known = id
        if known == nil { known = await OpenCatalog.shared.artistID(named: name) }
        guard let number = known else { return nil }
        async let top = OpenCatalog.shared.top(of: number, limit: needsSimilar ? 50 : 25)
        async let similar = needsSimilar ? OpenCatalog.shared.related(to: number) : []
        return ArtistView(topSongs: (await top ?? []).map { WaveSong($0) }, similar: await similar ?? [])
    }

    /// Самые популярные песни страны
    func chartSongs() async -> [WaveSong] {
        if let known = chart, Date().timeIntervalSince(known.date) < 3600 { return known.songs }
        var songs: [WaveSong] = []
        if AppleAnswers.isOpen {
            let askedAt = Date()
            let answer = await AppleWave.shared.chart()
            AppleAnswers.note(isAnswered: answer != nil, askedAt: askedAt)
            songs = answer ?? []
        }
        if songs.isEmpty { songs = await OpenCatalog.shared.popular().map { WaveSong($0) } }
        guard !songs.isEmpty else { return chart?.songs ?? [] }
        chart = (Date(), songs)
        return songs
    }

    /// Страна сменилась («Мой регион»): забываем чарт и подборки прежней страны
    func resetRegion() {
        chart = nil
        views = [:]
    }
}

// MARK: - Каталог Apple Music для волны

/// Запросы волны к Apple Music — для тех, кто дал к нему доступ
actor AppleWave {
    static let shared = AppleWave()

    /// Имя → id исполнителя в Apple Music
    private var artistIDs: [String: String]
    private static let artistIDsKey = "myWaveArtistIDs"
    /// Сколько ждать ответа, с: дольше — спросим открытые каталоги
    private static let patience = 4.0

    init() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.artistIDsKey) as? [String: String] ?? [:]
        // Раньше здесь запоминали и тех, кого не нашли, — навсегда
        artistIDs = saved.filter { !$0.value.isEmpty }
    }

    /// nil — Apple Music не ответил; пустая страница — такого исполнителя в нём нет
    func artist(_ name: String, id: String?) async -> WaveCatalog.ArtistView? {
        let key = WaveBuilder.artistKey(name)
        var known = id ?? artistIDs[key]
        if known == nil {
            var request = MusicCatalogSearchRequest(term: name, types: [Artist.self])
            request.limit = 5
            guard let response = await withDeadline(Self.patience, { [request] in try? await request.response() }) else { return nil }
            let artists = Array(response.artists)
            let match = artists.first { AppleMusicCatalog.normalized($0.name) == key }
                ?? artists.first { artist in
                    let found = AppleMusicCatalog.normalized(artist.name)
                    return !found.isEmpty && (found.hasPrefix(key) || key.hasPrefix(found))
                }
            known = match?.id.rawValue
            if let found = known {
                artistIDs[key] = found
                UserDefaults.standard.set(artistIDs, forKey: Self.artistIDsKey)
            }
        }
        guard let artistID = known else { return WaveCatalog.ArtistView(topSongs: [], similar: []) }
        return await view(artistID: artistID)
    }

    private func view(artistID: String) async -> WaveCatalog.ArtistView? {
        let front = await storefrontCode()
        guard let json = await Self.get("/v1/catalog/\(front)/artists/\(artistID)?views=top-songs,similar-artists") else { return nil }
        let views = ((json["data"] as? [[String: Any]])?.first?["views"] as? [String: Any]) ?? [:]
        let top = (views["top-songs"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let similarItems = (views["similar-artists"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        let similar: [(id: String, name: String)] = similarItems.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = (item["attributes"] as? [String: Any])?["name"] as? String else { return nil }
            return (id, name)
        }
        var topSongs = Self.parseSongs(top)
        if topSongs.isEmpty {
            topSongs = await withDeadline(Self.patience) { await Self.topSongsViaMusicKit(artistID: artistID) } ?? []
        }
        return WaveCatalog.ArtistView(topSongs: topSongs, similar: similar)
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

    /// nil — Apple Music не ответил
    func chart() async -> [WaveSong]? {
        let front = await storefrontCode()
        guard let json = await Self.get("/v1/catalog/\(front)/charts?types=songs&limit=50") else { return nil }
        let charts = (json["results"] as? [String: Any])?["songs"] as? [[String: Any]]
        return Self.parseSongs(charts?.first?["data"] as? [[String: Any]] ?? [])
    }

    private func storefrontCode() async -> String {
        if let chosen = AppleMusicChartsModel.regionOverride, chosen.count == 2 { return chosen }
        return await withDeadline(Self.patience) { await AppleStorefront.code() } ?? "us"
    }

    private static func get(_ path: String) async -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path),
              let response = await withDeadline(patience, { try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response() }) else { return nil }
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
