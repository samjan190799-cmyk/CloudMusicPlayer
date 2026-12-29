import Foundation
import AVFoundation
import MediaPlayer
import Combine
import UIKit

/// Состояние воспроизведения
enum PlaybackState {
    case stopped
    case playing
    case paused
    case loading
}

/// Режим повтора треков
enum RepeatMode {
    case none
    case one
    case all
}

/// Модель единого трека для плеера (обобщает локальные и облачные треки)
struct PlayerTrack: Identifiable, Equatable {
    let id: String
    let title: String
    let artist: String
    let sourceName: String // "Медиатека", "YouTube Music", "Apple Music" (раньше ещё облака: Google Drive, Яндекс Диск — убраны)
    let localURL: URL?
    let remoteURL: URL?
    let googleFileId: String? // Для получения авторизованного запроса
    var localCoverURL: URL? = nil // Локальный путь к обложке
    var duration: Double? = nil
    
    static func == (lhs: PlayerTrack, rhs: PlayerTrack) -> Bool {
        return lhs.id == rhs.id
    }
}

/// Менеджер воспроизведения аудио
class AudioPlayerManager: NSObject, ObservableObject {
    static let shared = AudioPlayerManager()
    
    @Published var currentTrack: PlayerTrack?
    @Published var playbackState: PlaybackState = .stopped
    @Published var currentTime: Double = 0.0
    @Published var duration: Double = 0.0
    @Published var volume: Float = 1.0 {
        didSet {
            player?.volume = volume
        }
    }
    @Published var isMuted = false {
        didSet {
            player?.isMuted = isMuted
        }
    }
    @Published var repeatMode: RepeatMode = .none
    @Published var isShuffleEnabled = false
    @Published var isBuffering = false // Индикатор буферизации для UI
    /// Понятное пользователю сообщение о сбое воспроизведения (показывается баннером)
    @Published var playbackErrorMessage: String? = nil
    
    // Настройки для Аудиокниг и Подкастов (Скорость, Таймер Сна, Перемотка)
    @Published var playbackRate: Float = 1.0
    @Published var sleepTimerTimeRemaining: TimeInterval? = nil
    private var sleepTimer: Timer? = nil
    
    // Очередь треков
    @Published var playlist: [PlayerTrack] = []
    @Published private var shuffledPlaylist: [PlayerTrack] = []
    private var currentTrackIndex: Int = -1
    
    /// Технический код последнего сбоя (показывается в сообщении об ошибке)
    private var lastFailureDetail: String? = nil

    // Ретрай при ошибках воспроизведения (макс 2 попытки)
    private var retryCount = 0
    private let maxRetries = 2
    /// Сколько станций эфира подряд не открылось (без сети «вперёд» иначе крутило бы их по кругу)
    private var liveFailureStreak = 0

    
    private var player: AVPlayer?

    /// Скорость загрузки текущей песни из сети, Мбит/с (по журналу AVPlayer; nil — неизвестна или поток через локальный прокси)
    var networkMbps: Double? {
        guard let item = player?.currentItem,
              let url = (item.asset as? AVURLAsset)?.url, !url.isFileURL, url.host != "127.0.0.1",
              let event = item.accessLog()?.events.last, event.observedBitrate > 0 else { return nil }
        return event.observedBitrate / 1_000_000
    }
    private var timeObserverToken: Any?

    /// Следующий трек, подготовленный заранее: ссылка получена, поток открыт или короткий файл уже скачан.
    /// Тогда после окончания текущей песни следующая стартует без паузы на поиск и открытие потока.
    /// Следующий трек, заранее открытый в отдельном беззвучном плеере с уже загруженным началом (preroll):
    /// переключение на него мгновенное — плеер просто становится основным
    private struct WarmNext {
        let trackID: String
        let player: AVPlayer
        let item: AVPlayerItem
        var createdAt = Date()
    }
    private var warmNext: WarmNext?
    private var warmingID: String?
    private var warmStatus: AnyCancellable?
    private var warmWork: DispatchWorkItem?
    /// Файлы YouTube (DASH m4a) AVFoundation читает с длительностью вдвое больше настоящей
    /// (213 с звука, а файл «длится» 426 с). Часы плеера идут с обычной скоростью, звук играет
    /// подряд и кончается на настоящей длине, дальше — тишина до «удвоенного» конца.
    /// `timeScale = 2` отмечает такой файл: показываем настоящую длительность и заканчиваем трек на ней сами.
    /// Перемотка — 1:1 (`timeOffset` остаётся 0; пересчёт «×2» уводил перемотку в тишину).
    private var timeScale: Double = 1.0
    private var timeOffset: Double = 0
    /// Конец уже обработан (чтобы не переключить трек дважды)
    private var endHandled = false
    /// Настоящая длительность потоков YouTube (параметр `dur` в ссылке googlevideo), по id трека
    private var streamDurations: [String: Double] = [:]
    private let streamDurationsLock = NSLock()

    /// «Сторож» конца трека: если позиция у самого конца перестала двигаться, переключаем на следующий.
    /// Нужен, когда поток обрывается у конца и плеер ждёт данных, так и не сообщив об окончании.
    private var endWatchdog: Timer?
    /// Загрузка трека не должна крутиться вечно: через 35 с — понятная ошибка
    private var loadingWatchdog: DispatchWorkItem?
    private var lastObservedTime: Double = -1
    private var lastProgressDate = Date()
    private var playerItemContext = 0
    private var cancellables = Set<AnyCancellable>()
    private var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    /// Играло ли что-то, когда началось прерывание (звонок): продолжаем только тогда
    private var resumeAfterInterruption = false
    /// Когда начали загружать текущий трек — для замера «через сколько пошёл звук»
    private var loadStartedAt: (trackID: String, date: Date)?
    /// Поток оборвался посреди песни — после переподключения продолжаем с того же места, а не сначала
    private var retryResumePosition: (trackID: String, seconds: Double)?
    /// Номер запущенной очереди: растёт, когда включают другой список (для «Вернуть» после 👎, для радио и волны)
    private(set) var queueNumber = 0
    /// Песни, поставленные в очередь вручную: радио подстраивается под ♥ и 👎, но их не трогает
    private var handPicked: Set<String> = []
    /// Трек, восстановленный после перезапуска приложения: в историю второй раз не пишется
    private(set) var restoredTrackID: String?
    private var sessionCancellables = Set<AnyCancellable>()
    
    override init() {
        super.init()
        setupAudioSession()
        setupRemoteCommandCenter()
        // Показать на виджете текущее состояние при старте
        updateSharedPlayerState()
        // iOS могла выгрузить приложение на паузе — возвращаем очередь и место в треке
        restoreSession()
        observeSession()
    }
    
    deinit {
        removeTimeObserver()
        endBackgroundTask()
        NotificationCenter.default.removeObserver(self)
    }
    
