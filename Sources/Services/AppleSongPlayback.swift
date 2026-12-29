import Foundation
import MediaPlayer
import MusicKit

/// Песня из каталога Apple Music. Всё, что видно на экране, — из Apple Music;
/// звук берётся из YouTube: пару находим поиском по YouTube Music (`AppleSongPlayback`).
struct AppleSong: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let durationSeconds: Int
    /// Ссылка на обложку с «{w}» и «{h}» вместо размеров
    let artworkTemplate: String?
    var trackNumber: Int? = nil
    /// Пометка Explicit (ненормативная лексика) в Apple Music; nil — неизвестно
    var isExplicit: Bool? = nil
    /// Жанры в Apple Music, главный — первым; nil — неизвестны
    var genres: [String]? = nil

    func artworkURL(size: Int) -> URL? {
        guard let template = artworkTemplate else { return nil }
        let link = template
            .replacingOccurrences(of: "{w}", with: "\(size)")
            .replacingOccurrences(of: "{h}", with: "\(size)")
            .replacingOccurrences(of: "{f}", with: "jpg")
        return URL(string: link)
    }

    var artworkKey: ArtworkKey {
        // Запись из медиатеки показываем с той же обложкой, что и там
        if let own = AppleSongPlayback.shared.ownTrack(for: id) { return own.artworkKey }
        return ArtworkKey(id: "am:" + id, title: title, localCoverURL: nil, youTubeID: nil, remoteURL: artworkURL(size: 600))
    }
}

/// Старое имя — песни чарта
typealias AppleChartSong = AppleSong

extension AppleSong {
    init(_ song: Song) {
        self.init(
            id: song.id.rawValue,
            title: song.title,
            artist: song.artistName,
            album: song.albumTitle,
            durationSeconds: Int(song.duration ?? 0),
            artworkTemplate: AppleSong.template(song.artwork),
            trackNumber: song.trackNumber,
            isExplicit: song.contentRating == .explicit,
            genres: song.genreNames
        )
    }

    /// Шаблон ссылки на обложку MusicKit: «…/1000x1000bb.jpg» → «…/{w}x{h}bb.jpg»
    static func template(_ artwork: Artwork?) -> String? {
        guard let link = artwork?.url(width: 1000, height: 1000)?.absoluteString else { return nil }
        return link.replacingOccurrences(of: "1000x1000", with: "{w}x{h}")
    }
}

/// Бесконечный список — радио или «Моя волна»: сам подкладывает песни, пока играет
protocol EndlessSource: AnyObject {
    /// Впереди осталось мало песен
    func addSongs()
    /// Песня списка зазвучала
    func songStarted(_ song: AppleSong)
    /// Песне списка поставили ♥ или сняли его
    func favoriteChanged(_ song: AppleSong, trackID: String, isFavorite: Bool)
    /// Ассистента попросили включать исполнителя чаще или не включать совсем
    func tasteChanged()
    /// Приложение открыли заново: очередь вернулась, впереди в ней `upcoming`
    func restore(context: String, upcoming: [AppleSong])
}

/// Воспроизведение песен Apple Music через YouTube: поиск пары, очередь, скачивание.
/// Пары запоминаются на устройстве (`Documents/AppleChartLinks2.json`).
final class AppleSongPlayback: ObservableObject {
    static let shared = AppleSongPlayback()

    /// Найденные на YouTube пары: id песни Apple Music → трек YouTube (с названием и обложкой Apple Music)
    @Published private(set) var resolved: [String: YouTubeTrack] = [:]
    /// Песни, которые сейчас ищем по нажатию
    @Published private(set) var resolving: Set<String> = []
    /// Чем кончился неудачный поиск: id песни → сообщение. Держится, пока песню не поищут ещё раз
    @Published private(set) var failures: [String: String] = [:]
    /// Песни, которым поставили ♥, пока ищется их пара: сердечко уже горит, в избранное попадут, когда она найдётся
    @Published private(set) var awaitingFavorite: Set<String> = []
    /// Очередь «Скачать всё»: пару на YouTube для этих песен ещё не нашли (ищем по `parallelPairs` сразу)
    @Published private(set) var waitingDownloads: [AppleSong] = [] {
        didSet { saveUnfinishedDownloads() }
    }
    /// Песни, которые скачать не вышло: их нет на YouTube, он не ответил или приложение закрыли раньше
    @Published private(set) var missedDownloads: [UnfinishedDownload<AppleSong>] = [] {
        didSet { saveUnfinishedDownloads() }
    }
    /// Песни из очереди скачивания, пару которых ищут прямо сейчас (id Apple Music)
    @Published private(set) var pairingDownloads: Set<String> = []
    /// Сколько пар для скачивания ищем сразу. Больше не стоит: много запросов подряд YouTube принимает за бота
    private static let parallelPairs = 2
    private let unfinishedFile = UnfinishedDownloadsFile<AppleSong>(name: "UnfinishedAppleDownloads.json")

    /// Список, из которого сейчас играем (альбом, чарт, выдача, радио)
    private var playingList: [AppleSong] = []
    /// Метка бесконечного списка: радио («radio:…») или волна. У альбомов и чартов её нет
    @Published private(set) var playingContext: String? = nil
    /// Номер очереди плеера, которую запустили мы: включат другой список — номер у плеера вырастет
    private var queueNumber = -1

    /// Песня Apple Music, которую сейчас играет трек YouTube из нашего списка
    func playingSong(forTrackID trackID: String) -> AppleSong? {
        playingList.first { resolved[$0.id]?.id == trackID }
    }

    /// id песен Apple Music, которые звучат этим роликом YouTube (сингл и альбом — разные id)
    func songIDs(playedBy trackID: String) -> [String] {
        resolved.filter { $0.value.id == trackID }.map { $0.key }
    }

    // MARK: Бесконечный список

    /// Сколько песен держать впереди. Меньше — радио и волна подкладывают: с запасом, чтобы хватило
    /// и на перелистывание подряд, и на медленную сеть
    static let songsAhead = 12

    private var isQueueOurs: Bool {
        queueNumber == AudioPlayerManager.shared.queueNumber
    }

    /// Плеер играет радио или волну: их очередь не кончается
    var isEndlessQueue: Bool {
        playingContext != nil && isQueueOurs
    }

    /// Плеер играет именно этот бесконечный список (или песню, которую поставили в него вручную)
    func isPlaying(context: String) -> Bool {
        playingContext == context && isQueueOurs
    }

    private var endlessSource: EndlessSource? {
        guard isEndlessQueue else { return nil }
        return playingContext == MyWave.context ? MyWave.shared : RadioPlayer.shared
    }

    /// Впереди мало песен — попросить ещё
    func askForMore() {
        guard AudioPlayerManager.shared.upNext.count < Self.songsAhead else { return }
        endlessSource?.addSongs()
    }

    /// ♥ на песне, которую подобрали радио или волна, — дальше будет больше похожего
    func favoriteChanged(trackID: String, isFavorite: Bool) {
        guard let song = playingSong(forTrackID: trackID) else { return }
        endlessSource?.favoriteChanged(song, trackID: trackID, isFavorite: isFavorite)
    }

