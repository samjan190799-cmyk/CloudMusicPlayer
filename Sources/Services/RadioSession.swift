import Foundation

/// Один запуск станции: её плейлисты, план и ответы на ♥ и 👎. Включили другую — у неё свой запуск,
/// и запоздавшие ответы прежней до неё не дойдут. Всё состояние — на главном потоке, в сеть ходят отдельные функции
final class RadioSession {
    let station: RadioStation
    /// На YouTube что-то нашлось, но всё отсеял фильтр содержания
    private(set) var hadSongs = false

    private var mix: RadioMix
    /// Ролики, из которых взяты песни: id песни → ролик
    private var videos: [String: YouTubeTrack] = [:]
    /// Песни с подписями Apple Music: второй раз не ищем
    private var captioned: [String: AppleSong] = [:]

    /// Запросы и плейлисты, до которых ещё не дошли
    private var queries: [String]
    private var playlists: [String] = []
    /// Плейлисты, которые однажды не ответили: пробуем ещё раз, но не бесконечно
    private var retried: Set<String> = []
    /// Для чего уже просили «похожее» (id роликов)
    private var expanded: Set<String> = []
    private var hasAppleSongs = false

    private var isWorking = false
    /// Песни, которым только что поставили ♥: загрузить похожее (id роликов)
    private var newLikes: [String] = []
    private var needsNewPlan = false

    /// Подкладываем порциями, пока впереди не станет `target` песен
    private static let target = 20
    private static let portion = 10
    /// Сколько ждать один ответ YouTube, с. На медленной сети он приходит не сразу, а без срока мог не прийти никогда
    private static let patience = 30.0

    init(station: RadioStation) {
        self.station = station
        mix = RadioMix(memory: RadioMemoryStore.shared.stations[station.id] ?? RadioMemory(), hidesExplicit: ContentFilter.hidesExplicit)
        queries = station.youTubeQueries
    }

    private var isPlaying: Bool {
        RadioPlayer.shared.session === self && AppleSongPlayback.shared.isPlaying(context: station.context)
    }

    // MARK: Начало

    /// Первые песни. Музыка начинается, как только их набралось несколько, — остальное подбирается уже под неё
    @MainActor func begin() async -> [AppleSong] {
        let started = Date()
        // Станция помнит, что на ней нравилось: пара недавних ♥ — сразу в плане, но долго музыка их не ждёт
        let likedIDs = mix.memory.liked.suffix(6).shuffled().prefix(2).map { $0.videoID }
        async let liked = withDeadline(8) { await self.expand(likedIDs, isLiked: true) }
        async let found = loadMore()
        _ = await (liked, found)
        var ready: [AppleSong] = []
        repeat {
            var hasMore = true
            if mix.freshCount < 8 { hasMore = await loadMore() }
            let next = await nextSongs(8, after: ready.map { WaveBuilder.artistKey($0.artist) })
            if next.isEmpty && !hasMore { break }
            ready += next
        } while ready.count < 4 && Date().timeIntervalSince(started) < 20
        return ready
    }

    /// Очередь станции вернулась после перезапуска приложения
    func resume(upcoming: [AppleSong]) {
        mix.reserve(upcoming)
    }

    /// Память станции стёрли
    func forget() {
        mix.forget()
    }

    // MARK: Что происходит с песнями

    func songStarted(_ song: AppleSong) {
        mix.hear(song)
        remember()
    }

    func songLiked(_ song: AppleSong, videoID: String) {
        mix.like(song, videoID: videoID)
        remember()
        newLikes.append(videoID)
        work()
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
        RadioMemoryStore.shared.save(mix.memory, for: station.id)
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
        if mix.freshCount < 30 { _ = await loadMore() }
        let songs = await nextSongs(Self.portion, after: queueArtists(AppleSongPlayback.shared.upcomingSongs))
        guard isPlaying, !songs.isEmpty else {
            mix.release(songs)
            return false
        }
        AppleSongPlayback.shared.appendToPlayingList(songs, context: station.context)
        return true
    }