    private func startBackgroundTask() {
        if Thread.isMainThread {
            self.executeStartBackgroundTask()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.executeStartBackgroundTask()
            }
        }
    }
    
    private func executeStartBackgroundTask() {
        endBackgroundTask()
        backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask(withName: "AudioPlaybackTransfer") { [weak self] in
            self?.endBackgroundTask()
        }
        print("AudioPlayerManager: Запущен фоновый таск \(backgroundTaskIdentifier)")
    }
    
    private func endBackgroundTask() {
        let taskId = backgroundTaskIdentifier
        guard taskId != .invalid else { return }
        backgroundTaskIdentifier = .invalid
        
        if Thread.isMainThread {
            UIApplication.shared.endBackgroundTask(taskId)
            print("AudioPlayerManager: Завершается фоновый таск \(taskId)")
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.endBackgroundTask(taskId)
                print("AudioPlayerManager: Завершается фоновый таск \(taskId) (из фона)")
            }
        }
    }
    
    /// Звук плеера: играет в фоне и при выключенном звонке. Включает его (`setActive`) каждый запуск песни, а не запуск
    /// приложения: иначе музыка других программ замолкала бы, стоит открыть наше или нажать быструю кнопку
    static func usePlaybackCategory() {
        let audioSession = AVAudioSession.sharedInstance()
        // Для категории playback AirPlay и Bluetooth (A2DP) доступны и так; опции .allowBluetooth/.allowAirPlay
        // допустимы только для записи — с ними iOS может отклонить настройку целиком
        do {
            try audioSession.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        } catch {
            print("AudioPlayerManager: longFormAudio недоступен (\(error.localizedDescription)) — обычная настройка")
            try? audioSession.setCategory(.playback, mode: .default)
        }
    }

    /// Звук сейчас у плеера: его включили, с тех пор не отдавали, и iOS его не забирала — для звонка или другой программы
    static var hasSound = false

    /// Включить звук плеера: музыка других программ замолкает. false — iOS не дала. В фоне она отказывает приложению,
    /// которое запустила кнопка, если звук там уже включали (`HiddenLaunch`)
    @discardableResult
    static func takeSound() -> Bool {
        HiddenLaunch.usedSound = true
        let audioSession = AVAudioSession.sharedInstance()
        do {
            // После Shazam звук ещё настроен под микрофон. Сменить это на ходу iOS из фона может и не дать — тогда заново
            if audioSession.category != .playback, !ShazamService.shared.isListening {
                usePlaybackCategory()
                if audioSession.category != .playback || (try? audioSession.setActive(true)) == nil {
                    try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
                    usePlaybackCategory()
                }
            }
            try audioSession.setActive(true)
            hasSound = true
            HiddenLaunch.playedMusic = true
        } catch {
            hasSound = false
            let reason = "Плеер: iOS не дала включить звук (\((error as NSError).code))"
            if HiddenLaunch.wasOnScreen { print(reason) } else { AppDiagnostics.shared.remember(reason + ", приложение запустила кнопка") }
        }
        return hasSound
    }

    /// Настройка фонового аудио-сеанса
    private func setupAudioSession() {
        Self.usePlaybackCategory()

        // Подписки — вне зависимости от того, как прошла настройка
        // Прерывания (звонки, будильники)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        // Наушники выдернули / Bluetooth отключился — система ставит плеер на паузу
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
        // Аудиосистема перезапустилась — настраиваем сессию заново
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaServicesReset),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil
        )
    }

    @objc private func handleMediaServicesReset(notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            print("AudioPlayerManager: аудиосистема перезапущена — восстанавливаем сессию")
            Self.hasSound = false
            Self.usePlaybackCategory()
            // Старый плеер после сброса не работает: создаём заново и продолжаем трек
            self.cancelCrossfade()
            self.removeTimeObserver()
            self.player = nil
            if let track = self.currentTrack, self.playbackState == .playing || self.playbackState == .loading {
                self.loadAndPlay(track: track)
            } else if self.currentTrack != nil {
                self.playbackState = .stopped
            }
        }
    }
    
    @objc private func handleAudioInterruption(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        
        if type == .began {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                Self.hasSound = false
                // Звонок посреди плавного перехода: переходим к новому треку, чтобы на паузу встали оба
                if self.crossfade != nil { self.finishCrossfade() }
                // Музыку, поставленную на паузу до звонка, после звонка не включаем
                self.resumeAfterInterruption = self.playbackState == .playing || self.playbackState == .loading
                if self.wait != nil { self.pauseWaiting() }
                guard self.playbackState == .playing else { return }
                self.player?.pause()
                self.playbackState = .paused
                self.updateNowPlayingPlaybackState()
                self.updateSharedPlayerState()
            }
        } else if type == .ended {
            guard let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let shouldResume = options.contains(.shouldResume) && self.resumeAfterInterruption
                self.resumeAfterInterruption = false
                guard shouldResume, self.playbackState == .paused, let track = self.currentTrack else { return }
                Self.takeSound()
                StreamProxy.shared.wake()
                if LiveRadio.isLive(track) {
                    // Эфир за время звонка ушёл вперёд — подключаемся заново
                    self.loadAndPlay(track: track)
                    return
                }
                // До звонка ждали новую песню или интернет — ждём дальше
                if self.advanceOnResume || self.reloadOnResume {
                    self.togglePlayPause()
                    return
                }
                self.player?.playImmediately(atRate: self.playbackRate)
                self.playbackState = .playing
                self.updateNowPlayingPlaybackState()
                self.updateSharedPlayerState()
            }
        }
    }

    @objc private func handleRouteChange(notification: Notification) {
        guard let value = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: value) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.crossfade != nil { self.finishCrossfade() }
            if self.wait != nil { self.pauseWaiting() }
            guard self.playbackState == .playing else { return }
            print("AudioPlayerManager: 🎧 Наушники отключены — пауза")
            self.player?.pause()
            self.playbackState = .paused
            self.updateNowPlayingPlaybackState()
            self.updateSharedPlayerState()
        }
    }
    
    // MARK: - Управление воспроизведением
    
    /// Воспроизведение конкретного трека. Песни с 👎 в очередь не попадают — кроме той, которую включили сами
    func play(track: PlayerTrack, in queue: [PlayerTrack]) {
        loadStartedAt = (track.id, Date())
        queueNumber += 1
        handPicked = []
        self.playlist = queue.filter { $0.id == track.id || !Dislikes.shared.contains($0) }
        if isShuffleEnabled {
            generateShuffledPlaylist(keeping: track)
        }
        
        self.currentTrack = track
        self.currentTrackIndex = getPlaylist().firstIndex(of: track) ?? -1
        
        loadAndPlay(track: track)
    }
    
    /// Воспроизведение / Пауза текущего трека
    func togglePlayPause() {
        // Пауза посреди плавного перехода — сразу переходим к новому треку и ставим его на паузу
        if crossfade != nil { finishCrossfade() }
        guard let track = currentTrack else { return }

        // Ждём песен или интернета — нажатие значит «больше не жди»
        if wait != nil {
            pauseWaiting()
            return
        }

        // Пауза в тишине между песнями: останавливаемся, а «Играть» включит уже следующую
        if isInSongGap {
            cancelSongGap()
            advanceOnResume = true
            playbackState = .paused
            updateNowPlayingPlaybackState()
            updateSharedPlayerState()
            return
        }
        if playbackState == .paused, advanceOnResume {
            advanceOnResume = false
            nextTrack()
            return
        }
        if playbackState == .paused, reloadOnResume {
            loadAndPlay(track: track)
            return
        }
        
        // После сбоя загрузки кнопка Play повторяет попытку для текущего трека
        if playbackState == .stopped {
            playbackErrorMessage = nil
            retryCount = 0
            loadAndPlay(track: track)
            return
        }
        
        if playbackState == .playing {
            player?.pause()
            playbackState = .paused
            updateNowPlayingPlaybackState()
        } else if playbackState == .paused {
            // Приложение запущено заново (iOS выгрузила его на паузе): трек ещё не открыт —
            // открываем и продолжаем с сохранённого места
            guard player != nil else {
                resumeRestoredSession(track)
                return
            }
            // После долгой паузы с выключенным экраном iOS могла закрыть сокет локального прокси —
            // поднимаем его на том же порту (плеер пока играет из буфера)
            StreamProxy.shared.wake()
            Self.takeSound()
            player?.playImmediately(atRate: playbackRate)
            playbackState = .playing
            updateNowPlayingPlaybackState()
            // Следующий трек могли выгрузить на паузе в фоне (экономия памяти) — готовим снова
            if warmNext == nil { scheduleWarmUp(after: 2) }
        }
        updateSharedPlayerState()
    }
    
    /// Сейчас играет живое радио (бесконечный эфир без перемотки)
    var isLiveRadio: Bool {
        currentTrack.map { LiveRadio.isLive($0) } ?? false
    }

    /// Следующий трек; false — дальше в очереди ничего нет
    @discardableResult
    func nextTrack() -> Bool {
        // «Вперёд» во время плавного перехода — следующий трек уже звучит, просто доводим переход
        if crossfade != nil {
            finishCrossfade()
            return true
        }
        let activePlaylist = getPlaylist()
        guard !activePlaylist.isEmpty else { return false }
        
        var nextIndex = currentTrackIndex + 1
        if nextIndex >= activePlaylist.count {
            // Станции эфира листаются по кругу
            if repeatsQueue || isLiveRadio {
                nextIndex = 0
            } else if AppleSongPlayback.shared.isEndlessQueue {
                // Радио и волна: новые песни вот-вот придут
                startWaiting(for: .songs)
                return true
            } else {
                // Конец очереди; у радио и волны дальше могут быть песни, для которых пара ещё ищется
                return currentTrack.map { AppleSongPlayback.shared.continueAfterQueueEnd(currentTrackID: $0.id) } ?? false
            }
        }
        
        currentTrackIndex = nextIndex
        let track = activePlaylist[nextIndex]
        self.currentTrack = track
        loadAndPlay(track: track)
        return true
    }
    
    /// Предыдущий трек
    func previousTrack() {
        // Ждём следующую песню или интернет — «назад» включает эту с начала
        if wait != nil, let current = currentTrack {
            retryResumePosition = nil
            loadAndPlay(track: current)
            return
        }
        let activePlaylist = getPlaylist()
        guard !activePlaylist.isEmpty else { return }
        
        // Если трек играет дольше 3 секунд, перематываем на начало (в эфире — предыдущая станция)
        if currentTime > 3.0 && !isLiveRadio {
            seek(to: 0)
            return
        }
        
        var prevIndex = currentTrackIndex - 1
        if prevIndex < 0 {
            if repeatsQueue || isLiveRadio {
                prevIndex = activePlaylist.count - 1
            } else {
                seek(to: 0)
                return
            }
        }
        
        currentTrackIndex = prevIndex
        let track = activePlaylist[prevIndex]
        self.currentTrack = track
        loadAndPlay(track: track)
    }
    
    /// Точная позиция сейчас (с учётом масштаба шкалы файла) — для подсветки строк текста
    var preciseTime: Double {
        guard let player = player, playbackState != .loading else { return currentTime }
        let seconds = CMTimeGetSeconds(player.currentTime()) - timeOffset
        return seconds.isFinite ? seconds : currentTime
    }

    /// Перемотка на указанное время (в секундах)
    func seek(to time: Double) {
        cancelCrossfade()
        cancelSongGap()
        stopWaiting()
        advanceOnResume = false
        guard let player = player else {
            // Восстановленный трек ещё не открыт — запоминаем место, с него и начнём
            if let track = currentTrack, playbackState == .paused, time.isFinite {
                currentTime = max(time, 0)
                savePosition(currentTime, for: track)
            }
            return
        }
        // Перемотка 1:1: плеер ищет место в файле YouTube правильно, хоть метки в нём и удвоены
        let cmTime = CMTime(seconds: time, preferredTimescale: 1000)
        playbackState = .loading
        currentTime = time
        timeOffset = 0
        endHandled = false
        seekNumber += 1
        let number = seekNumber
        player.seek(to: cmTime) { [weak self] finished in
            if finished {
                DispatchQueue.main.async {
                    // Ответ запоздал: место уже сменили ещё раз, или загружается другая песня
                    guard let self = self, self.seekNumber == number else { return }
                    self.playbackState = self.player?.rate == 0 ? .paused : .playing
                    self.currentTime = time
                    self.updateNowPlayingTime()
                }
            }
        }
    }

    /// Последняя перемотка; новая песня делает её устаревшей
    private var seekNumber = 0
    
    // MARK: - Функционал для Аудиокниг и Подкастов
    
    /// Установка скорости воспроизведения (0.75x, 1.0x, 1.25x, 1.5x, 2.0x)
    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if playbackState == .playing {
            player?.rate = rate
        }
    }
    
    /// Быстрый шаг назад на 15 секунд (для аудиокниг / подкастов)
    func skipBackward15() {
        let target = max(0, currentTime - 15)
        seek(to: target)
    }
    
    /// Быстрый шаг вперед на 30 секунд (для аудиокниг / подкастов)
    func skipForward30() {
        let target = min(duration, currentTime + 30)
        seek(to: target)
    }
    
    /// Установка таймера сна (в минутах)
    func setSleepTimer(minutes: Int) {
        sleepTimer?.invalidate()
        if minutes <= 0 {
            sleepTimerTimeRemaining = nil
            return
        }
        
        let totalSeconds = TimeInterval(minutes * 60)
        sleepTimerTimeRemaining = totalSeconds
        
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            if let remaining = self.sleepTimerTimeRemaining, remaining > 1 {
                self.sleepTimerTimeRemaining = remaining - 1
            } else {
                timer.invalidate()
                self.sleepTimerTimeRemaining = nil
                if self.playbackState == .playing || self.wait != nil {
                    self.togglePlayPause() // Плавная пауза по истечении таймера
                }
            }
        }
        if let timer = sleepTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    
    // MARK: - Управление очередью

    /// Текущая очередь в порядке воспроизведения (с учётом перемешивания)
    var activeQueue: [PlayerTrack] {
        getPlaylist()
    }

    /// Треки, которые прозвучат после текущего
    var upNext: [PlayerTrack] {
        let queue = getPlaylist()
        let start = currentTrackIndex + 1
        guard start >= 0, start < queue.count else { return [] }
        return Array(queue[start...])
    }

    /// Воспроизвести набор треков по порядку — с первого без 👎
    func playInOrder(_ tracks: [PlayerTrack]) {
        guard let first = tracks.first(where: { !Dislikes.shared.contains($0) }) ?? tracks.first else { return }
        isShuffleEnabled = false
        play(track: first, in: tracks)
    }

    /// Перемешать и воспроизвести набор треков
    func playShuffled(_ tracks: [PlayerTrack]) {
        guard let first = tracks.filter({ !Dislikes.shared.contains($0) }).randomElement() ?? tracks.randomElement() else { return }
        isShuffleEnabled = true
        play(track: first, in: tracks)
    }

    /// Поставить трек сразу после текущего
    func playNext(_ track: PlayerTrack) {
        guard let current = currentTrack else {
            play(track: track, in: [track])
            return
        }
        guard track.id != current.id else { return }
        handPicked.insert(track.id)
        removeFromQueues(trackId: track.id)
        syncCurrentIndex()
        let insertIndex = max(currentTrackIndex + 1, 0)
        if isShuffleEnabled {
            shuffledPlaylist.insert(track, at: min(insertIndex, shuffledPlaylist.count))
            playlist.append(track)
        } else {
            playlist.insert(track, at: min(insertIndex, playlist.count))
        }
        syncCurrentIndex()
        queueChanged()
    }

    /// Добавить трек в конец очереди
    func addToQueue(_ track: PlayerTrack) {
        guard let current = currentTrack else {
            play(track: track, in: [track])
            return
        }
        guard track.id != current.id else { return }
        handPicked.insert(track.id)
        removeFromQueues(trackId: track.id)
        playlist.append(track)
        if isShuffleEnabled {
            shuffledPlaylist.append(track)
        }
        syncCurrentIndex()
        queueChanged()
    }

    /// Убрать трек из очереди (текущий трек убрать нельзя)
    func removeFromQueue(trackId: String) {
        guard trackId != currentTrack?.id else { return }
        removeFromQueues(trackId: trackId)
        syncCurrentIndex()
        queueChanged()
    }

    /// Перейти к треку из очереди
    func jumpToQueueTrack(id: String) {
        let queue = getPlaylist()
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        currentTrackIndex = index
        currentTrack = queue[index]
        loadAndPlay(track: queue[index])
    }

    /// Заменить список «Далее» новым порядком (после перетаскивания в очереди)
    func replaceUpNext(with tracks: [PlayerTrack]) {
        var queue = getPlaylist()
        let start = max(currentTrackIndex + 1, 0)
        guard start <= queue.count else { return }
        queue.replaceSubrange(start..<queue.count, with: tracks)
        if isShuffleEnabled {
            shuffledPlaylist = queue
        } else {
            playlist = queue
        }
        queueChanged()
    }

    /// Очередь изменилась — следующий трек мог смениться: открываем заранее уже его
    private func queueChanged() {
        // Из очереди радио могли убрать песни — пусть подложит новые
        AppleSongPlayback.shared.askForMore()
        guard currentTrack != nil, playbackState == .playing || playbackState == .paused else { return }
        scheduleWarmUp(after: 0.5)
    }

    /// Песню поставили в очередь сами
    func isHandPicked(_ trackID: String) -> Bool {
        handPicked.contains(trackID)
    }

    /// Дописать треки в конец очереди (радио и волна дополняют свой список), без песен с 👎.
    /// Уже отзвучавшая песня может прийти снова — тогда она переезжает в конец
    func appendTracks(_ tracks: [PlayerTrack]) {
        let ahead = Set(upNext.map { $0.id } + [currentTrack?.id].compactMap { $0 })
        let fresh = tracks.filter { !ahead.contains($0.id) && !Dislikes.shared.contains($0) }
        guard !fresh.isEmpty else { return }
        let ids = Set(fresh.map { $0.id })
        removeFromQueues { ids.contains($0.id) }
        playlist.append(contentsOf: fresh)
        if isShuffleEnabled {
            shuffledPlaylist.append(contentsOf: fresh)
        }
        syncCurrentIndex()
        guard wait == .songs else {
            queueChanged()
            return
        }
        // Музыка ждала именно их
        let finished = currentTrack
        stopWaiting()
        nextTrack()
        if let finished = finished, Dislikes.shared.contains(finished) {
            removeFromQueues(trackId: finished.id)
            syncCurrentIndex()
        }
    }

    /// Песни радио и волны, которые ещё не звучали, заменить новыми (после ♥ и 👎).
    /// Поставленные в очередь вручную остаются на своих местах, песня, которая вот-вот начнётся, — тоже
    func replaceUpcoming(with tracks: [PlayerTrack]) {
        var queue = getPlaylist()
        let isNextStarting = crossfade != nil || (playbackState == .playing && duration > 0 && duration - currentTime < 25)
        let start = currentTrackIndex + 1 + (isNextStarting ? 1 : 0)
        guard start > 0, start <= queue.count else { return }
        let staying = Set(queue[..<start].suffix(2).map { $0.id } + queue[start...].map { $0.id }.filter(isHandPicked))
        var plan = tracks.filter { !staying.contains($0.id) && !Dislikes.shared.contains($0) }[...]
        let planned = Set(plan.map { $0.id })
        var upcoming: [PlayerTrack] = []
        for track in queue[start...] {
            if isHandPicked(track.id) {
                upcoming.append(track)
            } else if let next = plan.popFirst() {
                upcoming.append(next)
            }
        }
        upcoming.append(contentsOf: plan)
        let left = Set(queue[start...].map { $0.id }).subtracting(upcoming.map { $0.id })
        queue = queue[..<start].filter { !planned.contains($0.id) } + upcoming
        if isShuffleEnabled {
            shuffledPlaylist = queue
            playlist.removeAll { left.contains($0.id) || planned.contains($0.id) }
            playlist.append(contentsOf: upcoming.filter { planned.contains($0.id) })
        } else {
            playlist = queue
        }
        syncCurrentIndex()
        queueChanged()
    }

    /// Заглушку песни Apple Music заменить найденным треком YouTube (место в очереди сохраняется)
    private func replaceInQueues(_ placeholderID: String, with track: PlayerTrack) {
        if let index = playlist.firstIndex(where: { $0.id == placeholderID }) {
            playlist[index] = track
        }
        if let index = shuffledPlaylist.firstIndex(where: { $0.id == placeholderID }) {
            shuffledPlaylist[index] = track
        }
    }

    private func removeFromQueues(trackId: String) {
        removeFromQueues { $0.id == trackId }
    }

    private func removeFromQueues(where matches: (PlayerTrack) -> Bool) {
        playlist.removeAll(where: matches)
        shuffledPlaylist.removeAll(where: matches)
    }

    private func syncCurrentIndex() {
        guard let current = currentTrack else {
            currentTrackIndex = -1
            return
        }
        currentTrackIndex = getPlaylist().firstIndex(where: { $0.id == current.id }) ?? -1
    }

    // MARK: - Песня с 👎

    /// Откуда ушла песня с 👎: «Вернуть» продолжит её с того же места
    struct DislikedPlace {
        fileprivate let queueNumber: Int
        fileprivate let index: Int?
        fileprivate let shuffledIndex: Int?
        fileprivate let wasCurrent: Bool
        fileprivate let wasPlaying: Bool
        fileprivate let seconds: Double
        /// Следующей песни нет — эта осталась в плеере на паузе
        fileprivate var stayed = false
    }

    /// Убрать из очереди песню с 👎 и всё, что подходит под `same` (та же песня другим роликом).
    /// Если она сейчас играет — включается следующая, а без следующей — пауза
    func leaveDisliked(_ track: PlayerTrack, same: (PlayerTrack) -> Bool) -> DislikedPlace {
        var place = DislikedPlace(
            queueNumber: queueNumber,
            index: playlist.firstIndex(of: track),
            shuffledIndex: shuffledPlaylist.firstIndex(of: track),
            wasCurrent: currentTrack == track,
            wasPlaying: playbackState == .playing,
            seconds: currentTime
        )
        // Идёт плавный переход: следующая песня уже звучит, на неё и переходим
        if place.wasCurrent, crossfade != nil { finishCrossfade() }

        func isLeaving(_ other: PlayerTrack) -> Bool { other == track || same(other) }
        let current = currentTrack
        removeFromQueues { $0 != current && isLeaving($0) }
        syncCurrentIndex()
        guard place.wasCurrent, let current = current, isLeaving(current) else {
            queueChanged()
            updateSharedPlayerState()
            return place
        }

        if let next = upcomingTrack(), next != current {
            nextTrack()
            removeFromQueues(trackId: current.id)
            syncCurrentIndex()
        } else if AppleSongPlayback.shared.isEndlessQueue {
            // Новые песни радио и волны вот-вот придут — тогда эта и уйдёт из очереди (`appendTracks`)
            startWaiting(for: .songs)
        } else {
            place.stayed = current == track
            // У радио и волны дальше могут быть песни, для которых пара ещё ищется
            AppleSongPlayback.shared.continueAfterQueueEnd(currentTrackID: current.id)
            if playbackState == .playing {
                togglePlayPause()
            } else {
                updateSharedPlayerState()
            }
        }
        return place
    }

    /// «Вернуть» после 👎: песня снова на своём месте в очереди и звучит с секунды, на которой её прервали
    func bringBack(_ track: PlayerTrack, to place: DislikedPlace) {
        // За эти секунды включили другой список — его не перебиваем
        guard place.queueNumber == queueNumber else { return }
        if place.stayed {
            if place.wasPlaying, currentTrack == track, playbackState == .paused { togglePlayPause() }
            return
        }
        removeFromQueues(trackId: track.id)
        if let index = place.index { playlist.insert(track, at: min(index, playlist.count)) }
        if let index = place.shuffledIndex { shuffledPlaylist.insert(track, at: min(index, shuffledPlaylist.count)) }
        guard place.wasCurrent else {
            syncCurrentIndex()
            queueChanged()
            return
        }
        currentTrack = track
        syncCurrentIndex()
        if place.seconds > 3 { retryResumePosition = (track.id, place.seconds) }
        loadAndPlay(track: track)
    }

    // MARK: - Вспомогательные методы
    
    private func getPlaylist() -> [PlayerTrack] {
        return isShuffleEnabled ? shuffledPlaylist : playlist
    }

    /// «Повторять всё» у радио и волны ничего не значит: вместо круга по старым песням приходят новые
    private var repeatsQueue: Bool {
        repeatMode == .all && !AppleSongPlayback.shared.isEndlessQueue
    }
    
    private func generateShuffledPlaylist(keeping track: PlayerTrack) {
        var temp = playlist.filter { $0.id != track.id }
        temp.shuffle()
        shuffledPlaylist = [track] + temp
    }
    
    func toggleShuffle() {
        isShuffleEnabled.toggle()
        if AppleSongPlayback.shared.isEndlessQueue {
            // Радио и волна: перемешиваем только то, что впереди, — прозвучавшее не возвращается
            let start = max(currentTrackIndex + 1, 0)
            let queue = isShuffleEnabled ? playlist : shuffledPlaylist
            guard start <= queue.count else { return }
            playlist = Array(queue[..<start]) + (isShuffleEnabled ? queue[start...].shuffled() : Array(queue[start...]))
            shuffledPlaylist = playlist
        } else if isShuffleEnabled, let current = currentTrack {
            generateShuffledPlaylist(keeping: current)
            currentTrackIndex = 0
        } else if let current = currentTrack {
            currentTrackIndex = playlist.firstIndex(of: current) ?? -1
        }
        queueChanged()
    }
    
    func toggleRepeatMode() {
        switch repeatMode {
        case .none: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .none
        }
    }
    
    private func loadAndPlay(track: PlayerTrack) {
        seekNumber += 1
        restoredTrackID = nil
        stopWaiting()
        reloadOnResume = false
        // Песня Apple Music, для которой пара на YouTube ещё не найдена: находим и играем её
        if AppleSongPlayback.isPlaceholder(track.id) {
            loadPlaceholder(track)
            return
        }
        if retryResumePosition?.trackID != track.id { retryResumePosition = nil }
        cancelCrossfade()
        cancelSongGap()
        advanceOnResume = false
        // Загрузки в кэш прошлых песен больше не нужны — вся сеть новой песне
        cacheWork?.cancel()
        cacheWork = nil
        CacheManager.shared.cancelCaching(except: track.id)
        startBackgroundTask()
        playbackState = .loading
        currentTime = 0.0
        duration = track.duration ?? 0.0
        timeScale = 1.0
        timeOffset = 0
        endHandled = false
        startLoadingWatchdog(for: track)
        
        // Сброс старого плеера
        player?.pause()
        endWatchdog?.invalidate()
        endWatchdog = nil
        removeTimeObserver()
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemFailedToPlayToEndTime, object: nil)
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemPlaybackStalled, object: nil)
        
        // Активация аудиосессии перед началом воспроизведения
        Self.takeSound()
        
        var playerItem: AVPlayerItem? = nil
        
        // 1. Офлайн файл: из Медиатеки, из приложения «Музыка» (ipod-library://) или скачанный
        //    раньше, чем трек попал в плейлист/историю (у такого трека пути к файлу в записи нет)
        if let localURL = offlineFileURL(for: track) {
            playerItem = AVPlayerItem(url: localURL)
        }
        // 2. Локальный файл из Кэша (CacheManager)
        else if let cachedURL = CacheManager.shared.getCachedURL(for: track.id) {
            playerItem = AVPlayerItem(url: cachedURL)
        }
        // 4а. Живое радио: бесконечный поток — без кэширования
        else if LiveRadio.isLive(track), let streamURL = track.remoteURL {
            playerItem = AVPlayerItem(url: streamURL)
        }
        // 4. Прямая ссылка на файл (если у трека она есть)
        else if let remoteURL = track.remoteURL {
            playerItem = AVPlayerItem(url: remoteURL)
        }
        // 5. Стриминг с YouTube и Аудиокниг (быстрое получение ссылки через YouTubeService + кеш)
        else if track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги" {
            if let warm = takeWarm(for: track) {
                print("AudioPlayer: ⚡ Следующий трек уже загружен заранее — включаем сразу: \(track.id)")
                player?.replaceCurrentItem(with: nil)
                player = warm.player
                setupPlayer(with: warm.item, track: track)
                triggerCaching(for: track)
                return
            }
            print("AudioPlayer: запрос аудио URL для YouTube/Аудиокниги трека: \(track.id) — \(track.title)")
            
            // Название и длительность нужны, чтобы при недоступном ролике найти другую загрузку песни
            YouTubeService.shared.rememberTrack(YouTubeTrack(
                id: track.id,
                title: track.title,
                uploader: track.artist,
                duration: Int(track.duration ?? 0),
                thumbnailUrl: ""
            ))
            YouTubeService.shared.getAudioURL(for: track.id, urgent: true) { [weak self] audioUrl in
                if let audioUrl = audioUrl {
                    self?.rememberStreamDuration(of: audioUrl, trackID: track.id)
                }
                // Ответ может прийти с фонового потока: текущий трек читаем только на главном
                DispatchQueue.main.async {
                    guard let self = self, self.currentTrack?.id == track.id else { return }
                
                    if let audioUrl = audioUrl,
                       YouTubeService.shared.shouldUseStreamProxy(for: audioUrl, duration: track.duration)
                        || YouTubeService.shared.requiresDownloadBeforePlayback(audioUrl) {
                        // Большой файл или ссылка быстрого пути (клиент IOS: целиком googlevideo её не отдаёт) —
                        // играем через локальный прокси кусками: звук идёт сразу, не дожидаясь скачивания файла
                        self.playViaStreamProxy(track: track, remoteURL: audioUrl)
                    } else if let audioUrl = audioUrl {
                        self.playYouTubeDirectly(track: track, audioUrl: audioUrl)
                    } else {
                        print("AudioPlayer: ОШИБКА — не удалось получить аудио URL для трека \(track.id)")
                        self.startFailed(track, reason: "«\(track.title)» не воспроизводится") {
                            "«\(track.title)» не воспроизводится. \(YouTubeService.shared.userFacingFailureMessage(for: track.id))."
                        }
                    }
                }
            }
            return
        }
        guard let item = playerItem else {
            playbackState = .stopped
            loadingWatchdog?.cancel()
            isBuffering = false
            // Песня из Google Диска, Яндекс Диска или Telegram-бота: подключения к облакам убраны
            if Self.isRemovedCloudTrack(track) {
                showPlaybackError("«\(track.title)» была в облаке, а облака в приложении убраны. Найдите песню в поиске и добавьте заново.")
            }
            endBackgroundTask()
            return
        }
        setupPlayer(with: item, track: track)
    }
    
    /// Заглушка в очереди: пара уже есть — подменяем и играем сразу; иначе ищем (крутилка), не нашли — следующая
    private func loadPlaceholder(_ placeholder: PlayerTrack) {
        if let resolved = AppleSongPlayback.shared.resolvedTrack(forPlaceholder: placeholder.id) {
            replaceInQueues(placeholder.id, with: resolved)
            currentTrack = resolved
            loadAndPlay(track: resolved)
            return
        }
        seekNumber += 1
        cancelCrossfade()
        dropWarm()
        player?.pause()
        removeTimeObserver()
        playbackState = .loading
        isBuffering = true
        currentTime = 0
        duration = placeholder.duration ?? 0
        startLoadingWatchdog(for: placeholder)
        print("AudioPlayer: 🔎 Ищем звук песни Apple Music на YouTube: \(placeholder.title)")
        let placeholderID = placeholder.id
        Task { [weak self] in
            let outcome = await AppleSongPlayback.shared.resolvePlaceholder(placeholderID)
            await MainActor.run {
                guard let self = self, self.currentTrack?.id == placeholderID else { return }
                if let resolved = outcome.track {
                    self.replaceInQueues(placeholderID, with: resolved)
                    self.currentTrack = resolved
                    self.loadAndPlay(track: resolved)
                } else if outcome.reachable {
                    // Этой песни на YouTube нет — не останавливаем альбом, идём дальше
                    self.startFailed(placeholder, reason: "«\(placeholder.title)» нет на YouTube") {
                        "Несколько песен подряд не нашлись на YouTube — нажмите ▶︎, чтобы попробовать ещё"
                    }
                } else {
                    // Разовый сбой поиска (YouTube притормозил ответы) — не обрываем радио, а идём дальше
                    self.startFailed(placeholder, reason: "YouTube не ответил на «\(placeholder.title)»") {
                        "YouTube не отвечает на поиск. Нажмите ▶︎ через минуту или подключите другую сеть"
                    }
                }
            }
        }
    }

    /// Песня, которую раньше брали из облака (Google Диск, Яндекс Диск, Telegram-бот)
    static func isRemovedCloudTrack(_ track: PlayerTrack) -> Bool {
        let name = track.sourceName
        return track.googleFileId != nil || name.contains("Google") || name.contains("Яндекс") || name.contains("Yandex") || name.contains("Telegram")
    }

    /// Через сколько секунд после старта песня начинает кэшироваться. Пропущенные раньше не качаются вовсе,
    /// а звучащая сначала набирает свой буфер — вторая загрузка того же потока ей не мешает
    static let cacheDelay: TimeInterval = 20
    /// Отложенный запуск кэширования текущей песни
    private var cacheWork: DispatchWorkItem?

    private func triggerCaching(for track: PlayerTrack) {
        if track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги" {
            // Длинные записи (миксы, аудиокниги) не кэшируем: файл огромный, кэш ограничен 100 МБ и
            // сразу вычистит его, а вторая полная загрузка того же потока мешает самому воспроизведению
            let seconds = track.duration ?? 0
            guard track.sourceName != "Аудиокниги", seconds > 0, seconds <= 8 * 60 else { return }
            cacheWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.currentTrack?.id == track.id else { return }
                CacheManager.shared.cacheTrack(
                    trackId: track.id,
                    title: track.title,
                    source: .youtube,
                    size: 0
                )
            }
            cacheWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.cacheDelay, execute: work)
        }
    }

    
    private func setupPlayer(with item: AVPlayerItem, track: PlayerTrack) {
        cancellables.removeAll()
        // Громкость звучащего — для «живой» полосы в плеере
        AudioLevelMeter.shared.attach(to: item, trackID: track.id)
        // Эфир радио: «что сейчас звучит» из метаданных потока
        LiveRadio.shared.observe(item, isLive: LiveRadio.isLive(track))
        
        // Для онлайн-потоков буфер задан при создании (YouTube — 30 с); остальным — быстрый старт
        if item.preferredForwardBufferDuration == 0 {
            item.preferredForwardBufferDuration = 5.0
        }
        
        if let existingPlayer = player {
            // После плавного перехода элемент уже играет в этом плеере — не перезапускаем
            if existingPlayer.currentItem !== item {
                existingPlayer.replaceCurrentItem(with: item)
            }
        } else {
            player = AVPlayer(playerItem: item)
        }
        
        player?.volume = volume
        player?.isMuted = isMuted
        player?.automaticallyWaitsToMinimizeStalling = false // Отключаем искусственные задержки
        player?.play() // Мгновенный запуск забора чанков с сети
        
        // ⚡ Фоновая предзагрузка следующего трека в очереди
        prefetchNextTrackInQueue()


        
        // Наблюдатели за окончанием трека и сетевыми сбоями
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerItemDidReachEnd),
            name: .AVPlayerItemDidPlayToEndTime,
            object: item
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerItemFailedToPlayToEndTime(_:)),
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: item
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerItemPlaybackStalled(_:)),
            name: .AVPlayerItemPlaybackStalled,
            object: item
        )
        
        // Наблюдение за статусом готовности элемента
        item.publisher(for: \.status)
            .sink { [weak self] status in
                if status == .readyToPlay {
                    // Длительность: `dur` из ссылки потока, иначе файл/каталог (см. resolveTiming —
                    // файлы YouTube AVFoundation читает с удвоенной длительностью)
                    if let timing = self?.resolveTiming(item: item, track: track) {
                        self?.timeScale = timing.scale
                        self?.timeOffset = 0
                        if let resolved = timing.duration {
                            self?.duration = resolved
                        }
                    }
                    self?.loadingWatchdog?.cancel()
                    self?.updateNowPlayingInfo(for: track)
                    self?.playbackState = .playing
                    self?.isBuffering = false
                    self?.retryCount = 0 // Сброс счётчика попыток при успехе
                    self?.failedStartStreak = 0
                    self?.liveFailureStreak = 0
                    // Текущий трек пошёл — через пару секунд открываем следующий заранее
                    self?.scheduleWarmUp(after: 2)
                    if let started = self?.loadStartedAt, started.trackID == track.id {
                        print("AudioPlayer: ⏱ «\(track.title)» заиграла через \(String(format: "%.1f", Date().timeIntervalSince(started.date))) с после нажатия")
                        self?.loadStartedAt = nil
                    }
                    self?.player?.playImmediately(atRate: self?.playbackRate ?? 1.0) // Моментальный запуск с выбранной скоростью
                    
                    // После переподключения — с того места, где оборвалось
                    if let resume = self?.retryResumePosition, resume.trackID == track.id {
                        self?.retryResumePosition = nil
                        print("AudioPlayerManager: ↩️ Продолжаем «\(track.title)» с \(Int(resume.seconds)) с")
                        self?.seek(to: resume.seconds)
                    } else if let savedPos = self?.getSavedPlayheadPosition(for: track), savedPos > 5 {
                        // 📌 Автоматическое возобновление позиции для Аудиокниг и Подкастов
                        print("AudioPlayerManager: 📌 Возобновление с сохраненной позиции: \(savedPos) сек")
                        self?.seek(to: savedPos)
                    }
                    
                    self?.updateSharedPlayerState()
                    self?.endBackgroundTask()
                } else if status == .failed {
                    print("AudioPlayerManager: ❌ Ошибка воспроизведения элемента: \(String(describing: item.error))")
                    self?.lastFailureDetail = AudioPlayerManager.failureDetail(for: item, error: item.error)
                    self?.dropBrokenCacheIfNeeded(item: item, track: track)
                    if let urlAsset = item.asset as? AVURLAsset, urlAsset.url.isFileURL, let self = self {
                        // Файл на устройстве не открылся — повторные попытки не помогут
                        self.retryCount = self.maxRetries
                    }
                    if track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги" {
                        // Сбрасываем кеш невалидного/просроченного аудио URL для YouTube
                        YouTubeService.shared.invalidateStreamCache(for: track.id)
                    }
                    self?.retryPlayback(track: track)
                }
            }
            .store(in: &cancellables)
        
        // Наблюдение за буферизацией (пустой буфер / готовность продолжить)
        item.publisher(for: \.isPlaybackBufferEmpty)
            .sink { [weak self] isEmpty in
                guard let self = self else { return }
                if isEmpty && self.playbackState == .playing {
                    self.isBuffering = true
                    print("AudioPlayerManager: ⏳ Буфер пуст, ожидание данных...")
                }
            }
            .store(in: &cancellables)
        
        item.publisher(for: \.isPlaybackLikelyToKeepUp)
            .sink { [weak self] isReady in
                guard let self = self else { return }
                if isReady && self.isBuffering {
                    self.isBuffering = false
                    if self.playbackState == .playing {
                        self.player?.play()
                    }
                    print("AudioPlayerManager: ▶️ Буфер заполнен, воспроизведение продолжено")
                }
            }
            .store(in: &cancellables)

        // Наблюдение за временным исчерпанием буфера в фоне (например, при слабом сигнале в кармане)
        NotificationCenter.default.publisher(for: .AVPlayerItemPlaybackStalled, object: item)
            .sink { [weak self] _ in
                guard let self = self else { return }
                print("AudioPlayerManager: ⚠️ Буфер временно исчерпан (Stalled), ожидание подкачки данных...")
                self.isBuffering = true
                if self.playbackState == .playing {
                    self.player?.play()
                }
            }
            .store(in: &cancellables)

        // Обсервация текущего времени проигрывания и автосохранение позиции
        removeTimeObserver()
        let interval = CMTime(seconds: 0.5, preferredTimescale: 1000)
        timeObserverToken = player?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            guard self.playbackState != .loading else { return }
            let seconds = CMTimeGetSeconds(time) - self.timeOffset
            if !seconds.isNaN {
                self.currentTime = min(seconds, self.duration > 0 ? self.duration : seconds)
                // Файл YouTube с «удвоенной» шкалой: настоящий звук кончился — дальше только тишина,
                // поэтому переключаем трек сами, не дожидаясь «конца» файла
                if self.timeScale > 1, self.duration > 0, seconds >= self.duration - 0.4, !self.endHandled {
                    self.endHandled = true
                    print("AudioPlayerManager: ⏭ Настоящий звук закончился (\(Int(self.duration)) с) — следующий трек")
                    self.playerItemDidReachEnd()
                    return
                }
                // Позиция ушла дальше длительности — значит, длительность занижена: берём из файла
                if self.timeScale == 1, self.duration > 0, seconds > self.duration + 3,
                   let item = self.player?.currentItem {
                    let itemDuration = CMTimeGetSeconds(item.duration)
                    self.duration = itemDuration.isFinite && itemDuration > seconds ? itemDuration : seconds
                }
                // Сохраняем позицию каждые 2 секунды прослушивания
                if Int(seconds) % 2 == 0 {
                    self.savePlayheadPosition(for: track, position: seconds)
                }
                // За 25 секунд до конца готовим следующий трек
                self.prepareNextIfNeeded(current: track)
                // За несколько секунд до конца — плавный переход к следующему
                self.maybeStartCrossfade(current: track)
            }
        }

        startEndWatchdog()
        updateNowPlayingInfo(for: track)
    }

    // MARK: - Плавный переход между треками

    /// Настройка «Плавный переход», секунд (0 — выключен)
    static let crossfadeKey = "crossfadeSeconds"
    static var crossfadeSetting: Double {
        UserDefaults.standard.object(forKey: crossfadeKey) as? Double ?? 6
    }

    /// Идущий переход: следующий трек уже играет во втором плеере и нарастает, текущий затихает
    private struct Crossfade {
        let player: AVPlayer
        let item: AVPlayerItem
        let track: PlayerTrack
        let index: Int
        let start: Date
        let length: Double
    }
    private var crossfade: Crossfade?
    private var crossfadeTimer: Timer?
    /// Для какого трека переход уже пробовали (чтобы не пытаться каждые полсекунды)
    private var crossfadeTriedFor: String?

    /// Начать переход, если до конца осталось меньше заданного и следующий трек можно запустить мгновенно
    /// (скачан, в кэше или подготовлен заранее). Иначе обычное переключение в конце.
    private func maybeStartCrossfade(current track: PlayerTrack) {
        let setting = Self.crossfadeSetting
        guard setting > 0, crossfade == nil, crossfadeTriedFor != track.id,
              playbackState == .playing, repeatMode != .one,
              duration > setting * 2 + 10,
              !isLongForm(track, duration: duration), !LiveRadio.isLive(track) else { return }
        let remaining = duration - currentTime
        guard remaining > 1, remaining <= setting else { return }
        crossfadeTriedFor = track.id

        let list = getPlaylist()
        var nextIndex = currentTrackIndex + 1
        if nextIndex >= list.count {
            guard repeatsQueue, !list.isEmpty else { return }
            nextIndex = 0
        }
        guard list.indices.contains(nextIndex) else { return }
        let next = list[nextIndex]
        guard next.id != track.id, !LiveRadio.isLive(next), next.sourceName != "Аудиокниги" else { return }
        let incoming: AVPlayer
        let item: AVPlayerItem
        if let warm = takeWarm(for: next) {
            // Начало уже загружено — переход стартует без задержки
            incoming = warm.player
            item = warm.item
        } else if let ready = readyItem(for: next) {
            incoming = AVPlayer(playerItem: ready)
            item = ready
        } else {
            return
        }
        incoming.automaticallyWaitsToMinimizeStalling = false
        incoming.isMuted = isMuted
        incoming.volume = 0
        AudioLevelMeter.shared.attach(to: item, trackID: next.id)
        incoming.playImmediately(atRate: 1.0)
        crossfade = Crossfade(player: incoming, item: item, track: next, index: nextIndex, start: Date(), length: remaining)
        print("AudioPlayer: 🎚 Плавный переход \(String(format: "%.1f", remaining)) с → \(next.title)")

        crossfadeTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.crossfadeTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        crossfadeTimer = timer
    }

    /// Элемент следующего трека, который стартует без ожидания сети
    private func readyItem(for track: PlayerTrack) -> AVPlayerItem? {
        if let url = offlineFileURL(for: track) {
            return AVPlayerItem(url: url)
        }
        if let url = CacheManager.shared.getCachedURL(for: track.id) {
            return AVPlayerItem(url: url)
        }
        return nil
    }

    private func crossfadeTick() {
        guard let fade = crossfade else {
            crossfadeTimer?.invalidate()
            crossfadeTimer = nil
            return
        }
        if fade.item.status == .failed {
            print("AudioPlayer: плавный переход отменён — следующий трек не открылся")
            cancelCrossfade()
            return
        }
        // Пока следующий трек не начал звучать, текущий не глушим
        let started = fade.player.currentTime().seconds > 0.05
        let elapsed = Date().timeIntervalSince(fade.start)
        let progress = started ? min(max(elapsed / max(fade.length, 0.5), 0), 1) : 0
        // Равная мощность: громкость в сумме не проседает посередине
        player?.volume = Float(cos(progress * .pi / 2)) * volume
        fade.player.volume = Float(sin(progress * .pi / 2)) * volume
        if progress >= 1 {
            finishCrossfade()
        }
    }

    /// Следующий трек становится текущим: старый плеер останавливаем, новый «усыновляем» со всеми наблюдателями
    private func finishCrossfade() {
        guard let fade = crossfade else { return }
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        crossfade = nil
        seekNumber += 1

        let outgoing = player
        removeTimeObserver()
        endWatchdog?.invalidate()
        endWatchdog = nil
        loadingWatchdog?.cancel()
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemFailedToPlayToEndTime, object: nil)
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemPlaybackStalled, object: nil)
        outgoing?.pause()
        outgoing?.replaceCurrentItem(with: nil)
        if let finished = currentTrack {
            clearPlayheadPosition(for: finished.id)
        }

        player = fade.player
        currentTrackIndex = fade.index
        currentTrack = fade.track
        let position = fade.player.currentTime().seconds
        currentTime = position.isFinite ? max(position, 0) : 0
        duration = fade.track.duration ?? 0
        timeScale = 1.0
        timeOffset = 0
        endHandled = false
        retryCount = 0
        setupPlayer(with: fade.item, track: fade.track)
    }

    /// Отменить переход (перемотка, другой трек): следующий плеер глушим, текущему возвращаем громкость
    private func cancelCrossfade() {
        guard let fade = crossfade else { return }
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        crossfade = nil
        fade.player.pause()
        fade.player.replaceCurrentItem(with: nil)
        player?.volume = volume
    }

    // MARK: - Подготовка следующего трека и «сторож» конца

    /// Подстраховка у конца трека: если следующий ещё не открыт заранее — открываем сейчас
    private func prepareNextIfNeeded(current: PlayerTrack) {
        guard duration > 0, repeatMode != .one else { return }
        let remaining = duration - currentTime
        guard remaining > 0, remaining <= 25 else { return }
        warmUpNext()
    }

    // MARK: - Следующий трек заранее

    /// Открыть следующий трек заранее — через `delay` секунд (текущему сначала даём набрать буфер)
    private func scheduleWarmUp(after delay: TimeInterval) {
        warmWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.warmUpNext() }
        warmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Следующий трек по очереди (с учётом «повторять всё»)
    private func upcomingTrack() -> PlayerTrack? {
        let list = getPlaylist()
        guard !list.isEmpty else { return nil }
        var nextIndex = currentTrackIndex + 1
        if nextIndex >= list.count {
            guard repeatsQueue else { return nil }
            nextIndex = 0
        }
        guard list.indices.contains(nextIndex) else { return nil }
        return list[nextIndex]
    }

    /// Получить ссылку, открыть поток и загрузить начало следующего трека в отдельном беззвучном плеере.
    /// Скачанное и кэшированное и так стартует мгновенно — их не трогаем
    private func warmUpNext() {
        guard let current = currentTrack, repeatMode != .one, !LiveRadio.isLive(current),
              var next = upcomingTrack(), next.id != current.id, !LiveRadio.isLive(next) else {
            dropWarm()
            return
        }
        ArtworkLoader.prepare(next.artworkKey)
        // Следующая — песня Apple Music без пары: сначала находим пару (заранее), потом открываем
        if AppleSongPlayback.isPlaceholder(next.id) {
            if let resolved = AppleSongPlayback.shared.resolvedTrack(forPlaceholder: next.id) {
                replaceInQueues(next.id, with: resolved)
                next = resolved
            } else {
                guard warmingID != next.id, playbackState != .loading else { return }
                let placeholderID = next.id
                warmingID = placeholderID
                Task { [weak self] in
                    _ = await AppleSongPlayback.shared.resolvePlaceholder(placeholderID)
                    await MainActor.run {
                        guard let self = self, self.warmingID == placeholderID else { return }
                        self.warmingID = nil
                        self.scheduleWarmUp(after: 0.3)
                    }
                }
                return
            }
        }
        if warmNext?.trackID == next.id || warmingID == next.id { return }
        // Текущий ещё грузится — не отнимаем у него сеть
        if playbackState == .loading {
            scheduleWarmUp(after: 2)
            return
        }
        // Очередь поменялась — прогретый трек больше не следующий
        dropWarm()
        guard offlineFileURL(for: next) == nil,
              CacheManager.shared.getCachedURL(for: next.id) == nil,
              next.sourceName.contains("YouTube") || next.sourceName == "Аудиокниги" else { return }

        warmingID = next.id
        print("AudioPlayer: ⏩ Открываем следующий трек заранее: \(next.id) — \(next.title)")
        // Название и длительность нужны, чтобы при недоступном ролике найти другую загрузку песни
        YouTubeService.shared.rememberTrack(YouTubeTrack(
            id: next.id,
            title: next.title,
            uploader: next.artist,
            duration: Int(next.duration ?? 0),
            thumbnailUrl: ""
        ))
        YouTubeService.shared.getAudioURL(for: next.id) { [weak self] audioUrl in
            if let audioUrl = audioUrl {
                self?.rememberStreamDuration(of: audioUrl, trackID: next.id)
            }
            guard let audioUrl = audioUrl else {
                DispatchQueue.main.async {
                    if self?.warmingID == next.id { self?.warmingID = nil }
                }
                return
            }
            Task { [weak self] in
                let item = await AudioPlayerManager.makeYouTubeItem(remoteURL: audioUrl, track: next)
                await MainActor.run {
                    guard let self = self, self.warmingID == next.id else { return }
                    self.warmingID = nil
                    // Пока открывали, его уже включили (или очередь поменялась)
                    guard let item = item, self.currentTrack?.id != next.id,
                          self.upcomingTrack()?.id == next.id else { return }
                    let warm = AVPlayer(playerItem: item)
                    warm.automaticallyWaitsToMinimizeStalling = false
                    warm.isMuted = true
                    warm.volume = 0
                    AudioLevelMeter.shared.prepare(item: item, trackID: next.id)
                    self.warmNext = WarmNext(trackID: next.id, player: warm, item: item)
                    self.prerollWhenReady(warm, item: item, trackID: next.id)
                    // Ссылку на трек после следующего — тоже в кэш (если листают подряд)
                    self.prefetchURL(after: next)
                }
            }
        }
    }

    /// Когда плеер готов — загружаем начало (preroll), чтобы звук пошёл без ожидания сети.
    /// preroll можно звать только у готового плеера (иначе исключение), поэтому следим за статусом самого плеера
    private func prerollWhenReady(_ warm: AVPlayer, item: AVPlayerItem, trackID: String) {
        warmStatus = warm.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak warm] status in
                guard let self = self, let warm = warm, self.warmNext?.trackID == trackID else { return }
                switch status {
                case .readyToPlay:
                    self.warmStatus = nil
                    guard warm.status == .readyToPlay, warm.rate == 0, warm.currentItem === item else { return }
                    warm.preroll(atRate: 1.0) { finished in
                        print("AudioPlayer: ⏩ Начало следующего трека загружено\(finished ? "" : " (частично)"): \(trackID)")
                    }
                case .failed:
                    print("AudioPlayer: следующий трек заранее не открылся: \(trackID)")
                    self.dropWarm()
                default:
                    break
                }
            }
    }

    /// Забрать прогретый плеер, если он для этого трека и поток жив
    private func takeWarm(for track: PlayerTrack) -> WarmNext? {
        guard let warm = warmNext, warm.trackID == track.id else { return nil }
        warmNext = nil
        warmStatus = nil
        // Поток упал или открыт слишком давно (ссылка могла устареть, пока стояла пауза) — откроем заново
        guard warm.item.status != .failed, Date().timeIntervalSince(warm.createdAt) < 40 * 60 else {
            warm.player.replaceCurrentItem(with: nil)
            return nil
        }
        warm.player.cancelPendingPrerolls()
        return warm
    }

    private func dropWarm() {
        warmStatus = nil
        if let warm = warmNext {
            warm.player.cancelPendingPrerolls()
            warm.player.replaceCurrentItem(with: nil)
        }
        warmNext = nil
        warmingID = nil
    }

    /// Только ссылка (без открытия потока) для трека после `track`
    private func prefetchURL(after track: PlayerTrack) {
        let list = getPlaylist()
        guard let index = list.firstIndex(where: { $0.id == track.id }), index + 1 < list.count else { return }
        let afterNext = list[index + 1]
        guard afterNext.id != currentTrack?.id, offlineFileURL(for: afterNext) == nil,
              !CacheManager.shared.isCached(trackId: afterNext.id),
              afterNext.sourceName.contains("YouTube") || afterNext.sourceName == "Аудиокниги" else { return }
        // Каждая ссылка дорогая (быстрый путь не работает) — трек «через один» не готовим
        guard !YouTubeService.shared.isExtractionExpensive else { return }
        YouTubeService.shared.getAudioURL(for: afterNext.id) { [weak self] url in
            if let url = url { self?.rememberStreamDuration(of: url, trackID: afterNext.id) }
        }
    }

    /// Элемент плеера для ссылки YouTube тем же способом, что и при обычном запуске:
    /// большой файл — через локальный прокси, ссылка резервного клиента — скачанный файл, иначе напрямую
    private static func makeYouTubeItem(remoteURL: URL, track: PlayerTrack) async -> AVPlayerItem? {
        if YouTubeService.shared.shouldUseStreamProxy(for: remoteURL, duration: track.duration)
            || YouTubeService.shared.requiresDownloadBeforePlayback(remoteURL) {
            guard let localURL = await StreamProxy.shared.localURL(for: remoteURL) else {
                // Прокси не поднялся — ссылку быстрого пути можно только скачать целиком
                if YouTubeService.shared.requiresDownloadBeforePlayback(remoteURL),
                   let fileURL = await downloadToTemporaryFile(remoteURL, trackId: track.id) {
                    return AVPlayerItem(url: fileURL)
                }
                return nil
            }
            let asset = AVURLAsset(url: localURL)
            _ = try? await asset.load(.isPlayable)
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 30.0
            item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
            return item
        }
        let asset = AVURLAsset(url: remoteURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        // Открываем поток заранее: заголовки файла уже прочитаны к моменту переключения
        _ = try? await asset.load(.isPlayable)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30.0
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        return item
    }

    // MARK: - Длительность

    /// В ссылке googlevideo есть `dur=213.061` — точная длительность именно этого потока
    static func streamDuration(of url: URL) -> Double? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = items.first(where: { $0.name == "dur" })?.value,
              let seconds = Double(value), seconds > 1 else { return nil }
        return seconds
    }

    private func rememberStreamDuration(of url: URL, trackID: String) {
        guard let seconds = Self.streamDuration(of: url) else { return }
        streamDurationsLock.withLock {
            if streamDurations.count > 300 { streamDurations.removeAll() }
            streamDurations[trackID] = seconds
        }
    }

    /// Настоящая длительность и масштаб шкалы файла (см. `timeScale`).
    /// Файл YouTube (DASH m4a) AVFoundation видит вдвое длиннее (CI: `dur=213.089`, файл и метки — 426 с,
    /// по кадрам — 213 с). Эталон — `dur` из ссылки, для скачанных и кэшированных — длительность из каталога.
    private func resolveTiming(item: AVPlayerItem, track: PlayerTrack) -> (duration: Double?, scale: Double) {
        // Эфир бесконечен; у некоторых HLS-станций «длительность» — окно в сутки, её не берём
        if LiveRadio.isLive(track) { return (nil, 1) }
        let itemDuration = CMTimeGetSeconds(item.duration)
        let itemValid = itemDuration.isFinite && itemDuration > 1
        let stream = streamDurationsLock.withLock { streamDurations[track.id] }
        let meta = track.duration ?? 0
        let reference = stream ?? (meta > 1 ? meta : nil)

        if itemValid, let reference = reference {
            let ratio = itemDuration / reference
            if ratio > 1.85 && ratio < 2.15 {
                return (stream ?? itemDuration / 2, 2)
            }
            return (stream ?? itemDuration, 1)
        }
        if itemValid { return (itemDuration, 1) }
        return (reference, 1)
    }

    private func startEndWatchdog() {
        endWatchdog?.invalidate()
        lastObservedTime = -1
        lastProgressDate = Date()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.checkStuckAtEnd()
        }
        RunLoop.main.add(timer, forMode: .common)
        endWatchdog = timer
    }

    private func checkStuckAtEnd() {
        guard crossfade == nil, !isInSongGap, playbackState == .playing, let player = player, let item = player.currentItem else { return }
        let now = CMTimeGetSeconds(player.currentTime()) - timeOffset
        guard now.isFinite else { return }
        if abs(now - lastObservedTime) > 0.05 {
            lastObservedTime = now
            lastProgressDate = Date()
            return
        }
        // Позиция стоит: если это у самого конца дольше 2 секунд — трек закончился
        let itemDuration = CMTimeGetSeconds(item.duration) / timeScale
        let total = duration > 0 ? duration : (itemDuration.isFinite ? itemDuration : 0)
        guard total > 0, now >= total - 2.5,
              Date().timeIntervalSince(lastProgressDate) >= 2.0 else { return }
        print("AudioPlayerManager: ⏭ Позиция у конца не двигается — переключаем на следующий трек")
        lastProgressDate = Date()
        playerItemDidReachEnd()
    }

    /// Запоминать место остановки нужно только для длинных записей (аудиокниги, подкасты, миксы).
    /// Обычная песня всегда играет с начала: раньше позиция сохранялась у всех треков, и песня,
    /// дослушанная до конца, при следующем нажатии возобновлялась за пару секунд до конца
    /// и тут же сменялась следующей.
    private func isLongForm(_ track: PlayerTrack, duration: Double) -> Bool {
        track.sourceName == "Аудиокниги" || duration >= 20 * 60
    }

    private func savePlayheadPosition(for track: PlayerTrack, position: Double) {
        guard position > 5, isLongForm(track, duration: duration), position < duration - 15 else { return }
        UserDefaults.standard.set(position, forKey: "playhead_\(track.id)")
    }

    private func clearPlayheadPosition(for trackId: String) {
        UserDefaults.standard.removeObject(forKey: "playhead_\(trackId)")
    }

    private func getSavedPlayheadPosition(for track: PlayerTrack) -> Double? {
        let val = UserDefaults.standard.double(forKey: "playhead_\(track.id)")
        guard val > 5 else { return nil }
        // Старые записи (песни, дослушанные до конца) и позиции у самого конца не восстанавливаем
        guard isLongForm(track, duration: duration), val < duration - 15 else {
            clearPlayheadPosition(for: track.id)
            return nil
        }
        return val
    }

    /// Файл трека на устройстве: путь, записанный в самом треке, а если его нет или файл удалён —
    /// скачанный файл из Медиатеки, найденный по ID. Без этого трек из плейлиста, истории или поиска,
    /// который уже скачан, снова стримился бы с YouTube (долгий старт и риск блокировки).
    private func offlineFileURL(for track: PlayerTrack) -> URL? {
        if let url = track.localURL,
           url.scheme == "ipod-library" || FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        if let downloaded = DownloadManager.shared.localTracks.first(where: { $0.id == track.id }) {
            let url = downloaded.localURL
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    /// Предзагрузка URL следующего трека в очереди для 0.01s мгновенного переключения
    private func prefetchNextTrackInQueue() {
        let activePlaylist = getPlaylist()
        let nextIndex = currentTrackIndex + 1
        guard nextIndex >= 0 && nextIndex < activePlaylist.count else { return }
        let nextTrack = activePlaylist[nextIndex]
        let isCached = CacheManager.shared.isCached(trackId: nextTrack.id)
        // Скачанному треку ссылка не нужна — он играет с диска
        guard offlineFileURL(for: nextTrack) == nil else { return }
        if !isCached && (nextTrack.sourceName.contains("YouTube") || nextTrack.sourceName == "Аудиокниги") {
            YouTubeService.shared.getAudioURL(for: nextTrack.id) { _ in }
        }
    }





    
    /// Обычное воспроизведение короткого трека: ссылка googlevideo напрямую
    private func playYouTubeDirectly(track: PlayerTrack, audioUrl: URL) {
        print("AudioPlayer: получен аудио URL: \(audioUrl.absoluteString.prefix(100))...")

        // Без подмены User-Agent: ссылка googlevideo подписана под клиент YouTubeKit,
        // и чужие заголовки приводят к 403 на части треков
        let assetOptions: [String: Any] = [
            AVURLAssetPreferPreciseDurationAndTimingKey: false
        ]
        let asset = AVURLAsset(url: audioUrl, options: assetOptions)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30.0 // 30 секунд предбуферизации для стабильного фонового воспроизведения
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true

        DispatchQueue.main.async {
            guard self.currentTrack?.id == track.id else { return }
            Self.takeSound()
            self.setupPlayer(with: item, track: track)
            self.triggerCaching(for: track)
        }
    }

    /// Играет поток через локальный прокси: плеер видит обычный HTTP с Range,
    /// а прокси берёт у googlevideo короткие куски (большой запрос YouTube обрывает)
    private func playViaStreamProxy(track: PlayerTrack, remoteURL: URL) {
        print("AudioPlayer: ▶️ Играем через локальный прокси: \(track.id)")
        Task { [weak self] in
            let localURL = await StreamProxy.shared.localURL(for: remoteURL)
            await MainActor.run {
                guard let self = self, self.currentTrack?.id == track.id else { return }
                guard let localURL = localURL else {
                    print("AudioPlayer: ⚠️ Прокси недоступен для \(track.id), запасной путь")
                    if YouTubeService.shared.requiresDownloadBeforePlayback(remoteURL) {
                        self.playViaTemporaryFile(track: track, remoteURL: remoteURL)
                    } else {
                        self.playYouTubeDirectly(track: track, audioUrl: remoteURL)
                    }
                    return
                }
                let item = AVPlayerItem(asset: AVURLAsset(url: localURL))
                item.preferredForwardBufferDuration = 30.0
                item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
                Self.takeSound()
                self.setupPlayer(with: item, track: track)
                self.triggerCaching(for: track)
            }
        }
    }

    /// Скачивает поток во временный файл и играет его (для ссылок, которые AVPlayer не открывает напрямую)
    private func playViaTemporaryFile(track: PlayerTrack, remoteURL: URL) {
        print("AudioPlayer: ⬇️ Скачиваем трек перед воспроизведением: \(track.id)")
        Task { [weak self] in
            let fileURL = await AudioPlayerManager.downloadToTemporaryFile(remoteURL, trackId: track.id)
            await MainActor.run {
                guard let self = self, self.currentTrack?.id == track.id else { return }
                guard let fileURL = fileURL else {
                    YouTubeService.shared.invalidateStreamCache(for: track.id)
                    self.startFailed(track, reason: "Не удалось загрузить «\(track.title)»") {
                        "Не удалось загрузить «\(track.title)» с YouTube. Попробуйте ещё раз."
                    }
                    return
                }
                Self.takeSound()
                self.setupPlayer(with: AVPlayerItem(url: fileURL), track: track)
            }
        }
    }

    private static func downloadToTemporaryFile(_ url: URL, trackId: String) async -> URL? {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("YouTubeStreams", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        // Уже скачивали в этой сессии
        let baseName = trackId.uuidCompatible
        if let existing = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .first(where: { $0.deletingPathExtension().lastPathComponent == baseName && $0.pathExtension != "part" }) {
            return existing
        }

        // googlevideo отдаёт такие ссылки только кусками — запрос файла целиком получает 403
        let partial = folder.appendingPathComponent("\(baseName).part")
        guard await RangedDownloader.download(from: url, to: partial) else {
            print("AudioPlayer: ❌ Не удалось скачать поток \(trackId)")
            try? fileManager.removeItem(at: partial)
            return nil
        }
        let ext = AudioFileSniffer.fileExtension(for: partial, fallback: "m4a")
        let destination = folder.appendingPathComponent("\(baseName).\(ext)")
        try? fileManager.removeItem(at: destination)
        do {
            try fileManager.moveItem(at: partial, to: destination)
            return destination
        } catch {
            print("AudioPlayer: ❌ Не удалось сохранить поток: \(error.localizedDescription)")
            return nil
        }
    }

    /// Технический код причины сбоя плеера: код ошибки AVFoundation и HTTP-статус сервера (если был)
    private static func failureDetail(for item: AVPlayerItem, error: Error?) -> String? {
        var parts: [String] = []
        if let nsError = error as NSError? {
            parts.append("\(nsError.code)")
            if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
                parts.append("\(underlying.code)")
            }
        }
        if let event = item.errorLog()?.events.last, event.errorStatusCode != 0 {
            parts.append("HTTP \(event.errorStatusCode)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    /// Самовосстановление: YouTube иногда помечает идентификатор посетителя как «бота» — тогда звук
    /// перестаёт грузиться у всех песен, а смена сети не помогает. Сбрасываем сессию и пробуем ещё раз
    /// (не чаще раза в 5 минут и один раз на трек).
    private var lastSessionHeal: Date = .distantPast
    private var healedTrackID: String?

    /// Сколько песен подряд не удалось включить (нет на YouTube, ссылка не получена, не загрузилась)
    private var failedStartStreak = 0
    /// Паузы перед следующей песней после неудачи, с. Сбой YouTube часто проходит сам, поэтому радио и волна пробуют
    /// дольше обычных списков (им — первые три паузы). В сумме меньше 30 с: столько iOS даёт приложению без звука
    private static let failurePauses: [Double] = [0.8, 0.8, 0.8, 3, 5, 8]

    /// Песня не включилась. Нет связи с YouTube — ждём её на этой же песне (или играем скачанное), связь есть — идём
    /// к следующей: музыка не должна замолкать из-за одной песни. Неудач подряд слишком много — останавливаемся
    private func startFailed(_ track: PlayerTrack, reason: String, giveUp: @escaping () -> String) {
        loadingWatchdog?.cancel()
        playbackState = .stopped
        isBuffering = false
        // Файлу на устройстве и радиостанции эфира YouTube не нужен
        let isFromYouTube = !isOnDevice(track) && !LiveRadio.isLive(track) && track.remoteURL == nil
        Task { @MainActor [weak self] in
            var isReachable = true
            if isFromYouTube { isReachable = await NetworkCheck.isYouTubeReachable() }
            // Пока проверяли, могли включить другое
            guard let self = self, self.currentTrack == track, self.playbackState == .stopped else { return }
            guard isReachable else {
                self.failedStartStreak = 0
                if let index = self.nextOnDevice() {
                    self.showPlaybackError("Нет связи с YouTube — включаем скачанное")
                    self.playQueueTrack(at: index)
                } else {
                    self.startWaiting(for: .network)
                }
                return
            }
            if isFromYouTube, self.healSessionAndRetry(track) { return }
            // YouTube отказал всей сети — следующая песня не поможет: играем скачанное, а нет его — ждём
            if isFromYouTube, SoundRefusal.isWholeNetwork(YouTubeService.shared.lastExtractionFailureReason(for: track.id)) {
                self.failedStartStreak = 0
                if let index = self.nextOnDevice() {
                    self.showPlaybackError(SoundRefusal.advice)
                    self.playQueueTrack(at: index)
                } else {
                    self.startWaiting(for: .refusal)
                }
                return
            }

            let isEndless = AppleSongPlayback.shared.isEndlessQueue
            let pauses = isEndless ? Self.failurePauses : Array(Self.failurePauses.prefix(3))
            self.failedStartStreak += 1
            guard self.failedStartStreak <= pauses.count, isEndless || self.upcomingTrack() != nil else {
                self.failedStartStreak = 0
                self.endBackgroundTask()
                self.showPlaybackError(giveUp())
                return
            }
            print("AudioPlayer: ⏭ \(reason) — следующая песня (неудач подряд: \(self.failedStartStreak))")
            self.showPlaybackError("\(reason) — следующая песня")
            let pause = pauses[self.failedStartStreak - 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
                guard let self = self, self.currentTrack == track, self.playbackState == .stopped else { return }
                self.nextTrack()
            }
        }
    }

    /// Песню можно включить без интернета
    private func isOnDevice(_ track: PlayerTrack) -> Bool {
        // У песни Apple Music в очереди свой id, а скачана она под id ролика
        let real = AppleSongPlayback.isPlaceholder(track.id)
            ? AppleSongPlayback.shared.resolvedTrack(forPlaceholder: track.id) ?? track
            : track
        return offlineFileURL(for: real) != nil || CacheManager.shared.getCachedURL(for: real.id) != nil
    }

    /// Ближайшая песня очереди, которой не нужен интернет
    private func nextOnDevice() -> Int? {
        let list = getPlaylist()
        let start = currentTrackIndex + 1
        guard start > 0, start < list.count else { return nil }
        return (start..<min(start + 50, list.count)).first { isOnDevice(list[$0]) }
    }

    private func playQueueTrack(at index: Int) {
        let track = getPlaylist()[index]
        currentTrackIndex = index
        currentTrack = track
        loadAndPlay(track: track)
    }

    // MARK: - Ожидание: музыка продолжится сама

    /// Чего ждёт плеер, когда играть пока нечего
    private enum Wait {
        /// Новых песен радио или волны: очередь кончилась раньше, чем их подобрали
        case songs
        /// Связи с YouTube: песня та же, продолжит с места обрыва
        case network
        /// YouTube отказал всей сети. Часто это проходит за минуту, поэтому просим ссылку на звук ещё, но не подряд
        case refusal

        var note: String {
            switch self {
            case .songs: return "новые песни"
            case .network: return "связь с YouTube"
            case .refusal: return "YouTube: отказал всей сети"
            }
        }
    }
    private var wait: Wait?
    private var waitTimer: Timer?
    private var waitStarted = Date()
    /// Когда просить ссылку снова, через сколько секунд после отказа
    private static let refusalPauses: [Double] = [15, 30, 60]
    private var refusalTries = 0
    private var nextTry = Date()
    /// Ждали интернета и нажали паузу — «Играть» откроет эту же песню заново
    private var reloadOnResume = false

    private func startWaiting(for reason: Wait) {
        stopWaiting()
        wait = reason
        waitStarted = Date()
        refusalTries = 0
        nextTry = Date().addingTimeInterval(Self.refusalPauses[0])
        print("AudioPlayer: ⏳ Ждём \(reason.note)")
        loadingWatchdog?.cancel()
        cancelCrossfade()
        // Без звука iOS скоро усыпит приложение — просим ещё немного времени
        startBackgroundTask()
        player?.pause()
        playbackState = .loading
        isBuffering = true
        updateNowPlayingPlaybackState()
        updateSharedPlayerState()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            self?.checkWait()
        }
        RunLoop.main.add(timer, forMode: .common)
        waitTimer = timer
        checkWait()
    }

    private func checkWait() {
        guard let reason = wait, let track = currentTrack else { return }
        let waited = Date().timeIntervalSince(waitStarted)
        // Приложение могло проспать это время: включать музыку через час, когда его открыли, уже не нужно
        guard waited < 600 else {
            pauseWaiting()
            showPlaybackError(reason == .refusal ? SoundRefusal.advice : "Нет связи с YouTube — нажмите ▶︎, когда она появится")
            return
        }
        switch reason {
        case .songs:
            if waited >= 10 { playbackErrorMessage = "Новые песни ещё загружаются — проверьте интернет" }
            AppleSongPlayback.shared.askForMore()
        case .network:
            playbackErrorMessage = "Нет связи с YouTube — продолжу, как только появится"
            Task { @MainActor [weak self] in
                guard await NetworkCheck.isYouTubeReachable(), let self = self,
                      self.wait == .network, self.currentTrack == track else { return }
                self.loadAndPlay(track: track)
            }
        case .refusal:
            playbackErrorMessage = SoundRefusal.advice
            guard Date() >= nextTry else { return }
            refusalTries += 1
            // Пока ответа нет, второй раз не просим
            nextTry = .distantFuture
            YouTubeService.shared.getAudioURL(for: track.id, urgent: true) { [weak self] url in
                DispatchQueue.main.async {
                    guard let self = self, self.wait == .refusal, self.currentTrack == track else { return }
                    let isRefused = SoundRefusal.isWholeNetwork(YouTubeService.shared.lastExtractionFailureReason(for: track.id))
                    guard url == nil, isRefused else {
                        self.loadAndPlay(track: track)
                        return
                    }
                    self.nextTry = Date().addingTimeInterval(Self.refusalPauses[min(self.refusalTries, Self.refusalPauses.count - 1)])
                }
            }
        }
    }

    private func stopWaiting() {
        guard wait != nil else { return }
        wait = nil
        waitTimer?.invalidate()
        waitTimer = nil
        playbackErrorMessage = nil
    }

    /// Больше не ждать: «Играть» включит следующую песню, а если не было связи или YouTube отказал — эту же
    private func pauseWaiting() {
        advanceOnResume = wait == .songs
        reloadOnResume = !advanceOnResume
        stopWaiting()
        playbackState = .paused
        isBuffering = false
        endBackgroundTask()
        updateNowPlayingPlaybackState()
        updateSharedPlayerState()
    }

    private func healSessionAndRetry(_ track: PlayerTrack) -> Bool {
        guard track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги",
              healedTrackID != track.id,
              Date().timeIntervalSince(lastSessionHeal) > 300 else { return false }
        lastSessionHeal = Date()
        healedTrackID = track.id
        print("AudioPlayer: 🩹 Звук не получен — сбрасываем сессию YouTube и пробуем ещё раз: \(track.id)")
        YouTubeService.shared.resetSession()
        AppRouter.shared.showToast("Обновляем соединение с YouTube…", icon: "arrow.clockwise")
        loadAndPlay(track: track)
        return true
    }

    private func startLoadingWatchdog(for track: PlayerTrack) {
        loadingWatchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.currentTrack?.id == track.id, self.playbackState == .loading else { return }
            print("AudioPlayer: ⏱ Трек не загрузился за 35 с: \(track.id) — \(track.title)")
            self.player?.pause()
            self.startFailed(track, reason: "«\(track.title)» не загрузилась") {
                let isYouTube = track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги"
                let explanation = isYouTube
                    ? YouTubeService.shared.userFacingFailureMessage(for: track.id)
                    : "Источник не ответил"
                return "«\(track.title)» не загрузилась. \(explanation). Если так со всеми песнями — попробуйте другую сеть (Wi‑Fi ↔ мобильный интернет)."
            }
        }
        loadingWatchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 35, execute: work)
    }

    private func showPlaybackError(_ message: String) {
        playbackErrorMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + (message.count > 80 ? 8 : 4)) { [weak self] in
            if self?.playbackErrorMessage == message {
                self?.playbackErrorMessage = nil
            }
        }
    }
    
    /// Если не открылся файл из кэша (битый/неверный формат) — удаляем его, чтобы повтор пошёл по сети
    private func dropBrokenCacheIfNeeded(item: AVPlayerItem, track: PlayerTrack) {
        guard let urlAsset = item.asset as? AVURLAsset, urlAsset.url.isFileURL else { return }
        if let localURL = track.localURL, localURL.standardizedFileURL == urlAsset.url.standardizedFileURL {
            return // Это файл медиатеки, а не кэш
        }
        CacheManager.shared.removeCachedTrack(trackId: track.id)
    }
    
    private func removeTimeObserver() {
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
            timeObserverToken = nil
        }
    }
    
    // MARK: - Авто-ретрай при ошибке воспроизведения
    
    /// Повторная попытка воспроизведения трека (макс. 2 попытки с задержкой 1.5 сек)
    private func retryPlayback(track: PlayerTrack) {
        guard retryCount < maxRetries else {
            print("AudioPlayerManager: ❌ Исчерпаны все \(maxRetries) попытки для трека: \(track.title)")
            if LiveRadio.isLive(track) {
                liveFailureStreak += 1
                if liveFailureStreak >= 4 {
                    liveFailureStreak = 0
                    retryCount = 0
                    lastFailureDetail = nil
                    playbackState = .stopped
                    isBuffering = false
                    endBackgroundTask()
                    showPlaybackError("Радиостанции не отвечают — проверьте интернет и нажмите ▶︎ ещё раз.")
                    return
                }
            }
            let detail = lastFailureDetail.map { " (\($0))" } ?? ""
            lastFailureDetail = nil
            retryCount = 0
            guard LiveRadio.isLive(track) else {
                startFailed(track, reason: "«\(track.title)» недоступна\(detail)") {
                    "«\(track.title)» недоступна\(detail). Если так со всеми песнями — попробуйте другую сеть (Wi‑Fi ↔ мобильный интернет)."
                }
                return
            }
            showPlaybackError("Станция «\(track.title)» недоступна\(detail) — переключаемся на следующую.")
            playbackState = .stopped
            isBuffering = false
            endBackgroundTask()
            // Автоматически переходим на следующий трек
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.nextTrack()
            }
            return
        }
        
        retryCount += 1
        print("AudioPlayerManager: 🔄 Повторная попытка \(retryCount)/\(maxRetries) для трека: \(track.title)")
        // Обрыв посреди песни — запомним место (эфир не перематывается)
        if !LiveRadio.isLive(track), currentTrack?.id == track.id, currentTime > 3 {
            retryResumePosition = (track.id, currentTime)
        }
        StreamProxy.shared.wake()
        playbackState = .loading
        isBuffering = true
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.loadAndPlay(track: track)
        }
    }
    
    @objc private func playerItemDidReachEnd() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // Идёт плавный переход: следующий трек уже звучит — завершаем переход, а не грузим заново
            if self.crossfade != nil {
                self.finishCrossfade()
                return
            }
            // Конец уже обработан: идёт тишина перед следующей песней, ждём её саму или «Играть»
            if self.isInSongGap || self.advanceOnResume || self.wait != nil { return }
            // Дослушано до конца — в следующий раз начнём сначала
            if let finished = self.currentTrack {
                self.clearPlayheadPosition(for: finished.id)
            }
            // Эфир «закончился» — значит, станция оборвала связь: переподключаемся
            if let current = self.currentTrack, LiveRadio.isLive(current) {
                print("AudioPlayerManager: 📻 Эфир прервался — переподключаемся к «\(current.title)»")
                self.retryPlayback(track: current)
                return
            }
            if self.repeatMode == .one {
                self.seek(to: 0)
                self.player?.play()
                self.playbackState = .playing
                return
            }
            let list = self.getPlaylist()
            if !self.repeatsQueue && self.currentTrackIndex + 1 >= list.count {
                // Радио и волна не кончаются: ждём новые песни
                if AppleSongPlayback.shared.isEndlessQueue {
                    self.startWaiting(for: .songs)
                    return
                }
                // Очередь закончилась: ставим на паузу в начале трека
                self.player?.pause()
                self.seek(to: 0)
                self.currentTime = 0
                self.playbackState = .paused
                self.updateNowPlayingPlaybackState()
                self.updateSharedPlayerState()
                // Радио, волна, альбом из Apple Music: дальше есть песни, для которых пара ещё не найдена
                if let current = self.currentTrack {
                    AppleSongPlayback.shared.continueAfterQueueEnd(currentTrackID: current.id)
                }
                return
            }
            self.advanceAfterEnd()
        }
    }

    // MARK: - Тишина между песнями

    /// Настройка «Тишина между песнями», секунд (0 — выключена). Работает, только когда плавный переход выключен.
    static let songGapKey = "songGapSeconds"
    static var songGapSetting: Double {
        UserDefaults.standard.object(forKey: songGapKey) as? Double ?? 0
    }

    /// Сейчас идёт пауза перед следующей песней
    @Published private(set) var isInSongGap = false
    private var songGapWork: DispatchWorkItem?
    /// Пауза нажата во время тишины — «Играть» включит следующую песню
    private var advanceOnResume = false

    /// Песня закончилась: следующая — сразу или после короткой тишины, чтобы песня «отзвучала»
    private func advanceAfterEnd() {
        let gap = Self.songGapSetting
        guard gap > 0, Self.crossfadeSetting <= 0,
              let current = currentTrack, !LiveRadio.isLive(current),
              !isLongForm(current, duration: duration) else {
            nextTrack()
            return
        }
        cancelSongGap()
        // В фоне iOS может приостановить приложение, пока звук молчит, — держим его живым до следующей песни
        startBackgroundTask()
        player?.pause()
        isInSongGap = true
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.isInSongGap else { return }
            self.isInSongGap = false
            self.songGapWork = nil
            self.nextTrack()
        }
        songGapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + gap, execute: work)
    }

    private func cancelSongGap() {
        songGapWork?.cancel()
        songGapWork = nil
        if isInSongGap { isInSongGap = false }
    }
    
    @objc private func playerItemFailedToPlayToEndTime(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let current = self.currentTrack else { return }
            print("AudioPlayerManager: ⚠️ Сбой стриминга (FailedToPlayToEndTime) для трека \(current.title)")
            if let item = notification.object as? AVPlayerItem {
                let streamError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self.lastFailureDetail = AudioPlayerManager.failureDetail(for: item, error: streamError)
                self.dropBrokenCacheIfNeeded(item: item, track: current)
            }
            if current.sourceName.contains("YouTube") || current.sourceName == "Аудиокниги" {
                YouTubeService.shared.invalidateStreamCache(for: current.id)
            }
            self.retryPlayback(track: current)
        }
    }
    
    @objc private func playerItemPlaybackStalled(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            print("AudioPlayerManager: ⏳ Воспроизведение подвисло (PlaybackStalled), ожидание буфера...")
            self.isBuffering = true
            self.player?.play()
        }
    }
    
    // MARK: - Системный экран блокировки (MPNowPlayingInfoCenter)
    
    private func updateNowPlayingInfo(for track: PlayerTrack) {
        var nowPlayingInfo: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.sourceName
        ]
        // Подписи из Apple Music, если трек уже нашёлся в каталоге
        if let apple = NowPlayingAppleInfo.shared.cached(for: track.id) {
            nowPlayingInfo[MPMediaItemPropertyTitle] = apple.title
            nowPlayingInfo[MPMediaItemPropertyArtist] = apple.artist
            if let album = apple.album, !album.isEmpty {
                nowPlayingInfo[MPMediaItemPropertyAlbumTitle] = album
            }
        }
        
        if duration > 0 {
            nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = duration
            nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        }
        
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
        if LiveRadio.isLive(track) {
            nowPlayingInfo[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        
        // Обложка для Lock Screen: локальная или YouTube
        var localCover: UIImage? = nil
        if let coverURL = track.localCoverURL, let image = UIImage(contentsOfFile: coverURL.path) {
            // Используем локальную обложку (скачанные треки)
            localCover = image
            nowPlayingInfo[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        } else if let image = drawPlaceholderImage(title: track.title) {
            // Временная заглушка, пока грузится обложка с YouTube
            nowPlayingInfo[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
        updateRemoteCommands(for: track)
        if LiveRadio.isLive(track) {
            LiveRadio.shared.updateLockScreen()
        }
        
        // Живые обложки: видео Apple Music для плеера и анимация на экране блокировки (iOS 26)
        MotionArtworkCenter.shared.trackChanged(track)
        NowPlayingAppleInfo.shared.trackChanged(track)
        AppleSongPlayback.shared.currentTrackChanged(track.id)
        if let localCover = localCover {
            LockScreenMotion.apply(track: track, cover: localCover)
        }
        
        // Асинхронно загружаем реальную обложку YouTube-трека для Lock Screen
        if track.localCoverURL == nil && (track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги" || LiveRadio.isLive(track)) {
            RemoteCoverUtility.loadCover(for: track.artworkKey) { [weak self] coverImage in
                guard let coverImage = coverImage else { return }
                DispatchQueue.main.async {
                    // Обновляем обложку в Lock Screen, только если этот трек ещё играет
                    guard self?.currentTrack?.id == track.id else { return }
                    MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] =
                        MPMediaItemArtwork(boundsSize: coverImage.size) { _ in coverImage }
                    LockScreenMotion.apply(track: track, cover: coverImage)
                }
            }
        }
    }
    
    private func updateNowPlayingPlaybackState() {
        let rate = playbackState == .playing ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
    }
    
    private func updateNowPlayingTime() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
    }
    
    /// Отрисовка красивой обложки-заглушки для экрана блокировки
    private func drawPlaceholderImage(title: String) -> UIImage? {
        let size = CGSize(width: 400, height: 400)
        UIGraphicsBeginImageContext(size)
        defer { UIGraphicsEndImageContext() }
        
        guard let context = UIGraphicsGetCurrentContext() else { return nil }
        
        // Задний фон - темно-фиолетовый градиент
        let colors = [UIColor(red: 0.04, green: 0.06, blue: 0.11, alpha: 1.0).cgColor,
                      UIColor(red: 0.15, green: 0.10, blue: 0.25, alpha: 1.0).cgColor] as CFArray
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: nil) else { return nil }
        context.drawLinearGradient(gradient, start: CGPoint.zero, end: CGPoint(x: 0, y: 400), options: [])
        
        // Рисуем светящуюся неоновую окружность по центру
        context.setLineWidth(6.0)
        context.setStrokeColor(UIColor(red: 0.62, green: 0.31, blue: 0.87, alpha: 0.8).cgColor)
        context.setShadow(offset: .zero, blur: 15.0, color: UIColor(red: 0.62, green: 0.31, blue: 0.87, alpha: 1.0).cgColor)
        context.addEllipse(in: CGRect(x: 100, y: 100, width: 200, height: 200))
        context.strokePath()
        
        // Текст - первая буква названия трека по центру
        let firstLetter = String(title.first ?? "🎵").uppercased()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 90),
            .foregroundColor: UIColor.white
        ]
        
        let textSize = firstLetter.size(withAttributes: attributes)
        let rect = CGRect(
            x: (400 - textSize.width) / 2,
            y: (400 - textSize.height) / 2,
            width: textSize.width,
            height: textSize.height
        )
        firstLetter.draw(in: rect, withAttributes: attributes)
        
        return UIGraphicsGetImageFromCurrentImageContext()
    }
    
    // MARK: - Системные события воспроизведения (Наушники / Экран блокировки)
    
    private func setupRemoteCommandCenter() {
        let commandCenter = MPRemoteCommandCenter.shared()
        
        // Play command
        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            // После сбоя — тоже: раньше ▶︎ с экрана блокировки и наушников молча не срабатывала
            if self?.playbackState == .paused || self?.playbackState == .stopped {
                self?.togglePlayPause()
                return .success
            }
            return .commandFailed
        }
        
        // Pause command
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            if self?.playbackState == .playing {
                self?.togglePlayPause()
                return .success
            }
            return .commandFailed
        }
        
        // Toggle Play/Pause command (нажатие на AirPods / Bluetooth-гарнитуру)
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePlayPause()
            return .success
        }
        
        // Next command
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.nextTrack()
            return .success
        }
        
        // Previous command
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.previousTrack()
            return .success
        }
        
        // Skip Forward (30 сек для аудиокниг и подкастов). Включается только у длинных записей:
        // пока он включён, iOS показывает на экране блокировки «+30/−15» вместо «⏮ ⏭»
        commandCenter.skipForwardCommand.preferredIntervals = [30]
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipForwardCommand.addTarget { [weak self] _ in
            self?.skipForward30()
            return .success
        }
        
        // Skip Backward (15 сек для аудиокниг и подкастов)
        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.addTarget { [weak self] _ in
            self?.skipBackward15()
            return .success
        }
        
        // Scrubbing (перемотка из шторки)
        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: positionEvent.positionTime)
            return .success
        }
    }
    
    /// Кнопки экрана блокировки под текущий трек: песни и эфир — «⏮ ⏯ ⏭» (у песен — ползунок перемотки),
    /// аудиокниги и записи длиннее 20 минут — «−15 ⏯ +30»
    private func updateRemoteCommands(for track: PlayerTrack) {
        let commandCenter = MPRemoteCommandCenter.shared()
        let longForm = isLongForm(track, duration: duration)
        let live = LiveRadio.isLive(track)
        commandCenter.skipForwardCommand.isEnabled = longForm && !live
        commandCenter.skipBackwardCommand.isEnabled = longForm && !live
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true
        // Прямой эфир перематывать некуда
        commandCenter.changePlaybackPositionCommand.isEnabled = !live
    }

    // MARK: - Виджет

    func updateSharedPlayerState() {
        DispatchQueue.main.async { WidgetFeed.shared.refresh() }
    }
}


