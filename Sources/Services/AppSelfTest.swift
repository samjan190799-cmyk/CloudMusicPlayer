import Foundation
import AVFoundation
import Darwin

/// Самопроверка приложения: настоящий плеер, YouTube, локальный прокси, кэш, радио, тексты и данные — по шагам с отчётом.
///
/// Главное — «марафон»: 8 песен подряд (переключение «вперёд» и естественный конец песни). У каждой меряется время
/// старта, идёт ли звук без остановок, память и открытые соединения прокси — песни не должны тормозить через 5–6 штук.
///
/// Запуск: Настройки → «Проверка приложения» (на телефоне: без звука, история и настройки возвращаются как были)
/// или аргумент `-SelfTest` — так её гоняет CI в симуляторе iPhone (полный режим: ещё избранное, плейлисты,
/// скачивание и регион; в конце приложение завершается с кодом 0 или 1).
/// Вывод в консоль: строки `SELFTEST ✅/❌/⚠️ …` и итог `SELFTEST DONE passed=… failed=… warnings=…`.
@MainActor
final class AppSelfTest: ObservableObject {
    static let shared = AppSelfTest()
    static let launchArgument = "-SelfTest"
    static let marathonLength = 8

    enum Outcome {
        case passed, failed, warning
    }

    struct Step: Identifiable {
        let id = UUID()
        let name: String
        let outcome: Outcome
        let detail: String
    }

    @Published private(set) var steps: [Step] = []
    @Published private(set) var isRunning = false
    @Published private(set) var stage = ""
    @Published private(set) var finishedAt: Date?

    var passedCount: Int { steps.filter { $0.outcome == .passed }.count }
    var failedCount: Int { steps.filter { $0.outcome == .failed }.count }
    var warningCount: Int { steps.filter { $0.outcome == .warning }.count }

    private let player = AudioPlayerManager.shared

    private init() {}

    // MARK: Запуск

    /// Запущено с аргументом `-SelfTest` (CI в симуляторе): полный прогон и выход с кодом результата
    nonisolated static var isLaunchRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    func runFromLaunchArgument() async {
        // Даём приложению запуститься (история, медиатека, сессия)
        await sleepFor(3)
        await run(full: true)
        fflush(stdout)
        await sleepFor(1)
        exit(failedCount > 0 ? 1 : 0)
    }

    /// Прогнать все проверки. `full` — ещё и шаги, меняющие данные (избранное, плейлист, скачивание, регион)
    func run(full: Bool) async {
        guard !isRunning else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        isRunning = true
        steps = []
        finishedAt = nil
        print("SELFTEST START mode=\(full ? "full" : "device") memory=\(Int(Self.memoryMB())) MB")

        let saved = SavedState(player: player)
        let savedHistory = ListeningHistory.shared.entries
        prepareSettings()

        stage = "Поиск песен на YouTube"
        var found = await pickSongs()
        if musicSearchCount >= 6 {
            check(true, "Поиск песен YouTube Music", searchNote)
        } else if YouTubeService.shared.isMusicSearchUnavailable || found.count >= 6 {
            // Пустые ответы без единой песни — YouTube Music в этой стране не ищет; приложение это учитывает
            record("Поиск песен YouTube Music", .warning,
                   searchNote + " — YouTube Music здесь не отвечает на поиск; песни Apple Music подбираются через обычный YouTube")
        } else {
            check(false, "Поиск песен YouTube Music", searchNote)
        }
        // Поиск не дал песен — берём ваши песни с YouTube из истории и избранного (они идут по сети, как обычно)
        if found.count < Self.marathonLength + 2 {
            let own = ownSongs(excluding: Set(found.map { $0.id }), limit: Self.marathonLength + 2 - found.count)
            if !own.isEmpty {
                found += own
                record("Ваши песни для проверки", .passed, "из истории и избранного: \(own.count)")
            }
        }
        let marathonFound = Array(found.prefix(Self.marathonLength))

        // Отдаёт ли YouTube звук этой сети: пробуем ссылки двух запасных песен (в марафон они не идут —
        // иначе их старт был бы быстрее настоящего). Серверы CI YouTube часто не пускает («подтвердите, что вы не бот»)
        stage = "Звук с YouTube"
        let probes = found.count > Self.marathonLength ? Array(found.dropFirst(Self.marathonLength)) : Array(found.suffix(1))
        var failedProbe: String? = nil
        if !probes.isEmpty { failedProbe = await firstFailingProbe(probes) }
        let youTubeWorks = !probes.isEmpty && failedProbe == nil
        var songs: [PlayerTrack] = []
        if youTubeWorks && marathonFound.count >= 6 {
            check(true, "Звук с YouTube", "ссылки на поток получены")
            songs = marathonFound.map { AppleSongPlayback.shared.playerTrack(for: $0) }
        } else {
            // На телефоне это настоящая проблема; на сервере CI — ограничение YouTube, а не приложения
            let reason: String
            if let probe = failedProbe {
                reason = "ссылка на звук не получена: \(YouTubeService.shared.userFacingFailureMessage(for: probe))"
            } else {
                reason = "не проверен — не нашлось песен с YouTube"
            }
            record("Звук с YouTube", full ? .warning : .failed, reason + " — марафон на тестовых песнях")
            stage = "Тестовые песни"
            songs = await networkSongs()
            if songs.isEmpty {
                songs = localSongs()
                record("Тестовые песни", songs.count >= 6 ? .warning : .failed, "созданы на устройстве: \(songs.count) (без сети — проверяется только плеер)")
            } else {
                record("Тестовые песни", .warning, "MP3 из интернета: \(songs.count) (проверяются плеер и загрузка по сети)")
            }
        }
        let fromYouTube = youTubeWorks && !songs.isEmpty && songs[0].sourceName.contains("YouTube")

        if songs.count >= 2 {
            await marathon(songs)
            await playbackControls()
            await longListenAndCache(fromYouTube: fromYouTube)
            await equalizerCheck()
            await songGapCheck(songs)
            await repeatOneCheck()
            historyCheck(songs)
            notesCheck(songs[0])
            if #available(iOS 17.0, *) { await quickButtonsCheck(Array(songs.prefix(4)), full: full, hasSound: fromYouTube) }
            if full {
                favoritesCheck(songs[0])
                playlistCheck(songs[0])
                if fromYouTube {
                    await downloadCheck(marathonFound[0])
                } else {
                    record("Скачивание песни", .warning, "не проверено — YouTube не отдаёт звук этой сети")
                }
            }
        }

        stage = "Ссылка из YouTube"
        await linkCheck(marathonFound.first?.id ?? "dQw4w9WgXcQ")
        stage = "Тексты песен"
        await lyricsCheck()
        stage = "Эфирное радио"
        await liveRadioCheck()
        songOfDayCheck()
        knownSongsCheck()
        stage = "Обложки"
        await coversCheck()
        stage = "Песни Apple Music"
        await appleMatchCheck()
        await genreRadioCheck(hasSound: youTubeWorks)
        if full { regionCheck() }

        // Конец: тишина и всё как было
        if player.playbackState == .playing { player.togglePlayPause() }
        saved.restore(to: player)
        if !full {
            // История записывается чуть позже смены трека — ждём и возвращаем как было
            await sleepFor(1)
            ListeningHistory.shared.replace(with: savedHistory)
            SongOfDay.shared.refresh()
        }

        stage = ""
        isRunning = false
        finishedAt = Date()
        print("SELFTEST DONE passed=\(passedCount) failed=\(failedCount) warnings=\(warningCount) memory=\(Int(Self.memoryMB())) MB")
    }

