import Foundation

/// Один запуск станции: её плейлисты, план и ответы на ♥ и 👎. Включили другую — у неё свой запуск,
/// и запоздавшие ответы прежней до неё не дойдут. Всё состояние — на главном потоке, в сеть ходят отдельные функции
final class RadioSession {
    let station: RadioStation
    /// На YouTube что-то нашлось, но всё отсеял фильтр содержания
    private(set) var hadSongs = false

    private var mix: RadioMix
    /// Песни с подписями Apple Music: второй раз не ищем
    private var captioned: [String: AppleSong] = [:]

    /// Источники, до которых ещё не дошли: сначала проверенные (`RadioPlaylists`), потом плейлисты из поиска
    private var playlists: [String]
    private var queries: [String]
    /// Редакторские плейлисты станции и песни из них
    private let curated: Set<String>
    private var curatedSongs: Set<String> = []
    /// Все проверенные источники и те из них, что отложены: YouTube их не открыл
    private let trusted: Set<String>
    private var postponed: [String] = []
    /// Сколько ждать YouTube, прежде чем начать с запаса, с. В этой сети он уже промолчал — в следующий раз ждём меньше
    private static var startPatience = 5.0
    /// YouTube открывает поиск, но не редакторские плейлисты: так может быть в некоторых странах
    private static var isCuratedClosed = false
    /// Плейлисты, которые однажды не ответили: пробуем ещё раз, но не бесконечно
    private var retried: Set<String> = []
    /// Для чего уже просили «похожее» (id роликов)
    private var expanded: Set<String> = []
    private var hasChart = false
    /// Что не успело прозвучать в прошлый раз
    private let left: [RadioMemory.Spare]
    private var hasStock = false
    /// Песни запаса, с которыми станция приходит на телефон
    private var stock = Set<String>()
    /// Подписи ждём недолго, а если каталог промолчал — в следующий раз ещё меньше, с
    private var captionPatience = 5.0
    /// Сколько песен подряд оказалось из другого жанра
    private var strangersInRow = 0
    /// Чужие оказались все песни по всем запросам — жанрам Apple Music больше не верим: молчащая станция хуже
    private var ignoresGenres = false
    /// Впереди песни, подобранные по старым правилам (`RadioGuard.version`)
    private var hasOldPlan = false

    private var isWorking = false
    /// Песни, которым только что поставили ♥: загрузить похожее (id роликов)
    private var newLikes: [String] = []
    private var needsNewPlan = false
    /// Пока план подбирался, песня могла уже прозвучать: второй раз подряд она не нужна
    private var lastHeard: [String] = []
    /// Поиск новых песен идёт сам по себе, один за раз; `loading` — его очередной шаг
    private var search: Task<Void, Never>? = nil
    private var loading: Task<Bool, Never>? = nil
    /// Включили другую станцию раньше, чем эта заиграла
    private var isClosed = false

    /// Подкладываем порциями, пока впереди не станет `target` песен
    private static let target = 20
    private static let portion = 10
    /// Сколько ждать один ответ YouTube, с. На медленной сети он приходит не сразу, а без срока мог не прийти никогда
    private static let patience = 30.0

    init(station: RadioStation) {
        self.station = station
        mix = RadioMix(memory: RadioMemoryStore.shared.stations[station.id] ?? RadioMemory(), hidesExplicit: ContentFilter.hidesExplicit)
        left = mix.isOutdated ? [] : mix.memory.next ?? []
        queries = station.youTubeQueries
        let editorial = Self.popularFirst(RadioPlaylists.curated(for: station.id))
        let seeds = RadioPlaylists.seeds(for: station.id).shuffled()
        curated = Set(editorial)
        trusted = Set(editorial + seeds)
        playlists = (Self.isCuratedClosed ? [] : editorial) + seeds
        postponed = Self.isCuratedClosed ? editorial : []
        mix.forgetLikes { !RadioGuard.fits($0.song, on: station) }
    }

    private var isPlaying: Bool {
        RadioPlayer.shared.session === self && AppleSongPlayback.shared.isPlaying(context: station.context)
    }

    /// Станцию только что нажали, её музыки ещё не слышно
    private var isStarting: Bool {
        AppleSongPlayback.shared.playingContext != station.context
    }

    /// Музыка вот-вот замолчит: дослушивают последние песни или листают их одну за другой
    private var isUrgent: Bool {
        !isPlaying || AudioPlayerManager.shared.upNext.count < 4
    }

    func close() {
        isClosed = true
    }