    /// ♥ или 👎: песни, которые ещё не звучали, подбираем заново
    @MainActor private func makeNewPlan(startingWith source: String?) async {
        let playback = AppleSongPlayback.shared
        let old = playback.upcomingSongs
        mix.release(old)
        if mix.freshCount < 30 { _ = await loadMore() }
        let songs = await nextSongs(Self.portion, after: queueArtists([]), startingWith: source)
        guard isPlaying else { return }
        if songs.isEmpty {
            mix.reserve(old)
        } else {
            playback.replaceUpcoming(with: songs, context: station.context)
            mix.reserve(playback.upcomingSongs)
        }
    }

    /// Исполнители, которые прозвучат перед новыми песнями: один и тот же не должен идти подряд
    private func queueArtists(_ upcoming: [AppleSong]) -> [String] {
        let current = AudioPlayerManager.shared.currentTrack.flatMap { AppleSongPlayback.shared.playingSong(forTrackID: $0.id) }
        return ([current].compactMap { $0 } + upcoming).map { WaveBuilder.artistKey($0.artist) }
    }

    /// Следующие песни плана с подписями Apple Music. Фильтр содержания может отсеять часть, а то и все
    @MainActor private func nextSongs(_ count: Int, after artists: [String], startingWith source: String? = nil) async -> [AppleSong] {
        let opinions = MyWave.artistOpinions()
        var random = SystemRandomNumberGenerator()
        let picked = mix.take(count, after: artists, startingWith: source, weight: opinions.weight, using: &random)
        let unknown = picked.filter { captioned[$0.id] == nil }
        let found = await Self.captions(for: unknown)

        var ready: [AppleSong] = []
        for song in picked {
            let isNew = captioned[song.id] == nil
            let shown = captioned[song.id] ?? found[song.id] ?? song
            guard RadioSongs.isAllowed(shown) else {
                mix.drop(shown)
                continue
            }
            if isNew, mix.isTwin(shown) {
                mix.drop(song, onlyVideo: true)
                continue
            }
            if isNew, let video = videos[song.id] {
                AppleSongPlayback.shared.preset(RadioSongs.track(for: shown, video: video), for: song.id)
            }
            captioned[song.id] = shown
            mix.reserve([shown])
            ready.append(shown)
        }
        return ready
    }

    /// Обложка, название, альбом и пометка Explicit из Apple Music — тем песням, которые там нашлись
    private static func captions(for songs: [AppleSong]) async -> [String: AppleSong] {
        guard AppleMusicCatalog.isActive else { return [:] }
        return await withTaskGroup(of: AppleSong?.self) { group in
            for song in songs where song.id.hasPrefix(RadioSongs.prefix) {
                group.addTask {
                    guard let apple = await RadioSongs.appleMatch(for: song) else { return nil }
                    return AppleSong(id: song.id, title: apple.title, artist: apple.artist, album: apple.album,
                                     durationSeconds: song.durationSeconds,
                                     artworkTemplate: apple.artworkTemplate ?? song.artworkTemplate,
                                     isExplicit: apple.isExplicit)
                }
            }
            var found: [String: AppleSong] = [:]
            for await song in group {
                if let song = song { found[song.id] = song }
            }
            return found
        }
    }

    // MARK: Откуда песни