// MARK: - Сохранение сеанса: очередь, трек и место (переживают выгрузку приложения)

extension AudioPlayerManager {
    /// Вернуть то, что играло до выгрузки приложения: трек на паузе, очередь, режимы
    fileprivate func restoreSession() {
        guard currentTrack == nil, let session = PlaybackSessionStore.load() else { return }
        // Заглушки Apple Music без данных песни не восстановить — пропускаем их
        let saved = session.tracks.filter { !AppleSongPlayback.isPlaceholder($0.id) || $0.appleSong != nil }
        let tracks = saved.map { $0.playerTrack }
        guard let current = tracks.first(where: { $0.id == session.currentID }) else { return }

        isShuffleEnabled = session.shuffle
        repeatMode = RepeatMode(sessionValue: session.repeatMode)
        if session.shuffle {
            let byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let original = (session.originalOrder ?? []).compactMap { byID[$0] }
            playlist = original.isEmpty ? tracks : original
            shuffledPlaylist = tracks
        } else {
            playlist = tracks
            shuffledPlaylist = []
        }

        restoredTrackID = current.id
        currentTrack = current
        currentTrackIndex = getPlaylist().firstIndex(of: current) ?? 0
        let isLive = LiveRadio.isLive(current)
        let length = session.duration > 0 ? session.duration : (current.duration ?? 0)
        var position = PlaybackSessionStore.position(for: current.id) ?? 0
        // Эфир — с текущего момента; дослушанный трек — с начала
        if isLive || (length > 0 && position > length - 5) { position = 0 }
        duration = isLive ? 0 : length
        currentTime = position
        playbackState = .paused
        print("AudioPlayerManager: ↩️ Восстановлено после перезапуска: «\(current.title)» с \(Int(position)) с, в очереди \(tracks.count)")

        // Песни Apple Music без найденного звука — вернуть их данные (после запуска: без обращения к другим синглтонам в init)
        let songs = saved.compactMap { $0.appleSong }
        DispatchQueue.main.async { [weak self] in
            songs.forEach { AppleSongPlayback.shared.registerPlaceholder($0) }
            if let context = session.context {
                AppleSongPlayback.shared.restoreEndless(context: context, tracks: saved)
            }
            self?.updateSharedPlayerState()
        }
    }