    /// Ассистента попросили включать исполнителя чаще или не включать совсем: второй уходит из очереди сразу
    func tasteChanged() {
        guard isEndlessQueue, let context = playingContext else { return }
        let waiting = upcomingSongs
        let welcome = waiting.filter { $0.isWelcome }
        if welcome.count < waiting.count { replaceUpcoming(with: welcome, context: context) }
        endlessSource?.tasteChanged()
    }

    /// Песни списка, которые ещё впереди, — без поставленных в очередь вручную
    var upcomingSongs: [AppleSong] {
        let player = AudioPlayerManager.shared
        // Заглушка стоит в очереди и после того, как её пара нашлась: плеер подменит её, когда дойдёт до песни
        let ids = playingList.map { (queueTrack(for: $0).id, $0) } + playingList.map { (Self.placeholderPrefix + $0.id, $0) }
        let songs = Dictionary(ids, uniquingKeysWith: { first, _ in first })
        return player.upNext.filter { !player.isHandPicked($0.id) }.compactMap { songs[$0.id] }
    }

    /// После ♥ и 👎: вместо песен, которые ещё не звучали, — новые
    func replaceUpcoming(with songs: [AppleSong], context: String) {
        guard isPlaying(context: context) else { return }
        adoptOwn(songs)
        let replaced = Set((upcomingSongs + songs).map { $0.id })
        let current = AudioPlayerManager.shared.currentTrack.flatMap { playingSong(forTrackID: $0.id) }
        playingList = playingList.filter { !replaced.contains($0.id) || $0.id == current?.id } + songs.filter { $0.id != current?.id }
        AudioPlayerManager.shared.replaceUpcoming(with: songs.map { queueTrack(for: $0) })
        if let current = current { resolvePlayingListInBackground(after: current) }
    }

    /// После перезапуска приложения вернулась очередь радио или волны — пусть пополняется дальше, а не замолкает в конце
    func restoreEndless(context: String, tracks: [PlaybackSession.Track]) {
        let known = Dictionary(resolved.filter { !Self.isOwn($0.key) }.map { ($0.value.id, $0.key) }, uniquingKeysWith: { first, _ in first })
        playingList = tracks.map { track in
            if let song = track.appleSong { return song }
            let song = AppleSong(id: known[track.id] ?? "yt:" + track.id, title: track.title, artist: track.artist, album: nil,
                                 durationSeconds: Int(track.duration ?? 0), artworkTemplate: nil)
            if resolved[song.id] == nil {
                resolved[song.id] = YouTubeTrack(id: track.id, title: track.title, uploader: track.artist,
                                                 duration: song.durationSeconds, thumbnailUrl: "")
            }
            return song
        }
        playingContext = context
        queueNumber = AudioPlayerManager.shared.queueNumber
        endlessSource?.restore(context: context, upcoming: upcomingSongs)
    }

    /// Очередь, которую мы отдали плееру (чтобы дополнять её, пока она не изменилась)
    private var lastQueueIDs: [String] = []
    private var playingTask: Task<Void, Never>? = nil
    /// Номер последнего запуска списка (чтобы запоздавший поиск не перебил новый)
    private var startToken = 0
    /// Список, который включится, когда найдётся звук его песни. До этого играющий список — прежний:
    /// если песни на YouTube не окажется, радио продолжит пополняться
    private struct PendingStart {
        let songs: [AppleSong]
        let song: AppleSong
        let context: String?
        let queueNumber: Int
    }
    private var pendingStart: PendingStart? = nil
    private var browseTask: Task<Void, Never>? = nil
    private var saveScheduled = false