    /// Отчёт текстом — скопировать и прислать
    var report: String {
        var lines = ["Проверка CloudPlayer: ✅ \(passedCount)  ❌ \(failedCount)  ⚠️ \(warningCount)"]
        for step in steps {
            lines.append("\(Self.mark(step.outcome)) \(step.name) — \(step.detail)")
        }
        return lines.joined(separator: "\n")
    }

    static func mark(_ outcome: Outcome) -> String {
        switch outcome {
        case .passed: return "✅"
        case .failed: return "❌"
        case .warning: return "⚠️"
        }
    }

    // MARK: Настройки на время проверки

    /// Что проверка меняет на время прогона и возвращает в конце
    private struct SavedState {
        let isMuted: Bool
        let repeatMode: RepeatMode
        let shuffle: Bool
        let crossfade: Any?
        let gap: Any?

        init(player: AudioPlayerManager) {
            isMuted = player.isMuted
            repeatMode = player.repeatMode
            shuffle = player.isShuffleEnabled
            crossfade = UserDefaults.standard.object(forKey: AudioPlayerManager.crossfadeKey)
            gap = UserDefaults.standard.object(forKey: AudioPlayerManager.songGapKey)
        }

        @MainActor
        func restore(to player: AudioPlayerManager) {
            player.repeatMode = repeatMode
            if player.isShuffleEnabled != shuffle { player.toggleShuffle() }
            player.isMuted = isMuted
            Self.put(crossfade, AudioPlayerManager.crossfadeKey)
            Self.put(gap, AudioPlayerManager.songGapKey)
        }