    // MARK: Начало

    /// Первые песни. Музыка начинается, как только их набралось несколько, — остальное подбирается уже под неё. YouTube
    /// отвечает не каждой сети и не сразу: долго его не ждём, начинаем с запаса, а найденное встанет следом
    @MainActor func begin() async -> [AppleSong] {
        let end = Date().addingTimeInterval(30)
        // Станция помнит, что на ней нравилось: пара недавних ♥ — сразу в плане
        let likedIDs = mix.memory.liked.suffix(6).shuffled().prefix(2).map { $0.videoID }
        let liked = Task { @MainActor in _ = await self.expand(likedIDs, isLiked: true) }
        var search = Task { @MainActor in
            await self.findFirst(until: end)
            await liked.value
        }
        var isSearching = await Self.isBusy(search, after: Self.startPatience)
        Self.startPatience = isSearching || hasStock ? 2 : 5
        var ready: [AppleSong] = []
        while ready.count < 4, !isClosed, Date() < end {
            if mix.freshCount < 8 { addStock() }
            let next = await nextSongs(8, after: ready.map { RadioMix.artistKey($0.artist) })
            ready += next
            // Всё, что нашлось, оказалось чужим: берём запас, потом ищем дальше и только потом сдаёмся
            guard next.isEmpty, mix.freshCount == 0, !addStock() else { continue }
            if !isSearching { search = Task { @MainActor in await self.findFirst(until: end) } }
            isSearching = await Self.isBusy(search, after: 8)
            if mix.freshCount == 0 { break }
        }
        return ready
    }

    /// Ищем, пока не наберётся на первые песни
    @MainActor private func findFirst(until end: Date) async {
        while !isClosed, Date() < end, mix.freshCount < 8 {
            guard await loadMore(8) else { return }
        }
    }

    /// Поиск ещё не закончился, хотя его подождали
    private static func isBusy(_ search: Task<Void, Never>, after seconds: Double) async -> Bool {
        await withDeadline(seconds) { await search.value; return true } == nil
    }

    /// Очередь станции вернулась после перезапуска приложения. Чужие песни уходят сразу, подобранные по старым
    /// правилам — как только найдутся новые
    func resume(upcoming: [AppleSong]) {
        let fitting = upcoming.filter { RadioGuard.fits($0, on: station, isChecked: true) }
        if fitting.count < upcoming.count { AppleSongPlayback.shared.replaceUpcoming(with: fitting, context: station.context) }
        mix.reserve(fitting)
        leaveStranger()
        hasOldPlan = mix.isOutdated
        if hasOldPlan { replan() }
    }

    /// Чужой бывает и сама песня, на которой остановились
    private func leaveStranger() {
        let player = AudioPlayerManager.shared
        guard let id = player.currentTrack?.id, let song = AppleSongPlayback.shared.playingSong(forTrackID: id),
              !RadioGuard.fits(song, on: station, isChecked: true) else { return }
        player.skipRestoredTrack()
    }

    /// Память станции стёрли
    func forget() {
        mix.forget()
    }

    // MARK: Что происходит с песнями

    func songStarted(_ song: AppleSong) {
        mix.hear(song)
        lastHeard = (lastHeard + [Self.key(song)]).suffix(10)
        remember()
        // При запуске не было сети — заменяем старые песни сейчас
        if hasOldPlan { replan() }
    }

    /// false — песня не из жанра станции: ♥ на ней станцию не поворачивает
    func songLiked(_ song: AppleSong, videoID: String) -> Bool {
        guard captioned[song.id] != nil || RadioGuard.fits(song, on: station, isChecked: true) else { return false }
        mix.like(song, videoID: videoID)
        remember()
        newLikes.append(videoID)
        work()
        return true
    }

    func songUnliked(_ song: AppleSong, videoID: String) {
        guard mix.unlike(song, videoID: videoID) else { return }
        mix.removeSource(Self.similarID(videoID))
        remember()
        replan()
    }

    /// Возвращает, как отменить отметку («Вернуть»)
    func songDisliked(_ song: AppleSong, videoID: String) -> () -> Void {
        let wasLiked = mix.unlike(song, videoID: videoID)
        mix.removeSource(Self.similarID(videoID))
        mix.dislike(song)
        remember()
        replan()
        return {
            self.mix.undoDislike(song)
            if wasLiked { self.mix.like(song, videoID: videoID) }
            self.remember()
        }
    }

    /// Вкус изменился — песни, которые ещё не звучали, подобрать заново
    func replan() {
        needsNewPlan = true
        work()
    }