    /// Песня, на которой остановились, радио больше не подходит: вместо неё — следующая, тоже на паузе
    func skipRestoredTrack() {
        guard let current = currentTrack, restoredTrackID == current.id, playbackState == .paused, let next = upNext.first else { return }
        removeFromQueues(trackId: current.id)
        restoredTrackID = next.id
        currentTrack = next
        currentTime = 0
        duration = next.duration ?? 0
        syncCurrentIndex()
        updateSharedPlayerState()
    }

    /// ▶︎ на восстановленном треке: открываем его и продолжаем с сохранённого места
    fileprivate func resumeRestoredSession(_ track: PlayerTrack) {
        let position = currentTime
        if position > 3, !LiveRadio.isLive(track), !AppleSongPlayback.isPlaceholder(track.id) {
            retryResumePosition = (track.id, position)
        }
        print("AudioPlayerManager: ▶︎ Продолжаем восстановленный трек «\(track.title)» с \(Int(position)) с")
        loadAndPlay(track: track)
    }

    /// Следим за очередью, треком и местом — сохраняем при изменениях, на паузе и при уходе в фон
    fileprivate func observeSession() {
        let queue = $playlist.map { _ in Void() }.eraseToAnyPublisher()
        let shuffledQueue = $shuffledPlaylist.map { _ in Void() }.eraseToAnyPublisher()
        let track = $currentTrack.map { $0?.id }.removeDuplicates().map { _ in Void() }.eraseToAnyPublisher()
        let shuffle = $isShuffleEnabled.removeDuplicates().map { _ in Void() }.eraseToAnyPublisher()
        let repeating = $repeatMode.map { _ in Void() }.eraseToAnyPublisher()
        Publishers.MergeMany([queue, shuffledQueue, track, shuffle, repeating])
            .debounce(for: .seconds(1.5), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.saveSession() }
            .store(in: &sessionCancellables)

        // Место в треке — раз в 5 с, пока играет
        $currentTime
            .throttle(for: .seconds(5), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] seconds in
                guard let self = self, let track = self.currentTrack, self.playbackState == .playing else { return }
                self.savePosition(seconds, for: track)
            }
            .store(in: &sessionCancellables)