    /// Ещё песен в запас: следующие плейлисты станции, потом похожее на её песни, в крайнем случае — чарты Apple Music.
    /// true — нашлось то, что ещё не звучало
    @MainActor private func loadMore() async -> Bool {
        // Плейлисты, где всё уже звучало, листаем не до конца: похожее найдётся быстрее
        for _ in 0..<4 where !playlists.isEmpty || !queries.isEmpty {
            if playlists.isEmpty {
                // Ни на один запрос не ответили — вернёмся к ним в следующий раз
                guard let found = await findPlaylists() else { break }
                queries.removeAll { $0 == found.query }
                playlists = Self.popularFirst(found.ids)
            }
            let ids = Array(playlists.prefix(3))
            playlists.removeFirst(ids.count)
            let pages = await Self.load(ids) { await YouTubeChannelAPI.playlistPage(id: $0)?.tracks }
            if pages.isEmpty {
                // Нет связи — эти же плейлисты в следующий раз
                let isReachable = await NetworkCheck.isYouTubeReachable()
                if !isReachable {
                    playlists.insert(contentsOf: ids, at: 0)
                    return false
                }
            }
            let answered = Set(pages.map { $0.id })
            playlists += ids.filter { !answered.contains($0) && retried.insert($0).inserted }
            if pages.reduce(0, { $0 + add($1, as: $1.id, kind: .station) }) > 0 { return true }
        }
        // Плейлисты кончились (или YouTube не отвечает на поиск) — музыка вокруг песен, которые в них были
        let seeds = mix.stationSongs.compactMap { videos[$0.id]?.id }.filter { !expanded.contains($0) }.shuffled().prefix(3)
        if await expand(Array(seeds), isLiked: false) > 0 { return true }

        guard !hasAppleSongs else { return false }
        let songs = await withDeadline(20) { await self.station.appleSongs() } ?? []
        hasAppleSongs = !songs.isEmpty
        hadSongs = hadSongs || hasAppleSongs
        return mix.add(RadioMix.Source(id: "apple", kind: .station, items: RadioSongs.curate(songs).map(RadioMix.Item.init))) > 0
    }

    /// Плейлисты по одному из запросов станции. Обычно YouTube отвечает за секунду; молчит три — спрашиваем ещё и другими
    /// словами: отказ (бывает, когда с одного адреса идёт много запросов) может тянуться до 10 с
    @MainActor private func findPlaylists() async -> (query: String, ids: [String])? {
        let queries = self.queries
        return await withTaskGroup(of: (query: String, ids: [String])?.self) { group in
            for (index, query) in queries.enumerated() {
                group.addTask {
                    try? await Task.sleep(nanoseconds: UInt64(index) * 3_000_000_000)
                    guard !Task.isCancelled,
                          let found = await withDeadline(Self.patience, { await YouTubeChannelAPI.searchPlaylists(query: query) }) else { return nil }
                    return (query, found.map { $0.id })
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
        let mixes = await Self.load(ids) { await YouTubeChannelAPI.mix(videoID: $0) }
        expanded.formUnion(mixes.map { $0.id })
        return mixes.reduce(0) { fresh, similar in
            let source = Self.similarID(similar.id)
            // Похожее могли загрузить раньше, просто в запас, — с ♥ оно важнее
            if isLiked { mix.removeSource(source) }
            return fresh + add(similar, as: source, kind: isLiked ? .liked : .similar)
        }
    }

    private func add(_ page: Page, as source: String, kind: RadioMix.Source.Kind) -> Int {
        hadSongs = hadSongs || !page.videos.isEmpty
        page.videos.forEach { videos[RadioSongs.prefix + $0.id] = $0 }
        return mix.add(RadioMix.Source(id: source, kind: kind, items: page.items))
    }

    private static func similarID(_ videoID: String) -> String {
        "RD" + videoID
    }

    /// Ролики плейлиста или «похожего» и песни из них
    private struct Page {
        let id: String
        let videos: [YouTubeTrack]
        let items: [RadioMix.Item]
    }

    /// Сразу несколько ответов YouTube, и тут же — разбор названий, чтобы не занимать им главный поток
    private static func load(_ ids: [String], _ request: @escaping (String) async -> [YouTubeTrack]?) async -> [Page] {
        await firstAnswers(to: ids) { id in
            guard let found = await withDeadline(patience, { await request(id) }) else { return nil }
            let videos = found.filter(RadioSongs.isSong)
            return Page(id: id, videos: videos, items: RadioSongs.curate(videos.map(RadioSongs.song)).map(RadioMix.Item.init))
        }
    }

    /// Первые в поиске — самые подходящие; внутри каждой четвёрки порядок случайный, чтобы станция начиналась по-разному
    private static func popularFirst(_ ids: [String]) -> [String] {
        stride(from: 0, to: ids.count, by: 4).flatMap { ids[$0..<min($0 + 4, ids.count)].shuffled() }
    }
}