    private func remember() {
        var memory = mix.memory
        let spare = mix.spare(30)
        memory.next = spare.count < 8 ? left : spare
        RadioMemoryStore.shared.save(memory, for: station.id)
    }

    private static func key(_ song: AppleSong) -> String {
        WaveBuilder.songKey(artist: song.artist, title: song.title)
    }

    // MARK: Подбор

    /// Держит впереди запас песен. Одна работа за раз: сначала ♥ и 👎 (новый план), потом запас
    func work() {
        guard !isWorking else { return }
        isWorking = true
        Task { @MainActor in
            var misses = 0
            while self.isPlaying, misses < 4 {
                if let videoID = self.newLikes.popLast() {
                    let similar = await self.expand([videoID], isLiked: true)
                    // YouTube мог отказать — ещё попытка: ♥ должно быть слышно
                    if similar == 0 { await self.expand([videoID], isLiked: true) }
                    await self.makeNewPlan(startingWith: Self.similarID(videoID))
                } else if self.needsNewPlan {
                    self.needsNewPlan = false
                    await self.makeNewPlan(startingWith: nil)
                } else if AudioPlayerManager.shared.upNext.count < Self.target {
                    let added = await self.addSongs()
                    misses = added ? 0 : misses + 1
                    // YouTube не ответил — дадим ему передохнуть
                    if !added { try? await Task.sleep(nanoseconds: UInt64(misses) * 1_500_000_000) }
                } else {
                    break
                }
            }
            self.isWorking = false
        }
    }

    @MainActor private func addSongs() async -> Bool {
        let count = await gather(30)
        let songs = notJustHeard(await nextSongs(count, after: queueArtists(AppleSongPlayback.shared.upcomingSongs)))
        guard isPlaying, !songs.isEmpty else {
            mix.release(songs)
            return false
        }
        AppleSongPlayback.shared.appendToPlayingList(songs, context: station.context)
        return true
    }

    /// Чтобы было из чего выбирать. Готовые песни поиска не ждут; нет их — ждём, но не тогда, когда музыка вот-вот замолчит:
    /// YouTube может думать и минуту. Возвращает, сколько песен взять
    @MainActor private func gather(_ wanted: Int) async -> Int {
        guard mix.freshCount < wanted else { return Self.portion }
        let job = search ?? Task { @MainActor in
            _ = await self.loadMore(wanted)
            self.search = nil
        }
        search = job
        while mix.freshCount < 8, await withDeadline(5, { await job.value; return true }) == nil {
            guard isUrgent else { continue }
            addStock()
            break
        }
        // Новое вот-вот придёт — звучавшим очередь не забиваем
        return search == nil ? Self.portion : min(max(mix.freshCount, 3), Self.portion)
    }

    private func notJustHeard(_ songs: [AppleSong]) -> [AppleSong] {
        mix.release(songs.filter { lastHeard.contains(Self.key($0)) })
        return songs.filter { !lastHeard.contains(Self.key($0)) }
    }

    /// ♥ или 👎: песни, которые ещё не звучали, подбираем заново
    @MainActor private func makeNewPlan(startingWith source: String?) async {
        let playback = AppleSongPlayback.shared
        let old = playback.upcomingSongs
        mix.release(old)
        let count = await gather(Self.portion)
        let songs = notJustHeard(await nextSongs(count, after: queueArtists([]), startingWith: source))
        guard isPlaying else { return }
        if songs.isEmpty {
            mix.reserve(old)
        } else {
            playback.replaceUpcoming(with: songs, context: station.context)
            mix.reserve(playback.upcomingSongs)
            hasOldPlan = false
            leaveStranger()
        }
    }

    /// Исполнители, которые прозвучат перед новыми песнями: один и тот же не должен идти подряд
    private func queueArtists(_ upcoming: [AppleSong]) -> [String] {
        let current = AudioPlayerManager.shared.currentTrack.flatMap { AppleSongPlayback.shared.playingSong(forTrackID: $0.id) }
        return ([current].compactMap { $0 } + upcoming).map { RadioMix.artistKey($0.artist) }
    }