        // Пауза — сохраняем сразу: в фоне приложение вскоре усыпят и могут выгрузить
        $playbackState
            .removeDuplicates()
            .filter { $0 == .paused }
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.saveSessionNow() }
            }
            .store(in: &sessionCancellables)

        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.didEnterBackground()
        }
        _ = center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.saveSessionNow()
        }
        _ = center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.releaseMemory(dropCovers: true)
        }
    }

    fileprivate func savePosition(_ seconds: Double, for track: PlayerTrack) {
        guard seconds.isFinite, !LiveRadio.isLive(track), !AppleSongPlayback.isPlaceholder(track.id) else { return }
        PlaybackSessionStore.savePosition(trackID: track.id, seconds: seconds)
    }

    func saveSessionNow() {
        if let track = currentTrack { savePosition(currentTime, for: track) }
        saveSession()
    }

    /// Очередь и текущий трек — в файл (очень длинные списки — окном вокруг текущего трека)
    fileprivate func saveSession() {
        guard let current = currentTrack else { return }
        let active = getPlaylist()
        var window = [current]
        if let index = active.firstIndex(of: current) {
            let lower = max(0, index - 300)
            let upper = min(active.count, index + 1700)
            window = Array(active[lower..<upper])
        }
        let apple = AppleSongPlayback.shared
        let tracks = window.map { track in
            PlaybackSession.Track(
                track,
                appleSong: AppleSongPlayback.isPlaceholder(track.id) ? apple.placeholderSong(for: track.id) : nil
            )
        }
        var original: [String]? = nil
        if isShuffleEnabled {
            let included = Set(window.map { $0.id })
            original = playlist.map { $0.id }.filter { included.contains($0) }
        }
        let session = PlaybackSession(
            tracks: tracks,
            originalOrder: original,
            currentID: current.id,
            duration: duration.isFinite ? duration : 0,
            shuffle: isShuffleEnabled,
            repeatMode: repeatMode.sessionValue,
            savedAt: Date(),
            context: apple.isEndlessQueue ? apple.playingContext : nil
        )
        PlaybackSessionStore.save(session)
    }

    /// Ушли в фон: сохраняем всё; если ничего не играет — освобождаем память,
    /// чтобы iOS реже выгружала приложение, пока оно стоит на паузе
    fileprivate func didEnterBackground() {
        saveSessionNow()
        if playbackState != .playing {
            releaseMemory(dropCovers: true)
        }
    }

    fileprivate func releaseMemory(dropCovers: Bool) {
        if playbackState != .playing, crossfade == nil {
            // Заранее открытый следующий трек держит буфер звука — на паузе он не нужен
            dropWarm()
        }
        if dropCovers {
            ThumbnailCache.shared.removeAll()
            Task { await YouTubeLinks.shared.releaseMemory() }
        }
    }
}