        private static func put(_ value: Any?, _ key: String) {
            if let value = value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    /// Без звука, по порядку, без повтора, без плавного перехода и тишины — шаги предсказуемы
    private func prepareSettings() {
        player.isMuted = true
        player.repeatMode = .none
        if player.isShuffleEnabled { player.toggleShuffle() }
        UserDefaults.standard.set(0.0, forKey: AudioPlayerManager.crossfadeKey)
        UserDefaults.standard.set(0.0, forKey: AudioPlayerManager.songGapKey)
    }

    // MARK: Песни для проверки

    private static let queries = [
        "Imagine Dragons Believer", "Coldplay Viva La Vida", "Dua Lipa Levitating", "The Weeknd Blinding Lights",
        "Adele Rolling in the Deep", "Ed Sheeran Shape of You", "Linkin Park Numb", "Daft Punk Get Lucky",
        "Shakira Waka Waka", "Queen Don't Stop Me Now", "Eminem Lose Yourself", "Rihanna Umbrella"
    ]

    /// Итог поиска песен для отчёта (сколько найдено и что мешало)
    private var searchNote = ""
    /// Сколько песен нашёл именно YouTube Music
    private var musicSearchCount = 0

    /// Разные песни обычной длины (2–7 минут) из поиска YouTube Music: для марафона и две запасные — проверить звук
    private func pickSongs() async -> [YouTubeTrack] {
        var picked: [YouTubeTrack] = []
        var seen = Set<String>()
        var noAnswer = 0
        var empty = 0
        var rescued = 0
        var screenFound = 0
        var videoFound = 0
        var lastError: String? = nil
        for query in Self.queries {
            guard picked.count < Self.marathonLength + 2 else { break }
            var result = await YouTubeService.shared.searchMusicSongs(query: query)
            if result == nil { lastError = YouTubeService.shared.lastMusicSearchFailure }
            if result == nil || result?.tracks.isEmpty == true {
                // Повтор без идентификатора посетителя: сохранённый в телефоне мог устареть
                if let retry = await YouTubeService.shared.searchMusicSongs(query: query, anonymous: true), !retry.tracks.isEmpty {
                    result = retry
                    rescued += 1
                } else if result == nil {
                    lastError = YouTubeService.shared.lastMusicSearchFailure ?? lastError
                }
            }
            guard let answer = result else {
                noAnswer += 1
                continue
            }
            if answer.tracks.isEmpty {
                empty += 1
                lastError = YouTubeService.shared.lastMusicSearchFailure ?? lastError
                // Тот же запрос разбором экрана поиска: он оставляет песни и без длительности
                if let screen = await YouTubeMusicAPI.search(query: query, scope: .songs),
                   let item = screen.items.first(where: {
                       ($0.kind == .song || $0.kind == .video) && !seen.contains($0.id)
                           && ($0.duration == 0 || ($0.duration >= 120 && $0.duration <= 420))
                   }) {
                    seen.insert(item.id)
                    picked.append(item.youTubeTrack)
                    screenFound += 1
                } else if let videos = await YouTubeChannelAPI.searchVideos(query: query),
                          let video = videos.first(where: { $0.duration >= 120 && $0.duration <= 420 && !seen.contains($0.id) }) {
                    // Обычный YouTube — им же приложение подбирает пары, когда YouTube Music молчит
                    seen.insert(video.id)
                    picked.append(video)
                    videoFound += 1
                }
                continue
            }
            if let song = answer.tracks.first(where: { $0.duration >= 120 && $0.duration <= 420 && !seen.contains($0.id) }) {
                seen.insert(song.id)
                picked.append(song)
            }
        }
        var note = "найдено подходящих: \(min(picked.count, Self.marathonLength)) из \(Self.marathonLength)"
        if noAnswer > 0 {
            note += "; без ответа: \(noAnswer)"
            if let error = lastError { note += " (\(error))" }
        }
        if empty > 0 {
            note += "; пустых ответов: \(empty)"
            if let error = lastError, noAnswer == 0 { note += " (\(error))" }
            note += "; разбором экрана поиска найдено: \(screenFound); обычным YouTube: \(videoFound)"
        }
        musicSearchCount = picked.count - videoFound
        if rescued > 0 { note += "; нашлось только без идентификатора посетителя: \(rescued) — сбросьте сессию YouTube в «Журнале воспроизведения»" }
        searchNote = note
        return picked
    }

    /// Первая из `probes`, для которой YouTube не отдал ссылку на звук (nil — все получены)
    private func firstFailingProbe(_ probes: [YouTubeTrack]) async -> String? {
        for probe in probes {
            YouTubeService.shared.rememberTrack(probe)
            let url: URL? = await withCheckedContinuation { continuation in
                YouTubeService.shared.getAudioURL(for: probe.id) { continuation.resume(returning: $0) }
            }
            if url == nil { return probe.id }
        }
        return nil
    }

    /// Ваши песни с YouTube из истории и избранного — не скачанные и не из кэша, чтобы шли по сети
    private func ownSongs(excluding ids: Set<String>, limit: Int) -> [YouTubeTrack] {
        let favorites = PlaylistManager.shared.playlists.first(where: { $0.id == PlaylistManager.favoritesUUID })?.tracks ?? []
        let candidates = ListeningHistory.shared.entries.map { $0.track } + favorites
        var seen = ids
        var result: [YouTubeTrack] = []
        for track in candidates {
            guard result.count < limit else { break }
            guard track.sourceName.contains("YouTube"), !seen.contains(track.id),
                  let duration = track.duration, duration >= 120, duration <= 420,
                  !DownloadManager.shared.isDownloaded(trackId: track.id),
                  !CacheManager.shared.isCached(trackId: track.id) else { continue }
            seen.insert(track.id)
            result.append(YouTubeTrack(id: track.id, title: track.title, uploader: track.artist,
                                       duration: Int(duration), thumbnailUrl: ""))
        }
        return result
    }

    /// Тестовые песни из интернета (SoundHelix: свободные MP3 по 5–7 минут, с поддержкой Range)
    private func networkSongs() async -> [PlayerTrack] {
        let urls = (1...Self.marathonLength).compactMap {
            URL(string: "https://www.soundhelix.com/examples/mp3/SoundHelix-Song-\($0).mp3")
        }
        guard let first = urls.first, await Self.isReachable(first) else { return [] }
        return urls.enumerated().map { index, url in
            PlayerTrack(id: "selftest-net-\(index + 1)", title: "SoundHelix Song \(index + 1)", artist: "SoundHelix",
                        sourceName: "Интернет", localURL: nil, remoteURL: url, googleFileId: nil)
        }
    }

    private static func isReachable(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse else { return false }
        return http.statusCode == 206 || http.statusCode == 200
    }

    /// Песни без сети: тоны по 60 с, у каждой своя высота (файлы во временной папке)
    private func localSongs() -> [PlayerTrack] {
        (0..<Self.marathonLength).compactMap { (index: Int) -> PlayerTrack? in
            guard let url = Self.makeTone(index: index, seconds: 60) else { return nil }
            return PlayerTrack(id: "selftest-tone-\(index + 1)", title: "Тестовый тон \(index + 1)", artist: "Самопроверка",
                               sourceName: "Медиатека", localURL: url, remoteURL: nil, googleFileId: nil, duration: 60)
        }
    }

    static func makeTone(index: Int, seconds: Int) -> URL? {
        let rate = 22_050.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-tone-\(index + 1).caf")
        try? FileManager.default.removeItem(at: url)
        let frames = AVAudioFrameCount(Int(rate) * seconds)
        guard let file = try? AVAudioFile(forWriting: url, settings: format.settings),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        let frequency = Float(220 + 55 * index)
        for frame in 0..<Int(frames) {
            samples[frame] = 0.2 * sinf(2 * .pi * frequency * Float(frame) / Float(rate))
        }
        guard (try? file.write(from: buffer)) != nil else { return nil }
        return url
    }

    // MARK: Марафон

    private func marathon(_ songs: [PlayerTrack]) async {
        var starts: [Double] = []
        var memory: [Double] = []
        var played = 0

        for (index, song) in songs.enumerated() {
            stage = "Марафон: песня \(index + 1) из \(songs.count)"
            let viaNaturalEnd = index > 0 && index % 2 == 0
            if index == 0 {
                player.play(track: song, in: songs)
            } else if viaNaturalEnd {
                // Прошлую песню «дослушиваем»: перематываем к концу и ждём, что эта включится сама
                _ = await waitFor(8) { self.player.duration > 10 }
                player.seek(to: max(player.duration - 3, 0))
                let switched = await waitFor(25) { self.player.currentTrack?.id == song.id }
                if !switched {
                    check(false, "Песня \(index + 1): переход после конца прошлой", "за 25 с следующая не включилась (\(stateText))")
                    player.jumpToQueueTrack(id: song.id)
                }
            } else {
                player.nextTrack()
            }

            let began = Date()
            let started = await waitFor(30) {
                self.player.currentTrack?.id == song.id && self.player.playbackState == .playing && self.player.currentTime >= 1
            }
            let startSeconds = Date().timeIntervalSince(began)
            let title = "«\(song.title.prefix(40))»"
            guard started else {
                check(false, "Песня \(index + 1): \(title)", "не заиграла за 30 с (\(stateText))")
                continue
            }
            played += 1

            // Звук идёт без остановок: за 6 с позиция должна уйти вперёд почти на 6 с
            let from = player.currentTime
            let listenStart = Date()
            var stalls = 0
            var wasBuffering = false
            while Date().timeIntervalSince(listenStart) < 6 {
                await sleepFor(0.25)
                if player.isBuffering && !wasBuffering { stalls += 1 }
                wasBuffering = player.isBuffering
            }
            let advanced = player.currentTime - from
            let mb = Self.memoryMB()
            starts.append(startSeconds)
            memory.append(mb)
            let how = index == 0 ? "первая" : (viaNaturalEnd ? "сама после конца прошлой" : "«вперёд»")
            var network = ""
            if let mbps = player.networkMbps { network = ", сеть ≈ \(Self.f(mbps)) Мбит/с" }
            if index == 0 || startSeconds > 4, let note = YouTubeService.shared.resolveNote(for: song.id) {
                network += ", ссылка: \(note)"
            }
            check(
                advanced >= 4.5,
                "Песня \(index + 1): \(title)",
                "старт \(Self.f(startSeconds)) с (\(how)), звук +\(Self.f(advanced)) с за 6 с, остановок: \(stalls), "
                    + "память \(Int(mb)) МБ, соединений прокси: \(StreamProxy.shared.openConnectionCount), "
                    + "загрузок в кэш: \(CacheManager.shared.activeCachingCount)\(network)"
            )
        }

        guard played >= 6 else {
            check(false, "Марафон", "сыграло \(played) из \(songs.count)")
            return
        }
        let early = Self.median(Array(starts.prefix(3)))
        let late = Self.median(Array(starts.suffix(3)))
        check(late <= max(early * 2.5, early + 4), "Марафон: старт не замедляется к концу",
              "первые три — \(Self.f(early)) с, последние три — \(Self.f(late)) с")
        let base = memory.count > 1 ? memory[1] : memory[0]
        let growth = (memory.last ?? base) - base
        check(growth < 80, "Марафон: память не растёт", "со 2-й по последнюю песню: \(growth >= 0 ? "+" : "")\(Int(growth)) МБ (сейчас \(Int(memory.last ?? 0)) МБ)")
        let connections = StreamProxy.shared.openConnectionCount
        check(connections <= 6, "Марафон: соединения прокси не копятся", "открыто: \(connections)")
        let caching = CacheManager.shared.activeCachingCount
        check(caching <= 1, "Марафон: загрузки в кэш не копятся", "идёт загрузок: \(caching)")
    }

    // MARK: Управление

    private func playbackControls() async {
        stage = "Пауза, перемотка, назад"
        guard await ensurePlaying() else {
            check(false, "Пауза и продолжение", "нечего проверять — ничего не играет (\(stateText))")
            return
        }

        player.togglePlayPause()
        await sleepFor(1)
        let pausedAt = player.currentTime
        await sleepFor(2)
        check(player.playbackState == .paused && abs(player.currentTime - pausedAt) < 0.6,
              "Пауза", "позиция стоит: \(Self.f(pausedAt)) → \(Self.f(player.currentTime)) с")

        player.togglePlayPause()
        let resumed = await waitFor(10) { self.player.playbackState == .playing && self.player.currentTime > pausedAt + 1.5 }
        check(resumed, "Продолжение после паузы", resumed ? "звук пошёл дальше с \(Self.f(pausedAt)) с" : "не продолжилось (\(stateText))")

        let target = min(60, max(player.duration - 25, 5))
        player.seek(to: target)
        let seeked = await waitFor(12) {
            self.player.playbackState == .playing && self.player.currentTime >= target + 1 && self.player.currentTime < target + 12
        }
        check(seeked, "Перемотка", seeked ? "на \(Int(target)) с — играет с \(Self.f(player.currentTime)) с" : "не перемоталось (\(stateText))")

        player.previousTrack()
        let restarted = await waitFor(10) { self.player.playbackState == .playing && self.player.currentTime < 4 }
        check(restarted, "«Назад» — песня сначала", restarted ? "играет с начала" : "не вернулось к началу (\(stateText))")
    }

    /// 30 секунд подряд без остановок, а потом песня с YouTube сама кэшируется (через 20 с прослушивания)
    private func longListenAndCache(fromYouTube: Bool) async {
        stage = "30 секунд без остановок и кэш"
        guard await ensurePlaying(), let track = player.currentTrack else {
            check(false, "30 секунд без остановок", "ничего не играет (\(stateText))")
            return
        }
        let from = player.currentTime
        let start = Date()
        var stalls = 0
        var wasBuffering = false
        while Date().timeIntervalSince(start) < 30 {
            await sleepFor(0.5)
            if player.isBuffering && !wasBuffering { stalls += 1 }
            wasBuffering = player.isBuffering
        }
        let advanced = player.currentTime - from
        check(advanced >= 27, "30 секунд без остановок", "звук +\(Self.f(advanced)) с за 30 с, остановок: \(stalls)")

        guard fromYouTube else {
            record("Кэш песни", .warning, "не проверен — кэшируются только песни с YouTube")
            return
        }
        let alreadyCached = CacheManager.shared.isCached(trackId: track.id)
        let waitStart = Date()
        let cached = await waitFor(150) { CacheManager.shared.isCached(trackId: track.id) }
        let waited = Date().timeIntervalSince(waitStart)
        if cached {
            check(true, "Кэш песни", alreadyCached ? "уже была в кэше" : "сохранилась в кэш через \(Int(waited + 30)) с после начала прослушивания")
        } else {
            record("Кэш песни", .warning, "за 3 минуты не сохранилась (загрузок в кэш: \(CacheManager.shared.activeCachingCount)) — YouTube медленно отдаёт файл целиком")
        }
    }

    private func equalizerCheck() async {
        stage = "Эквалайзер"
        guard await ensurePlaying() else { return }
        let eq = Equalizer.shared
        let wasEnabled = eq.isEnabled
        let wasPreset = eq.presetID
        if let rock = EQPreset.preset(id: "rock") { eq.select(rock) }
        let from = player.currentTime
        await sleepFor(4)
        let advanced = player.currentTime - from
        check(advanced >= 3, "Эквалайзер включён — звук идёт", "+\(Self.f(advanced)) с за 4 с")
        if wasPreset == EQPreset.customID {
            eq.selectCustom()
        } else {
            eq.select(EQPreset.preset(id: wasPreset) ?? EQPreset.flat)
        }
        eq.setEnabled(wasEnabled)
    }

    /// Тишина 2 с между песнями: песня кончилась → пауза → следующая
    private func songGapCheck(_ songs: [PlayerTrack]) async {
        stage = "Тишина между песнями"
        let pair = [songs[0], songs[1]]
        player.play(track: pair[0], in: pair)
        guard await waitFor(30, { self.player.currentTrack?.id == pair[0].id && self.player.playbackState == .playing && self.player.currentTime >= 1 }) else {
            check(false, "Тишина между песнями", "песня не заиграла (\(stateText))")
            return
        }
        UserDefaults.standard.set(2.0, forKey: AudioPlayerManager.songGapKey)
        _ = await waitFor(8) { self.player.duration > 10 }
        player.seek(to: max(player.duration - 2, 0))
        let gapStarted = await waitFor(15) { self.player.isInSongGap }
        let gapAt = Date()
        let switched = await waitFor(15) { self.player.currentTrack?.id == pair[1].id }
        let silence = Date().timeIntervalSince(gapAt)
        UserDefaults.standard.set(0.0, forKey: AudioPlayerManager.songGapKey)
        check(gapStarted && switched && silence >= 1.5,
              "Тишина между песнями (2 с)",
              gapStarted ? (switched ? "тишина \(Self.f(silence)) с, потом следующая" : "следующая не включилась (\(stateText))") : "тишина не началась (\(stateText))")
    }

    private func repeatOneCheck() async {
        stage = "Повтор одной песни"
        guard await ensurePlaying(), let track = player.currentTrack else { return }
        player.repeatMode = .one
        _ = await waitFor(8) { self.player.duration > 10 }
        player.seek(to: max(player.duration - 3, 0))
        _ = await waitFor(6) { self.player.currentTime > 10 }
        let repeated = await waitFor(20) {
            self.player.currentTrack?.id == track.id && self.player.playbackState == .playing && self.player.currentTime < 5
        }
        player.repeatMode = .none
        check(repeated, "Повтор одной песни", repeated ? "песня началась заново" : "не повторилась (\(stateText))")
    }

    // MARK: Данные

    private func historyCheck(_ songs: [PlayerTrack]) {
        let ids = Set(ListeningHistory.shared.entries.prefix(60).map { $0.id })
        let recorded = songs.filter { ids.contains($0.id) }.count
        check(recorded >= min(6, songs.count), "История прослушиваний", "записано песен проверки: \(recorded) из \(songs.count)")
    }

    private func notesCheck(_ song: PlayerTrack) {
        let notes = SongNotes.shared
        let previous = notes.note(for: song.id)
        notes.setNote("Заметка самопроверки", for: song.id)
        let saved = notes.note(for: song.id)
        notes.setNote(previous ?? "", for: song.id)
        check(saved == "Заметка самопроверки" && notes.note(for: song.id) == previous,
              "Заметка к песне", "сохраняется и стирается")
    }

    /// Кнопки Пункта управления и кнопка действия: выполняем те же команды, что iOS по нажатию.
    /// ♥, 👎 и волна меняют данные — они только в полном прогоне; экраны проверяет фототур
    @available(iOS 17.0, *)
    private func quickButtonsCheck(_ songs: [PlayerTrack], full: Bool, hasSound: Bool) async {
        stage = "Быстрые кнопки"
        player.play(track: songs[0], in: songs)
        guard await waitFor(30, { self.player.playbackState == .playing }) else {
            check(false, "Быстрые кнопки", "песня для проверки не заиграла (\(stateText))")
            return
        }
        _ = try? await TogglePlayPauseIntent().perform()
        let paused = player.playbackState == .paused
        _ = try? await TogglePlayPauseIntent().perform()
        let resumed = player.playbackState == .playing
        let pressed = Date()
        _ = try? await SkipNextIntent().perform()
        let seconds = Date().timeIntervalSince(pressed)
        let switched = player.currentTrack?.id == songs[1].id && player.playbackState == .playing
        check(paused && resumed && switched, "Быстрые кнопки: пауза, играть, следующая",
              paused && resumed && switched ? "следующая зазвучала за \(Self.f(seconds)) с"
                  : "пауза: \(paused), играть: \(resumed), следующая: \(switched) (\(stateText))")
        widgetCheck()
        // Тестовые тоны лежат во временной папке: из избранного такие файлы не играют
        guard full, songs[1].localURL == nil else { return }

        let favorites = PlaylistManager.shared
        let song = songs[1]
        let wasFavorite = favorites.isTrackFavorite(trackId: song.id)
        _ = try? await LikeSongIntent().perform()
        let liked = favorites.isTrackFavorite(trackId: song.id)
        _ = try? await PlayFavoritesIntent().perform()
        let playsFavorite = player.playbackState == .playing && player.currentTrack.map { favorites.isTrackFavorite(trackId: $0.id) } == true
        check(liked && playsFavorite, "Быстрые кнопки: ♥ и избранное", "♥: \(liked), избранное играет: \(playsFavorite)")

        if let disliked = player.currentTrack {
            _ = try? await DislikeSongIntent().perform()
            let marked = Dislikes.shared.contains(disliked)
            Dislikes.shared.remove(disliked)
            check(marked && favorites.isTrackFavorite(trackId: disliked.id), "Быстрые кнопки: 👎", "отметка: \(marked), снята вместе с возвратом ♥")
        }
        if !wasFavorite, favorites.isTrackFavorite(trackId: song.id) { favorites.toggleFavorite(track: song.toPlaylistTrack()) }

        _ = try? await PlayMyWaveIntent().perform()
        let count = MyWave.shared.isActive ? player.upNext.count : 0
        guard hasSound else {
            // Звука YouTube этой сети не даёт, но собраться волна должна в любой сети
            check(count >= 8, "Быстрые кнопки: «Моя волна»", "песен впереди \(count); звук не проверен — YouTube не отдаёт его этой сети")
            player.play(track: songs[0], in: songs)
            return
        }
        let waves = player.playbackState == .playing
        _ = try? await PlayMyWaveIntent().perform()
        check(count >= 8 && waves && player.playbackState == .paused, "Быстрые кнопки: «Моя волна»",
              "играет: \(waves), песен впереди \(count), второе нажатие — пауза: \(player.playbackState == .paused)")
    }

    /// Нажатие кнопки заканчивается записью для виджета — та же песня уже должна лежать в общей памяти
    private func widgetCheck() {
        let told = SharedPlayerState.load()
        let knows = told.trackID == player.currentTrack?.id && told.isPlaying
        #if targetEnvironment(simulator)
        // Сборке без подписи общая связка ключей не положена
        guard knows else {
            record("Виджет", .warning, "общей памяти нет: приложение собрано без подписи")
            return
        }
        #endif
        check(knows, "Виджет", knows ? "знает, что играет" : "не узнал, что играет: в общей памяти «\(told.title)»")
    }

    private func favoritesCheck(_ song: PlayerTrack) {
        let manager = PlaylistManager.shared
        let track = song.toPlaylistTrack()
        let wasFavorite = manager.isTrackFavorite(trackId: song.id)
        manager.toggleFavorite(track: track)
        let toggled = manager.isTrackFavorite(trackId: song.id) != wasFavorite
        manager.toggleFavorite(track: track)
        check(toggled && manager.isTrackFavorite(trackId: song.id) == wasFavorite, "Избранное", "добавляется и убирается")
    }

    private func playlistCheck(_ song: PlayerTrack) {
        let manager = PlaylistManager.shared
        guard let id = manager.createPlaylist(name: "Самопроверка") else {
            check(false, "Плейлист", "не создался")
            return
        }
        manager.addTrack(song.toPlaylistTrack(), to: id)
        let hasTrack = manager.playlists.first(where: { $0.id == id })?.tracks.count == 1
        manager.renamePlaylist(id: id, to: "Самопроверка 2")
        let renamed = manager.playlists.first(where: { $0.id == id })?.name == "Самопроверка 2"
        manager.deletePlaylist(id: id)
        let deleted = !manager.playlists.contains(where: { $0.id == id })
        check(hasTrack && renamed && deleted, "Плейлист: создать, добавить, переименовать, удалить",
              "песня \(hasTrack ? "добавлена" : "не добавилась"), \(renamed ? "переименован" : "не переименовался"), \(deleted ? "удалён" : "не удалился")")
    }

    /// Скачать песню, сыграть её без сети (с диска) и удалить
    private func downloadCheck(_ song: YouTubeTrack) async {
        stage = "Скачивание"
        let downloads = DownloadManager.shared
        let wasDownloaded = downloads.isDownloaded(trackId: song.id)
        if !wasDownloaded { downloads.downloadYouTubeTrack(song) }
        let done = await waitFor(120) { downloads.isDownloaded(trackId: song.id) }
        guard done, let local = downloads.localTracks.first(where: { $0.id == song.id }) else {
            check(false, "Скачивание песни", "не скачалась за 2 минуты (\(downloads.failedDownloads[song.id] ?? "без ошибки"))")
            return
        }
        check(true, "Скачивание песни", "«\(local.title.prefix(40))» сохранена")
        let offline = local.toPlayerTrack()
        player.play(track: offline, in: [offline])
        let playing = await waitFor(10) { self.player.currentTrack?.id == offline.id && self.player.playbackState == .playing && self.player.currentTime >= 1 }
        check(playing, "Скачанная песня играет с диска", playing ? "звук идёт" : "не заиграла (\(stateText))")
        if !wasDownloaded {
            player.togglePlayPause()
            downloads.deleteTrack(trackId: song.id)
        }
    }

    private func lyricsCheck() async {
        let lyrics = await LyricsService.shared.lyrics(title: "Believer", artist: "Imagine Dragons", album: nil, duration: 204)
        if let lyrics = lyrics, lyrics.hasContent {
            check(true, "Тексты песен (LRCLIB)", lyrics.synced.isEmpty ? "есть обычный текст" : "синхронный текст: \(lyrics.synced.count) строк")
        } else {
            check(false, "Тексты песен (LRCLIB)", "текст не найден")
        }
    }

    /// Живой эфир: каталог станций и звук (пробуем до трёх станций)
    private func liveRadioCheck() async {
        guard let genre = LiveGenre.fixed.first(where: { $0.id == "pop" }) else { return }
        let stations = await LiveRadio.shared.stations(for: genre)
        check(!stations.isEmpty, "Радио: каталог станций", "станций «Поп»: \(stations.count)")
        for station in stations.prefix(3) {
            let track = station.playerTrack
            player.play(track: track, in: [track])
            let on = await waitFor(20) { self.player.currentTrack?.id == track.id && self.player.playbackState == .playing }
            guard on else { continue }
            let from = player.currentTime
            await sleepFor(5)
            let advanced = player.currentTime - from
            if advanced >= 3 {
                check(true, "Радио: эфир играет", "«\(station.name.prefix(40))»: +\(Self.f(advanced)) с за 5 с")
                player.togglePlayPause()
                return
            }
        }
        check(false, "Радио: эфир играет", "ни одна из трёх станций не заиграла (\(stateText))")
    }

    /// Подбор звука на YouTube для песен из чарта Apple Music — сколько секунд до «можно играть»
    private func appleMatchCheck() async {
        guard AppleCatalog.isAvailable else {
            record("Песни Apple Music: подбор звука", .warning, "не проверено — Apple Music не подключён")
            return
        }
        let charts = AppleMusicChartsModel.shared
        if charts.songs.isEmpty { charts.loadIfNeeded() }
        _ = await waitFor(15) { !charts.songs.isEmpty }
        let fresh = charts.songs.filter { AppleSongPlayback.shared.youTubeID(for: $0) == nil }.prefix(3)
        guard !fresh.isEmpty else {
            record("Песни Apple Music: подбор звука", charts.songs.isEmpty ? .warning : .passed,
                   charts.songs.isEmpty ? "чарт не загрузился" : "звук для песен чарта уже подобран заранее")
            return
        }
        var times: [String] = []
        var missing: [String] = []
        var slowest = 0.0
        for song in fresh {
            let start = Date()
            let found = await AppleSongPlayback.shared.resolve(song)
            let seconds = Date().timeIntervalSince(start)
            slowest = max(slowest, seconds)
            if found != nil {
                times.append(Self.f(seconds) + " с")
            } else {
                missing.append("«\(song.title.prefix(30))»")
            }
        }
        var detail = "подобрано \(times.count) из \(fresh.count)"
        if !times.isEmpty { detail += ": " + times.joined(separator: ", ") }
        if !missing.isEmpty { detail += "; не нашлось: " + missing.joined(separator: ", ") }
        if YouTubeService.shared.isMusicSearchUnavailable { detail += " (через обычный YouTube)" }
        check(missing.isEmpty && slowest < 10, "Песни Apple Music: подбор звука", detail)
    }

    /// Поле «Вставьте ссылку из YouTube»: песня открывается по ссылке, какой делится приложение YouTube
    private func linkCheck(_ id: String) async {
        let name = "Ссылка из YouTube"
        guard PastedLink.find(in: "https://youtu.be/\(id)?si=selftest") == .video(id: id, playlist: nil) else {
            check(false, name, "ссылка не разобрана")
            return
        }
        let start = Date()
        switch await YouTubeChannelAPI.video(id: id) {
        case .song(let track)?:
            check(!track.title.isEmpty, name, "«\(track.title.prefix(40))» за \(Self.f(Date().timeIntervalSince(start))) с")
        case .live?, .missing?:
            check(false, name, "песня из поиска по ссылке не открылась")
        case nil:
            record(name, .warning, "YouTube не ответил")
        }
    }

    /// «Радио по жанру»: 8 песен подряд — как его обычно слушают. Через одну — «вперёд» и естественный конец песни;
    /// радио само подбирает и дописывает новые песни
    private func genreRadioCheck(hasSound: Bool) async {
        // С этими песнями станция начинается в любой сети, поэтому они должны лежать в самом приложении
        let poor = (RadioStation.genres + RadioStation.moods).filter { RadioStarters.songs(for: $0.id).count < 20 }
        check(poor.isEmpty, "Радио: запас песен", poor.isEmpty ? "есть у всех станций" : "мало песен: " + poor.map { $0.title }.joined(separator: ", "))
        guard hasSound else {
            record("Радио по жанру", .warning, "не проверено — YouTube не отдаёт звук этой сети")
            return
        }
        guard let station = RadioPlayer.shared.genres.first else {
            record("Радио по жанру", .warning, "нет жанров")
            return
        }
        stage = "Радио «\(station.title)»"
        RadioPlayer.shared.start(station)
        var starts: [Double] = []
        var lastID: String? = nil
        for index in 0..<Self.marathonLength {
            stage = "Радио «\(station.title)»: песня \(index + 1) из \(Self.marathonLength)"
            let viaNaturalEnd = index > 0 && index % 2 == 0
            if viaNaturalEnd {
                _ = await waitFor(8) { self.player.duration > 10 }
                player.seek(to: max(player.duration - 3, 0))
            } else if index > 0 {
                player.nextTrack()
            }
            let began = Date()
            let limit: Double = index == 0 ? 60 : 45
            let started = await waitFor(limit) {
                guard let current = self.player.currentTrack else { return false }
                return current.id != lastID && !AppleSongPlayback.isPlaceholder(current.id)
                    && self.player.playbackState == .playing && self.player.currentTime >= 1
            }
            let seconds = Date().timeIntervalSince(began)
            guard started, let current = player.currentTrack else {
                check(false, "Радио: песня \(index + 1)", "не заиграла за \(Int(limit)) с (\(stateText))")
                break
            }
            lastID = current.id
            starts.append(seconds)
            let from = player.currentTime
            await sleepFor(4)
            let advanced = player.currentTime - from
            let how = index == 0 ? "первая" : (viaNaturalEnd ? "сама после конца прошлой" : "«вперёд»")
            var detail = "старт \(Self.f(seconds)) с (\(how)), звук +\(Self.f(advanced)) с за 4 с"
            if seconds > 4, let note = YouTubeService.shared.resolveNote(for: current.id) { detail += ", ссылка: \(note)" }
            check(advanced >= 3, "Радио: песня \(index + 1) «\(current.title.prefix(30))»", detail)
        }
        if starts.count == Self.marathonLength {
            let slowest = starts.max() ?? 0
            check(true, "Радио по жанру: 8 песен подряд", "«\(station.title)», старт от \(Self.f(starts.min() ?? 0)) до \(Self.f(slowest)) с")
        } else {
            check(false, "Радио по жанру: 8 песен подряд", "«\(station.title)»: сыграло \(starts.count) из \(Self.marathonLength)")
        }
    }

    /// Обложки: из сети и ещё раз, когда память очищена, — как после перезапуска приложения. Второй раз сеть не нужна
    private func coversCheck() async {
        let keys = ["dQw4w9WgXcQ", "jNQXAC9IVRw", "kJQP7kiw5Fk"].map {
            ArtworkKey(id: $0, title: "", localCoverURL: nil, youTubeID: $0)
        }
        func load() async -> (count: Int, milliseconds: Int) {
            ThumbnailCache.shared.removeAll()
            let started = Date()
            var count = 0
            for key in keys {
                if await ArtworkLoader.image(for: key, maxPixel: 160) != nil { count += 1 }
            }
            return (count, Int(Date().timeIntervalSince(started) * 1000))
        }
        let first = await load()
        await sleepFor(1)
        let second = await load()
        guard first.count == keys.count else {
            return record("Обложки", .warning, "загрузилось \(first.count) из \(keys.count) — картинки YouTube недоступны этой сети")
        }
        check(second.count == keys.count && ArtworkLoader.storedBytes > 0, "Обложки с диска",
              "\(keys.count) обложки: в первый раз \(first.milliseconds) мс, повторно \(second.milliseconds) мс, на диске \(ArtworkLoader.storedBytes / 1024) КБ")
    }

    private func songOfDayCheck() {
        SongOfDay.shared.refresh()
        if let track = SongOfDay.shared.track {
            check(true, "Песня дня", "«\(track.display.title.prefix(40))»")
        } else {
            record("Песня дня", .warning, "не выбрана — нет избранного, истории и медиатеки")
        }
    }

    /// «Незнакомое» не ставит песни, которые человек уже знает, — как бы их ни подписали
    private func knownSongsCheck() {
        func song(_ artist: String, _ title: String) -> AppleSong {
            AppleSong(id: "\(artist)|\(title)", title: title, artist: artist, album: nil, durationSeconds: 200, artworkTemplate: nil)
        }
        let taste = WaveTaste()
        taste.knownSongs.insert(title: "Сирун Яр", artist: "Арам Асатрян")
        taste.knownSongs.insert(title: "На дне feat. Егор Крид", artist: "Моргенштерн")
        taste.knownSongs.insert(title: "Miyagi - Captain", artist: "Hajime Records")
        taste.knownSongs.insert(title: "Hello", artist: "Adele")
        taste.knownSongs.insert(title: "Запись с концерта", artist: "Чей-то канал", video: "dQw4w9WgXcQ")
        let familiar = [
            song("Aram Asatryan", "Sirun Yar"),
            song("MORGENSHTERN", "На дне (feat. Егор Крид)"),
            song("Miyagi & Эндшпиль", "Captain"),
            RadioSongs.song(videoID: "dQw4w9WgXcQ", title: "Never Gonna Give You Up", artist: "Rick Astley", seconds: 213)
        ]
        let new = [song("Miyagi & Эндшпиль", "I Got Love"), song("Lionel Richie", "Hello")]
        let kept = MyWave.unheard(familiar + new, style: .discover, taste: taste).map { $0.id }
        let others = MyWave.unheard(familiar + new, style: .favorite, taste: taste)
        check(kept == new.map { $0.id } && others.count == familiar.count + new.count, "«Незнакомое» без знакомых песен",
              "знакомых \(familiar.count), новых \(new.count), осталось: \(kept.joined(separator: ", "))")
    }

    private func regionCheck() {
        let charts = AppleMusicChartsModel.shared
        let previous = AppleMusicChartsModel.regionOverride
        charts.setHomeRegionOverride("us")
        let changed = charts.homeRegion.code == "us"
        charts.setHomeRegionOverride(previous)
        check(changed && AppleMusicChartsModel.regionOverride == previous, "Мой регион", "меняется и возвращается")
    }

    // MARK: Помощники

    /// Убедиться, что что-то играет (после паузы — продолжить)
    private func ensurePlaying() async -> Bool {
        if player.playbackState == .paused, player.currentTrack != nil { player.togglePlayPause() }
        return await waitFor(15) { self.player.playbackState == .playing && self.player.currentTrack != nil }
    }

    private var stateText: String {
        let state: String
        switch player.playbackState {
        case .playing: state = "играет"
        case .paused: state = "пауза"
        case .loading: state = "загрузка"
        case .stopped: state = "остановлен"
        }
        var parts = ["плеер: \(state)", "позиция \(Self.f(player.currentTime)) с"]
        if let error = player.playbackErrorMessage { parts.append("ошибка: \(error)") }
        return parts.joined(separator: ", ")
    }

    private func check(_ ok: Bool, _ name: String, _ detail: String) {
        record(name, ok ? .passed : .failed, detail)
    }

    private func record(_ name: String, _ outcome: Outcome, _ detail: String) {
        steps.append(Step(name: name, outcome: outcome, detail: detail))
        print("SELFTEST \(Self.mark(outcome)) \(name) — \(detail)")
    }

    private func sleepFor(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Ждать условия (проверка 5 раз в секунду); true — дождались
    private func waitFor(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            await sleepFor(0.2)
        }
        return condition()
    }

    private static func f(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count / 2]
    }

    /// Сколько памяти занимает приложение (как считает iOS), МБ
    static func memoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { raw in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), raw, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576
    }
}