    /// Следующие песни плана с подписями каталога. Фильтр содержания может отсеять часть, а то и все
    @MainActor private func nextSongs(_ count: Int, after artists: [String], startingWith source: String? = nil) async -> [AppleSong] {
        let opinions = MyWave.artistOpinions()
        var random = SystemRandomNumberGenerator()
        let picked = mix.take(count, after: artists, startingWith: source, weight: opinions.weight, using: &random)
        // Имена у песен запаса уже точные: пока музыка не заиграла, ради обложек её не задерживаем
        let unknown = picked.filter { captioned[$0.id] == nil && !(isStarting && stock.contains($0.id)) }
        let found = await captions(for: unknown)

        var ready: [AppleSong] = []
        for song in picked {
            let isNew = captioned[song.id] == nil
            let shown = captioned[song.id] ?? found[song.id] ?? song
            guard RadioSongs.isAllowed(shown) else {
                mix.drop(shown)
                continue
            }
            if isNew, !ignoresGenres {
                guard RadioGuard.fits(shown, on: station, original: song, isChecked: curatedSongs.contains(song.id)) else {
                    mix.refuse(shown)
                    strangersInRow += 1
                    continue
                }
                strangersInRow = 0
                mix.approve(song)
            }
            if isNew, mix.isTwin(shown) {
                mix.drop(song, onlyVideo: true)
                continue
            }
            if isNew, let video = RadioSongs.video(of: song) {
                AppleSongPlayback.shared.preset(RadioSongs.track(for: shown, video: video), for: song.id)
            }
            captioned[song.id] = shown
            mix.reserve([shown])
            ready.append(shown)
        }
        if strangersInRow >= 12 {
            // Этот запрос приносит чужое — перейдём к следующему
            strangersInRow = 0
            ignoresGenres = queries.isEmpty
            playlists.removeAll { !trusted.contains($0) }
        }
        return ready
    }

    /// Обложка, название, альбом и пометка Explicit — тем песням, которые нашлись в каталоге: в Apple Music, а без доступа
    /// к нему (или когда он молчит) — в открытых. Долго музыка их не ждёт
    @MainActor private func captions(for songs: [AppleSong]) async -> [String: AppleSong] {
        let unknown = songs.filter { $0.id.hasPrefix(RadioSongs.prefix) }
        guard !unknown.isEmpty, AppleMusicCatalog.isEnabled else { return [:] }
        let asksApple = AppleAnswers.isOpen, askedAt = Date(), isStarting = self.isStarting
        // Открытый каталог отвечает сразу или долго: первую песню он почти не задерживает
        let patience = isStarting && !asksApple ? min(captionPatience, 1) : isUrgent ? min(captionPatience, 2.5) : captionPatience
        let found = await withTaskGroup(of: AppleSong?.self) { group in
            for song in unknown {
                group.addTask {
                    await withDeadline(patience) {
                        guard asksApple else { return await OpenCatalog.shared.caption(for: song, isQuick: isStarting) }
                        guard let apple = await RadioSongs.appleMatch(for: song) else { return nil }
                        return AppleSong(id: song.id, title: apple.title, artist: apple.artist, album: apple.album,
                                         durationSeconds: song.durationSeconds,
                                         artworkTemplate: apple.artworkTemplate ?? song.artworkTemplate,
                                         isExplicit: apple.isExplicit, genres: apple.genres)
                    }
                }
            }
            var found: [String: AppleSong] = [:]
            for await song in group {
                if let song = song { found[song.id] = song }
            }
            return found
        }
        if asksApple, found.isEmpty, unknown.count >= 3 { AppleAnswers.note(isAnswered: false, askedAt: askedAt) }
        captionPatience = found.isEmpty ? 1.5 : 5
        return found
    }

    // MARK: Откуда песни

    /// Чтобы не звучавших песен было не меньше `wanted`. true — они есть или нашлось что-то новое. Одна загрузка за раз:
    /// вторая ждёт первую
    @MainActor private func loadMore(_ wanted: Int) async -> Bool {
        while mix.freshCount < wanted, let current = loading { _ = await current.value }
        guard mix.freshCount < wanted else { return true }
        let task = Task { @MainActor () -> Bool in
            var isFound = await self.findMore()
            if !isFound { isFound = self.addStock() }
            self.loading = nil
            return isFound
        }
        loading = task
        return await task.value
    }

    /// Песни, которые от ответов YouTube не зависят: не прозвучавшие в прошлый раз и те, с которыми станция приходит
    /// на телефон (`RadioStarters`)
    @discardableResult
    @MainActor private func addStock() -> Bool {
        guard !hasStock else { return false }
        hasStock = true
        let starters = RadioStarters.songs(for: station.id)
        stock = Set(starters.map { $0.id })
        curatedSongs.formUnion(stock)
        let songs = RadioSongs.curate(left.map { $0.song } + starters.shuffled())
            .filter { RadioGuard.fits($0, on: station, isChecked: curatedSongs.contains($0.id)) }
        hadSongs = hadSongs || !starters.isEmpty
        // Имена у этих песен уже точные, а обложка придёт и потом
        captionPatience = 1.5
        let count = mix.add(RadioMix.Source(id: "stock", kind: .station, items: songs.map(RadioMix.Item.init)))
        print("RadioSession: «\(station.title)» — YouTube песен не дал, из запаса \(count)")
        return count > 0
    }