extension RepeatMode {
    var sessionValue: String {
        switch self {
        case .none: return "none"
        case .all: return "all"
        case .one: return "one"
        }
    }

    init(sessionValue: String) {
        switch sessionValue {
        case "all": self = .all
        case "one": self = .one
        default: self = .none
        }
    }
}

// MARK: - Конвертация в формат трека плейлиста
extension PlayerTrack {
    func toPlaylistTrack() -> PlaylistTrack {
        var relativePath: String? = nil
        if let localURL = localURL {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let docsPath = docs.standardizedFileURL.path
            let filePath = localURL.standardizedFileURL.path
            if filePath.hasPrefix(docsPath) {
                var rel = filePath.replacingOccurrences(of: docsPath, with: "")
                if rel.hasPrefix("/") {
                    rel.removeFirst()
                }
                relativePath = rel
            } else {
                // Песня из «Музыки» на iPhone — ссылка «ipod-library://…», её нужно сохранить целиком
                relativePath = localURL.isFileURL ? localURL.lastPathComponent : localURL.absoluteString
            }
        }
        
        var coverRelPath: String? = nil
        if let localCoverURL = localCoverURL {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let docsPath = docs.standardizedFileURL.path
            let filePath = localCoverURL.standardizedFileURL.path
            if filePath.hasPrefix(docsPath) {
                var rel = filePath.replacingOccurrences(of: docsPath, with: "")
                if rel.hasPrefix("/") {
                    rel.removeFirst()
                }
                coverRelPath = rel
            } else {
                coverRelPath = localCoverURL.lastPathComponent
            }
        }
        
        return PlaylistTrack(
            id: id,
            title: title,
            artist: artist,
            sourceName: sourceName,
            localRelativePath: relativePath,
            remoteURLString: remoteURL?.absoluteString,
            googleFileId: googleFileId,
            localCoverPath: coverRelPath,
            duration: duration
        )
    }
}