    private static var linksURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            // «2» — после отсева каверов и чужих версий: старые пары могли быть плохими, подбираются заново
            .appendingPathComponent("AppleChartLinks2.json")
    }

    private init() {
        // Пары из прежнего файла могли вести на каверы и чужие версии — забываем их
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.removeItem(at: documents.appendingPathComponent("AppleChartLinks.json"))
        if let data = try? Data(contentsOf: Self.linksURL),
           let links = try? JSONDecoder().decode([String: YouTubeTrack].self, from: data) {
            resolved = links
            KnownCovers.remember(links.values)
        }
        missedDownloads = unfinishedFile.load().map { UnfinishedDownload(song: $0.song, reason: $0.shownReason) }
    }

    // MARK: Воспроизведение

    /// Играть список с песни `index`; если пара на YouTube ещё не найдена — сначала ищем её
    func play(_ songs: [AppleSong], at index: Int, context: String? = nil) {
        guard songs.indices.contains(index) else { return }
        // Любой новый запуск отменяет ещё не начавшийся `playFirstAvailable`
        startToken += 1
        adoptOwn(songs)
        let song = songs[index]
        let player = AudioPlayerManager.shared
        if let track = resolved[song.id] {
            pendingStart = nil
            // Звучащую песню нажали в другом списке — это пауза, а не новый список. Раньше радио теряло здесь
            // свою метку, больше не пополнялось и замолкало
            if context == nil, track.id == player.currentTrack?.id, player.playbackState != .stopped {
                TrackActions.playOrToggle(playerTrack(for: track), in: [])
            } else {
                startPlayback(of: songs, from: song, context: context)
            }
            return
        }
        pendingStart = PendingStart(songs: songs, song: song, context: context, queueNumber: player.queueNumber)
        let started = Date()
        findPair(song) { [weak self] track, reachable in
            // Пока искали звук, включили другое — его не перебиваем
            guard let self = self, let start = self.pendingStart, start.song.id == song.id,
                  start.queueNumber == AudioPlayerManager.shared.queueNumber else { return }
            self.pendingStart = nil
            if track != nil {
                print("AppleSongPlayback: ⏱ звук для «\(song.title)» найден на YouTube за \(String(format: "%.1f", Date().timeIntervalSince(started))) с")
                self.startPlayback(of: start.songs, from: song, context: start.context)
            } else {
                Self.announceFailure(song, reachable: reachable)
            }
        }
    }

    /// «Слушать» у альбома, исполнителя, плейлиста: с первой песни без 👎
    func playFromStart(_ songs: [AppleSong]) {
        play(songs, at: songs.firstIndex { !Dislikes.shared.contains($0) } ?? 0)
    }

    /// Запустить бесконечный список (радио, волна) с первой песни, для которой нашлась пара:
    /// песня, которой нет на YouTube, не должна обрывать запуск. `spare` — песни с уже известным звуком: с них начнём,
    /// если поиск YouTube молчит. `completion(true)` — музыка пошла
    func playFirstAvailable(_ songs: [AppleSong], context: String?, spare: [AppleSong] = [], completion: @escaping (Bool) -> Void = { _ in }) {
        guard !songs.isEmpty else {
            completion(false)
            return
        }
        adoptOwn(songs)
        if let ready = songs.prefix(3).firstIndex(where: { resolved[$0.id] != nil }) {
            play(songs, at: ready, context: context)
            completion(true)
            return
        }
        startToken += 1
        let token = startToken
        Task { [weak self] in
            var reachable = false
            for (index, song) in songs.prefix(6).enumerated() {
                guard let self = self else { return }
                let search = Task { await self.resolveDetailed(song) }
                if !spare.isEmpty {
                    let quick = await withDeadline(8) { await search.value }
                    guard quick?.reachable == true else {
                        await MainActor.run {
                            guard self.startToken == token else {
                                completion(false)
                                return
                            }
                            self.play(spare + songs, at: 0, context: context)
                            completion(true)
                        }
                        // Отказ, а не долгий ответ: остальные песни списка звука тоже не найдут
                        if quick != nil { await Self.pauseBackground() }
                        return
                    }
                }
                let outcome = await search.value
                reachable = reachable || outcome.reachable
                guard outcome.track != nil else { continue }
                await MainActor.run {
                    // Пока искали, включили другое (сменили характер волны, другую станцию)
                    guard self.startToken == token else {
                        completion(false)
                        return
                    }
                    self.play(songs, at: index, context: context)
                    completion(true)
                }
                return
            }
            await MainActor.run {
                guard self?.startToken == token else {
                    completion(false)
                    return
                }
                AppRouter.shared.showToast(
                    reachable ? "Не нашли эти песни на YouTube — попробуйте ещё раз" : "YouTube не ответил — проверьте интернет и нажмите ещё раз",
                    icon: "exclamationmark.triangle.fill"
                )
                completion(false)
            }
        }
    }

    /// Перемешать список
    func shuffle(_ songs: [AppleSong]) {
        guard !songs.isEmpty else { return }
        AudioPlayerManager.shared.isShuffleEnabled = true
        adoptOwn(songs)
        let allowed = songs.indices.filter { !Dislikes.shared.contains(songs[$0]) }
        let ready = allowed.filter { resolved[songs[$0].id] != nil }
        play(songs, at: ready.randomElement() ?? allowed.randomElement() ?? Int.random(in: songs.indices))
    }

    /// Скачать песню (ищем пару на YouTube, если нужно)
    func download(_ song: AppleSong) {
        adoptOwn([song])
        if let track = resolved[song.id] {
            guard TrackActions.isDownloadable(playerTrack(for: track)) else {
                AppRouter.shared.showToast("Песня уже на iPhone", icon: "checkmark.circle.fill")
                return
            }
            startDownload(track, for: song)
            AppRouter.shared.showToast("Загрузка началась", icon: "arrow.down.circle.fill")
            return
        }
        // Пару уже ищут по нажатию на песню — скачает очередь: раньше «Скачать» в этот момент молча пропадало
        guard !resolving.contains(song.id) else {
            downloadAll([song])
            return
        }
        findPair(song) { [weak self] track, reachable in
            if let track = track {
                self?.startDownload(track, for: song)
                AppRouter.shared.showToast("Загрузка началась", icon: "arrow.down.circle.fill")
            } else {
                self?.rememberMissed(song, reachable: reachable)
                Self.announceFailure(song, reachable: reachable)
            }
        }
    }

    /// Скачать список (альбом, плейлист); ход виден в «Медиатека → Скачанное»
    func downloadAll(_ songs: [AppleSong]) {
        guard !songs.isEmpty else { return }
        let started = enqueueDownloads(songs)
        TrackActions.announceDownloads(started: started, inProgress: songs.contains(where: isDownloading))
    }

    /// Ставит в очередь песни, которых ещё нет на устройстве. Возвращает, сколько добавлено. Только главный поток
    @discardableResult
    func enqueueDownloads(_ songs: [AppleSong]) -> Int {
        adoptOwn(songs)
        var known = Set<String>()
        let fresh = songs.filter { song in
            guard known.insert(song.id).inserted, !isDownloading(song) else { return false }
            guard let track = resolved[song.id] else { return true }
            // Своя музыка с iPhone и файлы уже здесь — качать нечего
            return !DownloadManager.shared.isDownloaded(trackId: track.id) && TrackActions.isDownloadable(playerTrack(for: track))
        }
        guard !fresh.isEmpty else { return 0 }
        missedDownloads.removeAll { missed in fresh.contains { $0.id == missed.song.id } }
        waitingDownloads += fresh
        DownloadManager.shared.addToBatch(fresh.map { Self.batchKey($0.id) })
        runDownloadQueue()
        return fresh.count
    }

    /// Песня ждёт очереди или уже качается
    private func isDownloading(_ song: AppleSong) -> Bool {
        waitingDownloads.contains { $0.id == song.id }
            || DownloadManager.shared.activeDownloads[resolved[song.id]?.id ?? ""] != nil
    }

    /// Ищет пары для песен из очереди — по `parallelPairs` сразу, по порядку. Только главный поток
    private func runDownloadQueue() {
        while pairingDownloads.count < Self.parallelPairs,
              let song = waitingDownloads.first(where: { !pairingDownloads.contains($0.id) }) {
            pairingDownloads.insert(song.id)
            Task {
                let outcome = await self.resolveDetailed(song)
                await MainActor.run {
                    self.pairingDownloads.remove(song.id)
                    self.finishWaiting(song, track: outcome.track, reachable: outcome.reachable)
                    self.runDownloadQueue()
                }
            }
        }
    }

    /// Поиск пары закончился
    private func finishWaiting(_ song: AppleSong, track: YouTubeTrack?, reachable: Bool) {
        // Записи нет — пока искали, загрузку отменили
        guard waitingDownloads.contains(where: { $0.id == song.id }) else { return }
        if let track = track {
            startDownload(track, for: song)
        } else {
            rememberMissed(song, reachable: reachable)
        }
    }

    /// Пара найдена — дальше песню ведёт `DownloadManager`
    private func startDownload(_ track: YouTubeTrack, for song: AppleSong) {
        let downloads = DownloadManager.shared
        // Сначала песня встаёт в пачку под id YouTube и только потом уходит из неё под своим:
        // иначе между ними пачка опустела бы, и счёт начался бы заново
        downloads.downloadYouTubeTrack(track)
        if downloads.isDownloaded(trackId: track.id) {
            downloads.finishInBatch(Self.batchKey(song.id))
        }
        cancelWaitingDownload(song.id)
        dismissMissedDownload(song.id)
    }

    private func rememberMissed(_ song: AppleSong, reachable: Bool) {
        DownloadManager.shared.finishInBatch(Self.batchKey(song.id), failure: Self.failureMessage(reachable: reachable, title: song.title))
        cancelWaitingDownload(song.id)
        dismissMissedDownload(song.id)
        missedDownloads.append(UnfinishedDownload(song: song, reason: reachable ? "нет на YouTube" : "YouTube не ответил"))
    }

    /// Ключ песни в пачке загрузок, пока её пара на YouTube не найдена
    private static func batchKey(_ songID: String) -> String {
        placeholderPrefix + songID
    }

    func cancelWaitingDownload(_ songID: String) {
        waitingDownloads.removeAll { $0.id == songID }
        DownloadManager.shared.dropFromBatch(Self.batchKey(songID))
    }

    func cancelWaitingDownloads() {
        waitingDownloads.forEach { cancelWaitingDownload($0.id) }
    }

    func dismissMissedDownload(_ songID: String) {
        missedDownloads.removeAll { $0.song.id == songID }
    }

    private func saveUnfinishedDownloads() {
        unfinishedFile.scheduleSave {
            self.missedDownloads + self.waitingDownloads.map { UnfinishedDownload(song: $0, reason: nil) }
        }
    }

    // MARK: Поиск пары по нажатию

    /// Что сделать, когда пара найдётся: id песни → всё, о чём попросили, пока её ищут
    private var waitingForPair: [String: [(_ track: YouTubeTrack?, _ reachable: Bool) -> Void]] = [:]

    /// Найти пару и выполнить `action`. Песню, которую уже ищут, второй раз не ищем — действие дождётся того же ответа:
    /// раньше ♥, «Слушать» и меню, нажатые в этот момент, молча пропадали. Только главный поток
    private func findPair(_ song: AppleSong, then action: @escaping (_ track: YouTubeTrack?, _ reachable: Bool) -> Void) {
        waitingForPair[song.id, default: []].append(action)
        guard !resolving.contains(song.id) else { return }
        resolving.insert(song.id)
        failures[song.id] = nil
        Task { [weak self] in
            let outcome = await self?.resolveDetailed(song)
            await MainActor.run {
                guard let self = self else { return }
                let reachable = outcome?.reachable ?? false
                self.resolving.remove(song.id)
                if outcome?.track == nil {
                    self.failures[song.id] = Self.failureMessage(reachable: reachable, title: song.title)
                }
                let actions = self.waitingForPair.removeValue(forKey: song.id) ?? []
                actions.forEach { $0(outcome?.track, reachable) }
            }
        }
    }

    /// Найти пару заранее и молча: песню только что узнал Shazam — сейчас её включат или добавят в избранное.
    /// Не нашлась — причина в `failures`
    func prepare(_ song: AppleSong) {
        guard resolved[song.id] == nil else { return }
        findPair(song) { _, _ in }
    }

    /// Найти пару и выполнить действие с треком плеера (в плейлист, «играть следующим», «поделиться»)
    func withPlayerTrack(_ song: AppleSong, perform action: @escaping (PlayerTrack) -> Void) {
        if let track = resolved[song.id] {
            action(playerTrack(for: track))
            return
        }
        findPair(song) { [weak self] track, reachable in
            if let self = self, let track = track {
                action(self.playerTrack(for: track))
            } else {
                Self.announceFailure(song, reachable: reachable)
            }
        }
    }

    // MARK: ♥

    /// Горит ли ♥ у песни
    func isFavorite(_ song: AppleSong) -> Bool {
        if awaitingFavorite.contains(song.id) { return true }
        guard let track = resolved[song.id] else { return false }
        return PlaylistManager.shared.isTrackFavorite(trackId: track.id)
    }

    /// Нажали ♥. Пара ещё не найдена — сердечко загорается сразу, а в избранное песня попадёт, когда она найдётся
    func toggleFavorite(_ song: AppleSong) {
        // Второе нажатие, пока пара ищется, снимает ♥
        if awaitingFavorite.contains(song.id) {
            awaitingFavorite.remove(song.id)
            return
        }
        if let track = resolved[song.id] {
            PlaylistManager.shared.toggleFavorite(track: playlistTrack(for: song, playedBy: track))
            Self.announceFavorite(PlaylistManager.shared.isTrackFavorite(trackId: track.id))
            return
        }
        awaitingFavorite.insert(song.id)
        findPair(song) { [weak self] track, reachable in
            guard let self = self, self.awaitingFavorite.contains(song.id) else { return }
            self.awaitingFavorite.remove(song.id)
            if let track = track {
                // Песня могла быть в избранном и раньше — из другого раздела: там и остаётся
                PlaylistManager.shared.addFavorite(self.playlistTrack(for: song, playedBy: track))
                Self.announceFavorite(true)
            } else {
                Self.announceFailure(song, reachable: reachable)
            }
        }
    }

    private static func announceFavorite(_ isFavorite: Bool) {
        AppRouter.shared.showToast(isFavorite ? "Добавлено в избранное" : "Убрано из избранного",
                                   icon: isFavorite ? "heart.fill" : "heart.slash")
    }

    func playerTrack(for track: YouTubeTrack) -> PlayerTrack {
        if let own = placeholderLock.withLock({ ownTracks[track.id] }) {
            return PlayerTrack(id: own.id, title: track.title, artist: track.uploader, sourceName: own.sourceName,
                               localURL: own.localURL, remoteURL: own.remoteURL, googleFileId: own.googleFileId,
                               localCoverURL: own.localCoverURL, duration: own.duration)
        }
        // В плеере — обложка из того же списка, где песню выбрали
        KnownCovers.remember(track.thumbnailUrl, for: track.id)
        return PlayerTrack(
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

    // MARK: Записи пользователя

    /// Песня из медиатеки или плейлиста пользователя: «own:» и id его трека. Ни в каталоге, ни на YouTube её не ищут —
    /// играет та самая запись
    static let ownPrefix = "own:"

    static func isOwn(_ songID: String) -> Bool {
        songID.hasPrefix(ownPrefix)
    }

    static func ownSong(_ track: PlayerTrack, shown: TrackText.Display) -> AppleSong {
        AppleSong(id: ownPrefix + track.id, title: shown.title, artist: shown.artist, album: nil,
                  durationSeconds: Int(track.duration ?? 0), artworkTemplate: nil)
    }

    /// id трека → как он записан у пользователя (под `placeholderLock`)
    private var ownTracks: [String: PlayerTrack] = [:]

    func ownTrack(for songID: String) -> PlayerTrack? {
        guard Self.isOwn(songID) else { return nil }
        return placeholderLock.withLock { ownTracks[String(songID.dropFirst(Self.ownPrefix.count))] }
    }

    /// Песни, звук которых искать не нужно: у выбранных YouTube («yt:») ролик записан в id, а записи для «own:» — в медиатеке
    /// и плейлистах. Не нашлось (песню удалили, она была в облаке) — её поищут на YouTube по названию, как любую другую.
    /// Только главный поток
    func adoptOwn(_ songs: [AppleSong]) {
        var chosen: [String: YouTubeTrack] = [:]
        for song in songs where resolved[song.id] == nil {
            guard let video = RadioSongs.video(of: song) else { continue }
            chosen[song.id] = RadioSongs.track(for: song, video: video)
            YouTubeService.shared.rememberTrack(video)
        }
        if !chosen.isEmpty { resolved.merge(chosen) { known, _ in known } }

        let wanted = songs.filter { Self.isOwn($0.id) && resolved[$0.id] == nil }
        guard !wanted.isEmpty else { return }
        var tracks: [String: PlayerTrack] = [:]
        for track in PlaylistManager.shared.playlists.flatMap({ $0.tracks }) { tracks[track.id] = track.toPlayerTrack() }
        for track in LibraryStore.shared.tracks { tracks[track.id] = track.toPlayerTrack() }
        var links = resolved
        for song in wanted {
            guard let track = tracks[String(song.id.dropFirst(Self.ownPrefix.count))] else { continue }
            let isOnYouTube = TrackActions.isDownloadable(track)
            guard isOnYouTube || Self.isOnDevice(track) else { continue }
            placeholderLock.withLock { ownTracks[track.id] = track }
            links[song.id] = YouTubeTrack(id: track.id, title: song.title, uploader: song.artist, duration: song.durationSeconds,
                                          thumbnailUrl: isOnYouTube ? "https://img.youtube.com/vi/\(track.id)/hqdefault.jpg" : "")
        }
        resolved = links
    }

    private static func isOnDevice(_ track: PlayerTrack) -> Bool {
        guard let url = track.localURL else { return false }
        return url.scheme == "ipod-library" || FileManager.default.fileExists(atPath: url.path)
    }

    /// Песня в том виде, в каком её кладут в плейлист: своя — ровно так, как уже записана в медиатеке
    func playlistTrack(for song: AppleSong, playedBy track: YouTubeTrack) -> PlaylistTrack {
        (ownTrack(for: song.id) ?? playerTrack(for: track)).toPlaylistTrack()
    }

    /// Пара известна заранее (радио: песню выбрал YouTube) — искать не нужно. Вызывать с главного потока
    func preset(_ track: YouTubeTrack, for songID: String) {
        YouTubeService.shared.rememberTrack(track)
        resolved[songID] = track
        scheduleSave()
    }

    /// Пары, найденные на других устройствах. Свои не меняются
    func preset(_ tracks: [String: YouTubeTrack]) {
        let new = tracks.filter { resolved[$0.key] == nil }
        guard !new.isEmpty else { return }
        resolved.merge(new) { own, _ in own }
        scheduleSave()
    }

    /// id трека YouTube, которым играет песня (если пара уже найдена)
    func youTubeID(for song: AppleSong) -> String? {
        resolved[song.id]?.id
    }

    private static func failureMessage(reachable: Bool, title: String) -> String {
        reachable ? "«\(title)» нет на YouTube" : "YouTube не ответил — проверьте интернет и нажмите ещё раз"
    }

    private static func announceFailure(_ song: AppleSong, reachable: Bool) {
        AppRouter.shared.showToast(failureMessage(reachable: reachable, title: song.title), icon: "exclamationmark.triangle.fill")
    }

    /// Очередь — весь список по порядку: песни с найденной парой — сразу треками YouTube,
    /// остальные — заглушками («am:…»), пару для них плеер найдёт, когда до них дойдёт (или заранее).
    /// Песен с 👎 в ней нет — кроме той, которую включили сами
    private func queue(playing currentID: String) -> [PlayerTrack] {
        var seen = Set<String>()
        return playingList.compactMap { song in
            let track = queueTrack(for: song)
            guard track.id == currentID || !Dislikes.shared.contains(song) else { return nil }
            return seen.insert(track.id).inserted ? track : nil
        }
    }

    private func queueTrack(for song: AppleSong) -> PlayerTrack {
        if let track = resolved[song.id] {
            return playerTrack(for: track)
        }
        return placeholderTrack(for: song)
    }

    private func startPlayback(of songs: [AppleSong], from song: AppleSong, context: String?) {
        guard let track = resolved[song.id] else { return }
        playingList = songs
        playingContext = context
        let start = playerTrack(for: track)
        HapticManager.shared.triggerImpact(style: .medium)
        let player = AudioPlayerManager.shared
        if playingContext == nil {
            TrackActions.playOrToggle(start, in: queue(playing: start.id))
        } else {
            // Радио и волна начинаются заново, даже если их первая песня уже звучит
            player.play(track: start, in: queue(playing: start.id))
        }
        queueNumber = player.queueNumber
        lastQueueIDs = player.activeQueue.map { $0.id }
        currentTrackChanged(start.id)
    }

    // MARK: Заглушки в очереди

    static let placeholderPrefix = "am:"

    static func isPlaceholder(_ trackID: String) -> Bool {
        trackID.hasPrefix(placeholderPrefix)
    }

    /// Песни заглушек (id заглушки → песня Apple Music)
    private var placeholderSongs: [String: AppleSong] = [:]
    private let placeholderLock = NSLock()

    /// Трек-заглушка: название, исполнитель и длительность из Apple Music, звука пока нет
    func placeholderTrack(for song: AppleSong) -> PlayerTrack {
        let id = Self.placeholderPrefix + song.id
        placeholderLock.withLock { placeholderSongs[id] = song }
        return PlayerTrack(
            id: id,
            title: song.title,
            artist: song.artist,
            sourceName: "Apple Music",
            localURL: nil,
            remoteURL: nil,
            googleFileId: nil,
            localCoverURL: nil,
            duration: song.durationSeconds > 0 ? Double(song.durationSeconds) : nil
        )
    }

    /// Обложка заглушки (для очереди и мини-плеера)
    func placeholderArtworkURL(_ trackID: String) -> URL? {
        placeholderLock.withLock { placeholderSongs[trackID] }?.artworkURL(size: Int(ArtworkLoader.playerPixels))
    }

    /// Пара уже найдена — готовый трек YouTube вместо заглушки
    /// Песня Apple Music за заглушкой (для сохранения очереди между запусками)
    func placeholderSong(for trackID: String) -> AppleSong? {
        placeholderLock.withLock { placeholderSongs[trackID] }
    }

    /// Вернуть заглушку после перезапуска приложения (очередь восстановлена из файла)
    func registerPlaceholder(_ song: AppleSong) {
        let id = Self.placeholderPrefix + song.id
        placeholderLock.withLock { placeholderSongs[id] = song }
    }

    func resolvedTrack(forPlaceholder trackID: String) -> PlayerTrack? {
        guard let song = placeholderLock.withLock({ placeholderSongs[trackID] }),
              let track = resolved[song.id] else { return nil }
        return playerTrack(for: track)
    }

    /// Найти пару для заглушки по-настоящему (как при нажатии на песню)
    func resolvePlaceholder(_ trackID: String) async -> (track: PlayerTrack?, reachable: Bool) {
        guard let song = placeholderLock.withLock({ placeholderSongs[trackID] }) else { return (nil, false) }
        let outcome = await resolveDetailed(song)
        guard let found = outcome.track else { return (nil, outcome.reachable) }
        return await MainActor.run { (self.playerTrack(for: found), true) }
    }

    /// Плеер перешёл к треку: ищем пары для следующих песен списка, а радио и волна следят, хватает ли песен впереди
    func currentTrackChanged(_ youTubeID: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.currentTrackChanged(youTubeID) }
            return
        }
        guard isQueueOurs else { return }
        // Песню могли поставить в очередь вручную — радио и волна всё равно готовятся
        askForMore()
        guard let song = playingSong(forTrackID: youTubeID) else { return }
        endlessSource?.songStarted(song)
        resolvePlayingListInBackground(after: song)
    }

    /// Очередь альбома или чарта кончилась, а в списке ещё есть песни без пары (фоновый поиск отстал
    /// или отдыхает после сбоев) — находим следующую по-настоящему и продолжаем. Радио и волна ждут новых песен сами
    @discardableResult
    func continueAfterQueueEnd(currentTrackID: String) -> Bool {
        guard let index = playingList.firstIndex(where: { resolved[$0.id]?.id == currentTrackID }) else { return false }
        let candidates = Array(playingList[(index + 1)...].filter { !Dislikes.shared.contains($0) }.prefix(6))
        guard !candidates.isEmpty else { return false }
        print("AppleSongPlayback: очередь кончилась — ищем следующую песню списка (\(candidates.count) на выбор)")
        Task { [weak self] in
            for song in candidates {
                guard let self = self else { return }
                guard await self.resolve(song) != nil else { continue }
                await MainActor.run {
                    // Пока искали, человек мог включить что-то другое
                    guard self.playingContext == nil,
                          AudioPlayerManager.shared.currentTrack?.id == currentTrackID,
                          let position = self.playingList.firstIndex(of: song) else { return }
                    self.play(self.playingList, at: position)
                }
                return
            }
        }
        return true
    }

    /// Дописать песни в конец играющего списка (радио и волна): сразу и в очередь плеера — заглушками, если пары ещё нет.
    /// Песня, которая уже отзвучала, может прийти снова и переезжает в конец
    func appendToPlayingList(_ songs: [AppleSong], context: String) {
        guard isPlaying(context: context) else { return }
        let current = AudioPlayerManager.shared.currentTrack.flatMap { playingSong(forTrackID: $0.id) }
        let ahead = Set(upcomingSongs.map { $0.id } + [current?.id].compactMap { $0 })
        let fresh = songs.filter { !ahead.contains($0.id) }
        guard !fresh.isEmpty else { return }
        adoptOwn(fresh)
        let ids = Set(fresh.map { $0.id })
        playingList.removeAll { ids.contains($0.id) }
        playingList.append(contentsOf: fresh)
        AudioPlayerManager.shared.appendTracks(fresh.map { queueTrack(for: $0) })
        if let current = current { resolvePlayingListInBackground(after: current) }
    }

    /// Когда фоном нашлись новые пары, дополняем «Далее», если в плеере всё ещё наш список без ручных правок
    private func refreshUpNext() {
        let player = AudioPlayerManager.shared
        guard !lastQueueIDs.isEmpty, !player.isShuffleEnabled,
              let current = player.currentTrack,
              player.activeQueue.map({ $0.id }) == lastQueueIDs else { return }
        let ordered = queue(playing: current.id)
        guard ordered.count > lastQueueIDs.count,
              let index = ordered.firstIndex(where: { $0.id == current.id }) else { return }
        player.replaceUpNext(with: Array(ordered[(index + 1)...]))
        lastQueueIDs = player.activeQueue.map { $0.id }
    }

    // MARK: Фоновый поиск пар

    /// Заранее найти пары для списка на экране (чарт, альбом) — тогда песни стартуют мгновенно
    func prefetch(_ songs: [AppleSong], limit: Int = 8) {
        browseTask?.cancel()
        adoptOwn(songs)
        guard !Self.isBackgroundPaused else { return }
        let pending = Array(songs.filter { resolved[$0.id] == nil }.prefix(limit))
        let resolving = pending.isEmpty ? nil : resolveTask(for: pending, afterBatch: nil)
        // Первые две песни включают чаще всего (и «Слушать») — ссылку на звук для них тоже готовим заранее.
        // Если ссылки дорогие (быстрый путь не работает, только YouTubeKit) — одну: каждая отнимает секунды процессора
        let first = Array(songs.prefix(YouTubeService.shared.isExtractionExpensive ? 1 : 2))
        browseTask = Task { [weak self] in
            if let resolving = resolving {
                await withTaskCancellationHandler {
                    await resolving.value
                } onCancel: {
                    resolving.cancel()
                }
            }
            for song in first {
                guard !Task.isCancelled, let self = self else { return }
                guard let videoID = await MainActor.run(body: { self.onlineID(for: song) }) else { continue }
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    YouTubeService.shared.getAudioURL(for: videoID) { _ in continuation.resume() }
                }
            }
        }
    }

    /// id ролика, если песня играет из интернета (файлам на iPhone ссылка не нужна)
    private func onlineID(for song: AppleSong) -> String? {
        guard let track = resolved[song.id], !DownloadManager.shared.isDownloaded(trackId: track.id),
              TrackActions.isDownloadable(playerTrack(for: track)) else { return nil }
        return track.id
    }

    private func resolvePlayingListInBackground(after song: AppleSong) {
        playingTask?.cancel()
        let start = (playingList.firstIndex(of: song) ?? -1) + 1
        guard start < playingList.count else { return }
        // Фоновый поиск отдыхает после сбоев — но следующую песню всё равно находим заранее (одну):
        // иначе в конце трека пришлось бы ждать поиска, и музыка прерывалась бы
        if Self.isBackgroundPaused {
            guard let next = playingList[start...].first(where: { resolved[$0.id] == nil }),
                  playingList[start...].prefix(2).contains(next) else { return }
            playingTask = Task { [weak self] in
                guard let self = self else { return }
                _ = await self.resolveDetailed(next)
                if Task.isCancelled { return }
                await MainActor.run { self.refreshUpNext() }
            }
            return
        }
        let pending = Array(playingList[start...].filter { resolved[$0.id] == nil }.prefix(8))
        guard !pending.isEmpty else { return }
        playingTask = resolveTask(for: pending) { [weak self] in self?.refreshUpNext() }
    }

    /// После сбоев запросов фоновый поиск отдыхает: много запросов подряд YouTube принимает за бота.
    /// `isRefusal` — связь есть, а на поиск YouTube не отвечает
    private static var backgroundPause: (until: Date, isRefusal: Bool)? = nil
    private static let pauseLock = NSLock()

    private static var currentPause: (until: Date, isRefusal: Bool)? {
        pauseLock.withLock { backgroundPause.flatMap { $0.until > Date() ? $0 : nil } }
    }

    private static var isBackgroundPaused: Bool {
        currentPause != nil
    }

    /// YouTube не отвечает на поиск: звук найдётся только у песен, ролик которых уже известен
    var isSearchSilent: Bool {
        Self.currentPause?.isRefusal ?? false
    }

    private static func pauseBackground() async {
        // Пропал интернет — поиск ни при чём, долго отдыхать незачем
        let isRefusal = await NetworkCheck.isYouTubeReachable()
        pauseLock.withLock { backgroundPause = (Date().addingTimeInterval(isRefusal ? 600 : 30), isRefusal) }
        print("AppleSongPlayback: фоновый поиск пар на YouTube приостановлен (\(isRefusal ? "YouTube не отвечает на поиск" : "нет связи"))")
        guard isRefusal else { return }
        await MyWave.shared.keepKnownSongs()
    }

    /// По 2 запроса одновременно, сверху вниз, с паузой между парами.
    /// В фоне — только поиск песен YouTube Music (клипы и обычный YouTube — по нажатию)
    private func resolveTask(for pending: [AppleSong], afterBatch: (() -> Void)?) -> Task<Void, Never> {
        let model = self
        return Task {
            var index = 0
            var failures = 0
            while index < pending.count {
                if Task.isCancelled || Self.isBackgroundPaused { return }
                let batch = Array(pending[index..<min(index + 2, pending.count)])
                let reached = await withTaskGroup(of: Bool.self) { group -> Int in
                    for song in batch {
                        group.addTask { await model.resolveDetailed(song, thorough: false).reachable }
                    }
                    var count = 0
                    for await ok in group where ok { count += 1 }
                    return count
                }
                failures = reached == 0 ? failures + 1 : 0
                if failures >= 2 {
                    await Self.pauseBackground()
                    return
                }
                index += batch.count
                if let afterBatch = afterBatch {
                    await MainActor.run { afterBatch() }
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    // MARK: Поиск пары на YouTube

    @discardableResult
    func resolve(_ song: AppleSong) async -> YouTubeTrack? {
        await resolveDetailed(song).track
    }

    /// Ищет пару на YouTube. `reachable == false` — YouTube не ответил ни на один запрос (сеть), а не «не нашли»
    /// `thorough == false` (фон): только поиск песен YouTube Music, без клипов и обычного YouTube
    /// (где YouTube Music не отвечает на поиск — один запрос к обычному YouTube)
    func resolveDetailed(_ requested: AppleSong, thorough: Bool = true) async -> (track: YouTubeTrack?, reachable: Bool) {
        let known: YouTubeTrack? = await MainActor.run {
            self.adoptOwn([requested])
            return self.resolved[requested.id]
        }
        if let known = known { return (known, true) }
        let song = await Self.withLength(requested)

        let primaryArtist = Self.primaryArtist(song.artist)
        let clean = Self.cleanTitle(song.title)
        var queries: [String] = []
        var variants = ["\(primaryArtist) \(clean)"]
        // Apple Music пишет исполнителя кириллицей или армянскими буквами, а на YouTube он числится латиницей
        if let latin = NameMatching.latinName(primaryArtist) {
            variants.append("\(latin) \(clean)")
        }
        variants += ["\(song.artist) \(song.title)", "\(clean) \(song.artist)"]
        for query in variants where !queries.contains(query) {
            queries.append(query)
        }
        if !thorough {
            queries = Array(queries.prefix(1))
        }

        var reachable = false
        var loose: [YouTubeTrack] = []
        var best: YouTubeTrack? = nil

        // В стране, где YouTube Music не отдаёт результаты поиска, его не спрашиваем — сразу обычный YouTube
        var musicUnavailable = YouTubeService.shared.isMusicSearchUnavailable

        // 1. Песни YouTube Music: сначала «исполнитель + название без feat.», потом полные варианты
        for query in queries where !musicUnavailable {
            // Фоновые запросы — без идентификатора посетителя (см. searchMusicSongs)
            var result = await YouTubeService.shared.searchMusicSongs(query: query, anonymous: !thorough)
            if result == nil && thorough {
                // Сбой сети или лимит — одна повторная попытка
                try? await Task.sleep(nanoseconds: 800_000_000)
                result = await YouTubeService.shared.searchMusicSongs(query: query)
            }
            guard let tracks = result?.tracks else { continue }
            reachable = true
            // На обычный запрос ни одной песни — YouTube Music здесь молчит: другие варианты и клипы у него не спрашиваем
            if tracks.isEmpty {
                musicUnavailable = true
                break
            }
            // У исполнителя с десятками песен нужная бывает ниже шестой строки выдачи
            let top = Array(tracks.prefix(10))
            if let strict = Self.strictMatch(top, for: song) {
                best = strict
                break
            }
            // «Примерный» запасной вариант (только по длине) — по-прежнему из первых шести
            if loose.isEmpty { loose = Array(top.prefix(6)) }
        }

        // В фоне на этом останавливаемся: точной пары нет — найдём по нажатию
        // (если YouTube Music в стране не работает — фон ищет в обычном YouTube, одним запросом)
        if !thorough && best == nil && !musicUnavailable {
            return (nil, reachable)
        }

        // 2. Видео YouTube Music (клипы, если песни в каталоге нет)
        for query in queries.prefix(2) where best == nil && !musicUnavailable {
            guard let videos = await YouTubeMusicAPI.search(query: query, scope: .videos) else { continue }
            reachable = true
            let top = videos.items.prefix(6).map { $0.youTubeTrack }
            if let strict = Self.strictMatch(top, for: song) {
                best = strict
            } else if loose.isEmpty {
                loose = top
            }
        }

        // 3. Обычный YouTube: у малоизвестных исполнителей песня бывает только там.
        //    Отсюда берём только с совпадающим названием — первый попавшийся ролик может оказаться чужим
        for query in queries.prefix(thorough ? 2 : 1) where best == nil {
            guard let videos = await YouTubeChannelAPI.searchVideos(query: query) else { continue }
            reachable = true
            let top = Array(videos.prefix(8))
            best = Self.strictMatch(top, for: song) ?? Self.bestMatch(top, for: song, requireTitle: true)
        }

        // 4. Ничего точного — лучшее из YouTube Music (название совпадает, иначе первый результат)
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
        return await MainActor.run { () -> (track: YouTubeTrack?, reachable: Bool) in
            // Песню могли искать одновременно в фоне и по нажатию. Остаётся первая пара: ей уже могли поставить ♥
            if let first = self.resolved[requested.id] { return (first, true) }
            self.resolved[requested.id] = track
            KnownCovers.remember(track.thumbnailUrl, for: track.id)
            self.scheduleSave()
            MyWave.shared.pairFound(requested, video: track.id)
            return (track, true)
        }
    }

    /// Shazam не сообщает длительность, а по ней выбирается запись (альбомная, а не клип со вступлением или сборник).
    /// Её знает Apple Music — если доступ к нему есть
    private static func withLength(_ song: AppleSong) async -> AppleSong {
        guard song.durationSeconds == 0, Int(song.id) != nil, AppleCatalog.isAvailable else { return song }
        return await withDeadline(3) { try? await AppleCatalog.song(id: song.id) } ?? song
    }

    static func primaryArtist(_ artist: String) -> String {
        let first = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first ?? artist
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? artist : trimmed
    }

    /// Другая загрузка той же песни среди роликов обычного YouTube
    static func sameSong(as track: YouTubeTrack, in candidates: [YouTubeTrack]) -> YouTubeTrack? {
        let shown = track.display
        return strictMatch(candidates, for: AppleSong(id: track.id, title: shown.title, artist: shown.artist, album: nil,
                                                      durationSeconds: track.duration, artworkTemplate: nil))
    }

    /// Совпадают и название, и исполнитель. Из нескольких таких — ближайшая по длительности:
    /// «(Extended Mix)», «(Live)» и клипы со вступлением иначе проходили бы как та же песня,
    /// и звук (а с ним и таймкоды текста) расходился бы с альбомной версией
    private static func strictMatch(_ candidates: [YouTubeTrack], for song: AppleSong) -> YouTubeTrack? {
        let wantedTitle = AppleMusicCatalog.normalized(cleanTitle(song.title))
        let wantedArtist = AppleMusicCatalog.normalized(primaryArtist(song.artist))
        guard !wantedTitle.isEmpty else { return nil }
        let matches = candidates.filter { track in
            // Кавер, караоке, живая запись, ускоренная версия и т. п. — не та песня
            guard !TrackQuality.introducesJunk(candidate: track.title, original: song.title) else { return false }
            let title = AppleMusicCatalog.normalized(cleanTitle(track.display.title))
            let artistText = track.display.artist + " " + track.uploader + " " + track.title
            let artist = AppleMusicCatalog.normalized(artistText)
            var titleOK = !title.isEmpty && (title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title)
                || AppleMusicCatalog.normalized(track.title).contains(wantedTitle))
            // Название иначе написано (кириллица/латиница, «Varderi Partez» и «Varteri Bardez / Yes Tsarav Em»)
            if !titleOK {
                titleOK = NameMatching.titlesAlike(track.display.title, song.title)
                    || NameMatching.titlesAlike(track.title, song.title)
            }
            guard titleOK else { return false }
            // «Арам Асатрян» (Apple Music) и «Aram Asatryan» (YouTube) — один исполнитель
            return wantedArtist.isEmpty || artist.contains(wantedArtist)
                || NameMatching.contains(artistText, primaryArtist(song.artist))
        }
        guard song.durationSeconds > 0 else { return matches.first }
        func gap(_ track: YouTubeTrack) -> Int {
            track.duration > 0 ? abs(track.duration - song.durationSeconds) : 15
        }
        // Почти та же длина — та же запись; иначе — с официального канала, если не сильно длиннее/короче;
        // сильно другая длина (часовой повтор, отрывок, концертная версия) — не берём совсем
        if let same = matches.filter({ gap($0) <= 4 }).min(by: { gap($0) < gap($1) }) {
            return same
        }
        let near = matches.filter { gap($0) <= 25 }
        if let official = near.first(where: { isOfficial($0, for: song) }) ?? near.first {
            return official
        }
        return matches.first { gap($0) <= TrackQuality.allowedGap(song.durationSeconds) }
    }

    /// Канал исполнителя, «… - Topic» (официальный звук YouTube) или VEVO
    private static func isOfficial(_ track: YouTubeTrack, for song: AppleSong) -> Bool {
        let uploader = track.uploader.lowercased()
        if uploader.hasSuffix("- topic") || uploader.contains("vevo") { return true }
        let artist = AppleMusicCatalog.normalized(primaryArtist(song.artist))
        return !artist.isEmpty && AppleMusicCatalog.normalized(track.uploader).contains(artist)
    }

    /// Совпадает название (с точностью до «feat.» и ремастеров) и исполнитель; иначе — первый результат
    private static func bestMatch(_ all: [YouTubeTrack], for song: AppleSong, requireTitle: Bool = false) -> YouTubeTrack? {
        // Каверы, караоке, живые записи и т. п. и ролики совсем другой длины — не рассматриваем
        let candidates = all.filter { track in
            guard !TrackQuality.introducesJunk(candidate: track.title, original: song.title) else { return false }
            guard song.durationSeconds > 0, track.duration > 0 else { return true }
            return abs(track.duration - song.durationSeconds) <= TrackQuality.allowedGap(song.durationSeconds)
        }
        let wantedTitle = AppleMusicCatalog.normalized(cleanTitle(song.title))
        let wantedArtist = AppleMusicCatalog.normalized(primaryArtist(song.artist))

        func titleMatches(_ track: YouTubeTrack) -> Bool {
            let title = AppleMusicCatalog.normalized(cleanTitle(track.display.title))
            guard !title.isEmpty, !wantedTitle.isEmpty else { return false }
            return title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title)
                || NameMatching.titlesAlike(track.display.title, song.title)
        }
        func artistMatches(_ track: YouTubeTrack) -> Bool {
            let artistText = track.display.artist + " " + track.uploader
            let artist = AppleMusicCatalog.normalized(artistText)
            return wantedArtist.isEmpty || artist.contains(wantedArtist)
                || NameMatching.contains(artistText, primaryArtist(song.artist))
        }
        func durationClose(_ track: YouTubeTrack) -> Bool {
            song.durationSeconds == 0 || track.duration == 0 || abs(track.duration - song.durationSeconds) <= 20
        }

        /// Обе длительности известны и почти равны
        func sameLength(_ track: YouTubeTrack, within seconds: Int) -> Bool {
            song.durationSeconds > 0 && track.duration > 0 && abs(track.duration - song.durationSeconds) <= seconds
        }

        // Похожее название у другого исполнителя («Не виновен, но прости») берём, только если совпадает длина
        let titled = candidates.first { titleMatches($0) && artistMatches($0) && durationClose($0) }
            ?? candidates.first { titleMatches($0) && artistMatches($0) }
            ?? candidates.first { titleMatches($0) && sameLength($0, within: 5) }
        if requireTitle { return titled }
        // Название другое (перевод, транслит) — только при совпадении длины до 3 секунд
        return titled ?? candidates.first { sameLength($0, within: 3) }
    }

    /// Без «(feat. …)», «[Remastered]» и т.п.
    static func cleanTitle(_ title: String) -> String {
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.saveNow() }
    }

    /// Записать найденные пары, если они ещё ждут записи
    func saveNow() {
        guard saveScheduled else { return }
        saveScheduled = false
        // Записи пользователя в файл не пишем: их каждый раз берём из медиатеки
        var links = resolved.filter { !Self.isOwn($0.key) }
        if links.count > 3000 {
            // Оставляем пары для текущего списка
            let keep = Set(playingList.map { $0.id })
            links = links.filter { keep.contains($0.key) }
            resolved = resolved.filter { Self.isOwn($0.key) || keep.contains($0.key) }
        }
        if let data = try? JSONEncoder().encode(links) {
            try? data.write(to: Self.linksURL, options: .atomic)
        }
    }
}