    /// Ещё песен: проверенные источники станции, потом плейлисты из поиска, потом похожее на её песни, потом запас,
    /// в крайнем случае — чарты. true — нашлось то, что ещё не звучало
    @MainActor private func findMore() async -> Bool {
        // Плейлисты, где всё уже звучало, листаем не до конца: похожее найдётся быстрее
        for _ in 0..<4 where !playlists.isEmpty || !queries.isEmpty || !postponed.isEmpty {
            if playlists.isEmpty {
                let found = queries.isEmpty ? nil : await findPlaylists()
                if let found = found {
                    queries.removeAll { $0 == found.query }
                    playlists = Self.popularFirst(found.ids)
                } else {
                    // Ни на один запрос не ответили — вернёмся к ним в следующий раз, а пока — к отложенным
                    playlists = postponed
                    postponed = []
                }
                if playlists.isEmpty { break }
            }
            let ids = Array(playlists.prefix(3))
            playlists.removeFirst(ids.count)
            let pages = await loadSources(ids)
            if pages.isEmpty {
                // Нет связи — эти же плейлисты в следующий раз
                let isReachable = await NetworkCheck.isYouTubeReachable()
                if !isReachable {
                    playlists.insert(contentsOf: ids, at: 0)
                    return false
                }
                // Проверенные источники здесь не открываются — отложим их, а музыку найдём поиском
                if !trusted.isDisjoint(with: ids), !queries.isEmpty {
                    postponed = (ids + playlists).filter(trusted.contains)
                    playlists.removeAll(where: trusted.contains)
                    continue
                }
            }
            let answered = Set(pages.map { $0.id })
            playlists += ids.filter { !answered.contains($0) && retried.insert($0).inserted }
            if !curated.isEmpty, !answered.isEmpty { Self.isCuratedClosed = !postponed.isEmpty && answered.isDisjoint(with: curated) }
            if pages.reduce(0, { $0 + addStation($1) }) > 0 { return true }
        }
        // Плейлисты кончились (или YouTube не отвечает на поиск) — музыка вокруг песен, которые в них были
        let seeds = mix.stationSongs.compactMap { RadioSongs.video(of: $0)?.id }.filter { !expanded.contains($0) }.shuffled().prefix(3)
        if await expand(Array(seeds), isLiked: false) > 0 { return true }
        if addStock() { return true }

        guard !hasChart else { return false }
        let songs = await chartSongs()
        hasChart = !songs.isEmpty
        hadSongs = hadSongs || hasChart
        return mix.add(RadioMix.Source(id: "apple", kind: .station, items: songs.map(RadioMix.Item.init))) > 0
    }

    /// Чарты и плейлисты Apple Music, а без доступа к нему — то, что подходит станции в общем чарте страны
    @MainActor private func chartSongs() async -> [AppleSong] {
        if AppleAnswers.isOpen, let songs = await withDeadline(20, { await self.station.appleSongs() }), !songs.isEmpty {
            let fitting = RadioSongs.curate(songs).filter { RadioGuard.fits($0, on: station, isChecked: true) }
            curatedSongs.formUnion(fitting.map { $0.id })
            return fitting
        }
        let country = station.scene == nil ? OpenCatalog.country : "ru"
        let songs = await withDeadline(15) { await OpenCatalog.shared.chart(country) } ?? []
        return RadioSongs.curate(songs).filter { RadioGuard.fits($0, on: station) && (station.scene != nil || $0.genres?.isEmpty == false) }
    }

    /// Плейлисты и «похожее» на опорные песни станции. Пусто — всё равно что отказ: иначе станция перебрала бы так все
    /// источники и сдалась, не дойдя до поиска
    private func loadSources(_ ids: [String]) async -> [Page] {
        let curated = self.curated
        return await Self.load(ids, for: station, isChecked: curated.contains) { id in
            let videos = id.hasPrefix("VL") ? await YouTubeChannelAPI.playlistPage(id: id)?.tracks : await YouTubeChannelAPI.mix(videoID: id)
            return videos?.isEmpty == true ? nil : videos
        }
    }

    private func addStation(_ page: Page) -> Int {
        let isSearch = page.id.hasPrefix("VL") && !curated.contains(page.id)
        // «Miles Davis: Jazz Classics» — один исполнитель, а не жанр
        if isSearch, station.scene == nil, RadioGuard.isOneArtist(page.items.map { $0.artist }) { return 0 }
        if curated.contains(page.id) { curatedSongs.formUnion(page.items.map { $0.song.id }) }
        if !page.id.hasPrefix("VL") { expanded.insert(page.id) }
        return add(page, as: page.id.hasPrefix("VL") ? page.id : Self.similarID(page.id), kind: .station)
    }

    /// Плейлисты по одному из запросов станции. Обычно YouTube отвечает за секунду; молчит три — спрашиваем ещё и другими
    /// словами: отказ (бывает, когда с одного адреса идёт много запросов) может тянуться до 10 с
    @MainActor private func findPlaylists() async -> (query: String, ids: [String])? {
        let queries = self.queries
        let station = self.station
        return await withTaskGroup(of: (query: String, ids: [String])?.self) { group in
            for (index, query) in queries.enumerated() {
                group.addTask {
                    try? await Task.sleep(nanoseconds: UInt64(index) * 3_000_000_000)
                    guard !Task.isCancelled,
                          let found = await withDeadline(Self.patience, { await YouTubeChannelAPI.searchPlaylists(query: query) }) else { return nil }
                    let suited = found.filter { RadioGuard.suits(playlist: $0.title, station) }
                    return (query, (suited.isEmpty ? found : suited).map { $0.id })
                }
            }
            defer { group.cancelAll() }
            for await answer in group {
                if let answer = answer { return answer }
                // Связи нет совсем — другими словами тоже не ответят
                let isReachable = await NetworkCheck.isYouTubeReachable()
                if !isReachable { return nil }
            }
            return nil
        }
    }

    /// Похожее на ролики — как автопродолжение в самом YouTube. Возвращает, сколько нашлось нового
    @discardableResult
    @MainActor private func expand(_ videoIDs: [String], isLiked: Bool) async -> Int {
        let ids = videoIDs.filter { isLiked || !expanded.contains($0) }
        let mixes = await Self.load(ids, for: station) { await YouTubeChannelAPI.mix(videoID: $0) }
        expanded.formUnion(mixes.map { $0.id })
        return mixes.reduce(0) { fresh, similar in
            let source = Self.similarID(similar.id)
            // Похожее могли загрузить раньше, просто в запас, — с ♥ оно важнее
            if isLiked { mix.removeSource(source) }
            return fresh + add(similar, as: source, kind: isLiked ? .liked : .similar)
        }
    }

    private func add(_ page: Page, as source: String, kind: RadioMix.Source.Kind) -> Int {
        hadSongs = hadSongs || page.hadVideos
        return mix.add(RadioMix.Source(id: source, kind: kind, items: page.items))
    }

    private static func similarID(_ videoID: String) -> String {
        "RD" + videoID
    }

    /// Ролики плейлиста или «похожего» и песни из них
    private struct Page {
        let id: String
        let hadVideos: Bool
        let items: [RadioMix.Item]
    }

    /// Сразу несколько ответов YouTube, и тут же — разбор названий и проверка жанра, чтобы не занимать ими главный поток
    private static func load(
        _ ids: [String], for station: RadioStation, isChecked: @escaping (String) -> Bool = { _ in false },
        _ request: @escaping (String) async -> [YouTubeTrack]?
    ) async -> [Page] {
        await firstAnswers(to: ids) { id in
            guard let found = await withDeadline(patience, { await request(id) }) else { return nil }
            let isEditorial = isChecked(id)
            let videos = found.filter { RadioSongs.isSong($0) && RadioGuard.fits(video: $0, on: station, isChecked: isEditorial) }
            let songs = RadioSongs.curate(videos.map(RadioSongs.song)).filter { RadioGuard.fits($0, on: station, isChecked: isEditorial) }
            return Page(id: id, hadVideos: !videos.isEmpty, items: songs.map(RadioMix.Item.init))
        }
    }

    /// Первые в поиске — самые подходящие; внутри каждой четвёрки порядок случайный, чтобы станция начиналась по-разному
    private static func popularFirst(_ ids: [String]) -> [String] {
        stride(from: 0, to: ids.count, by: 4).flatMap { ids[$0..<min($0 + 4, ids.count)].shuffled() }
    }
}