// MARK: - Данные Apple Music для текущего трека

/// Название, исполнитель и альбом из Apple Music для трека с YouTube, который сейчас играет.
/// Плеер, мини-плеер и экран блокировки показывают их вместо подписей YouTube.
final class NowPlayingAppleInfo: ObservableObject {
    static let shared = NowPlayingAppleInfo()

    @Published private(set) var trackID: String? = nil
    @Published private(set) var info: AppleMusicSongInfo? = nil

    private let lock = NSLock()
    private var cache: [String: AppleMusicSongInfo] = [:]

    private init() {}

    /// Уже найденные данные для трека (можно вызывать с любого потока)
    func cached(for trackID: String) -> AppleMusicSongInfo? {
        lock.withLock { cache[trackID] }
    }

    /// Подписи для экрана: из Apple Music, если нашлись, иначе очищенные подписи трека
    func display(for track: PlayerTrack) -> TrackText.Display {
        // Эфир: станция и песня, которая в ней сейчас звучит
        if LiveRadio.isLive(track) {
            return TrackText.Display(title: track.title, artist: LiveRadio.shared.nowPlaying ?? track.artist)
        }
        if let info = cached(for: track.id) {
            return TrackText.Display(title: info.title, artist: info.artist)
        }
        return track.display
    }

    /// Вызывается при смене трека
    func trackChanged(_ track: PlayerTrack) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.trackChanged(track) }
            return
        }
        guard track.id != trackID else { return }
        trackID = track.id
        info = cached(for: track.id)
        guard info == nil, AppleMusicCatalog.isActive,
              track.sourceName.contains("YouTube") else { return }

        let display = track.display
        let id = track.id
        Task {
            guard let found = await AppleMusicCatalog.shared.song(title: display.title, artist: display.artist) else { return }
            self.lock.withLock { self.cache[id] = found }
            DispatchQueue.main.async {
                guard self.trackID == id else { return }
                self.info = found
                // Экран блокировки
                let center = MPNowPlayingInfoCenter.default()
                center.nowPlayingInfo?[MPMediaItemPropertyTitle] = found.title
                center.nowPlayingInfo?[MPMediaItemPropertyArtist] = found.artist
                if let album = found.album, !album.isEmpty {
                    center.nowPlayingInfo?[MPMediaItemPropertyAlbumTitle] = album
                }
            }
        }
    }
}
