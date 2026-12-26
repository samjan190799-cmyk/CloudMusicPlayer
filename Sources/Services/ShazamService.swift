import Foundation
import AVFoundation
import Combine
import ShazamKit

/// Песня, найденная Shazam. Для остального приложения она — песня Apple Music (`song`): звук для неё ищется
/// на YouTube так же, как для чартов и альбомов, и те же у неё ♥, загрузка и меню
struct ShazamRecord: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let artworkURLString: String?
    let appleMusicURLString: String?
    /// Найденный звук. Хранится вместе с песней: общий список пар чистится, и ♥ в истории погасли бы
    var youTubeID: String?
    var youTubeDuration: Int?
    let foundAt: Date

    var artworkURL: URL? {
        artworkURLString.flatMap { URL(string: $0) }
    }

    /// Та же песня для очереди, ♥, загрузки и меню
    var song: AppleSong {
        AppleSong(
            id: songID,
            title: title,
            artist: artist,
            album: nil,
            durationSeconds: 0,
            // «…/400x400cc.jpg» → «…/{w}x{h}cc.jpg»
            artworkTemplate: artworkURLString?.replacingOccurrences(
                of: #"/\d+x\d+(?=[^/]*$)"#, with: "/{w}x{h}", options: .regularExpression
            )
        )
    }

    var youTubeTrack: YouTubeTrack? {
        guard let id = youTubeID else { return nil }
        return YouTubeTrack(
            id: id,
            title: title,
            uploader: artist,
            duration: youTubeDuration ?? 0,
            thumbnailUrl: artworkURLString ?? "https://img.youtube.com/vi/\(id)/hqdefault.jpg"
        )
    }

    var songID: String {
        appleMusicID ?? "shazam:" + id
    }

    /// id песни из её ссылки: «…/album/1444888936?i=1444889206» или «…/song/1444889206»
    private var appleMusicID: String? {
        guard let link = appleMusicURLString.flatMap({ URLComponents(string: $0) }) else { return nil }
        let path = link.path.split(separator: "/").map(String.init)
        let id = link.queryItems?.first { $0.name == "i" }?.value ?? (path.contains("song") ? path.last : nil)
        return id.flatMap { Int($0) == nil ? nil : $0 }
    }
}

/// Распознавание музыки вокруг через ShazamKit: слушает микрофон до 15 секунд и находит песню в каталоге Shazam.
/// Звук для неё сразу же ищет `AppleSongPlayback`. На экране приложения этим управляет `ShazamView`,
/// поверх других программ — `ShazamCard`
final class ShazamService: NSObject, ObservableObject {
    static let shared = ShazamService()

    enum State: Equatable {
        case idle
        case listening
        case result(ShazamRecord)
        case notFound
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var history: [ShazamRecord] = [] {
        didSet { withoutPair = history.filter { $0.youTubeID == nil }.map { $0.songID } }
    }

    /// На каждый раз новый: старый помнит формат микрофона, а его меняют наушники и другие программы
    private var engine: AVAudioEngine?
    private var session: SHSession?
    /// Когда перестанем слушать, если не узнаем раньше
    @Published private(set) var listensUntil = Date.distantPast
    /// Наша музыка играла: после Shazam вернуть её
    private var resumesMusic = false
    /// Звук включён под микрофон и ещё никому не отдан: плеер, забирая его, меняет категорию
    private var holdsSound: Bool {
        get { isSoundOn && AVAudioSession.sharedInstance().category == .playAndRecord }
        set { isSoundOn = newValue }
    }
    private var isSoundOn = false
    private var timeoutWork: DispatchWorkItem?
    private var pairs: AnyCancellable?
    private var interruptions: AnyCancellable?
    /// id песен истории, звук для которых ещё не нашли
    private var withoutPair: [String] = []
    private let historyKey = "shazamHistory"
    static let listenSeconds: Double = 15

    private override init() {
        super.init()
        loadHistory()
        pairs = AppleSongPlayback.shared.$resolved.sink { [weak self] in self?.keepPairs($0) }
        // Звонок или будильник забирает звук сам
        interruptions = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .filter { $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.isSoundOn = false }
    }

    var isListening: Bool {
        state == .listening
    }

    // MARK: Управление

    func start() {
        guard state != .listening else { return }
        switch permission {
        case .granted:
            beginListening()
        case .denied:
            state = .failed("Нет доступа к микрофону. Разрешите его: Настройки iPhone → CloudPlayer → Микрофон.")
        case .undetermined:
            AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if granted {
                        self.beginListening()
                    } else {
                        self.state = .failed("Без микрофона Shazam не услышит песню. Разрешите его в настройках iPhone.")
                    }
                }
            }
        @unknown default:
            beginListening()
        }
    }

    func cancel() {
        guard state == .listening else { return }
        stopListening()
        state = .idle
    }

    func reset() {
        if state == .listening {
            stopListening()
        }
        state = .idle
    }

    func removeFromHistory(_ record: ShazamRecord) {
        history.removeAll { $0.id == record.id }
        saveHistory()
    }

    // MARK: Микрофон

    private func beginListening() {
        pauseMusic()
        do {
            try openMicrophone()
            startCountdown()
            state = .listening
            HapticManager.shared.triggerImpact(style: .medium)
        } catch {
            stopListening()
            state = .failed("Не удалось включить микрофон: \(error.localizedDescription)")
        }
    }

    /// Слушать, когда приложения нет на экране: iOS разрешает это нажатию быстрой кнопки, пока видна карточка (`ShazamCard`).
    /// false — не разрешила, и остаётся открыть приложение
    @MainActor
    func startInBackground() async -> Bool {
        guard state != .listening else { return true }
        guard permission == .granted else {
            AppDiagnostics.shared.remember("Shazam: в фоне слушать нельзя, доступ к микрофону не разрешён")
            return false
        }
        // Пока закрывается Пункт управления или другая программа отпускает микрофон, iOS отказывает — пробуем ещё.
        // Но звука, которого этому процессу больше не дадут, ждать нечего (`HiddenLaunch`)
        let isBeside = AVAudioSession.sharedInstance().isOtherAudioPlaying
        let isHopeless = HiddenLaunch.isSpent || HiddenLaunch.wasOnScreen && isBeside
        let story = HiddenLaunch.story + (isBeside ? ", рядом звучит другая программа" : "")
        let deadline = Date().addingTimeInterval(isHopeless ? 0.7 : 2.5)
        state = .listening
        resumesMusic = pauseMusic()
        while true {
            do {
                try openMicrophoneInBackground()
                startCountdown()
                return true
            } catch {
                guard Date() < deadline else {
                    AppDiagnostics.shared.remember("Shazam: iOS не дала слушать в фоне: \(holdsSound ? "микрофон" : "звук") — \(Self.reason(error)); \(story)")
                    stopListening()
                    state = .idle
                    return false
                }
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            // Пока пробовали, нажали «Отмена»
            guard state == .listening else { return true }
        }
    }

    /// Музыку приложения ставим на паузу: Shazam должен слышать то, что играет рядом. true — она играла
    @discardableResult
    private func pauseMusic() -> Bool {
        let player = AudioPlayerManager.shared
        guard player.playbackState == .playing else { return false }
        player.togglePlayPause()
        return true
    }

    /// Приложение на экране
    private func openMicrophone() throws {
        guard rehearsal == nil else { return }
        do {
            try turnOnSound(.playAndRecord, options: Self.besideOthers)
            try startEngine()
        } catch {
            print("Shazam: вместе с другими программами не слушается (\(Self.reason(error))), пробуем без них")
            try turnOnSound(.record, options: [])
            try startEngine()
        }
    }

    /// Приложения на экране нет. Включённый звук между попытками не выключаем: второй раз iOS его может и не включить
    private func openMicrophoneInBackground() throws {
        HiddenLaunch.usedSound = true
        guard rehearsal == nil else { return try refuseForRehearsal() }
        if !holdsSound {
            try turnOnSoundInBackground()
            holdsSound = true
        }
        try startEngine()
    }

    /// Первая же попытка — вместе с другими программами: замолчать их из фона iOS не позволит, а после такого отказа
    /// не даёт этому процессу уже ничего. Но если звук и так у нашего плеера, меняем лишь его вид
    private func turnOnSoundInBackground() throws {
        if AudioPlayerManager.hasSound {
            if (try? turnOnSound(.playAndRecord, options: Self.loud)) != nil { return }
            // На ходу не дала. Кто побывал на экране, тот может включить его и заново
            if HiddenLaunch.wasOnScreen {
                AudioPlayerManager.hasSound = false
                try? AVAudioSession.sharedInstance().setActive(false)
            }
        }
        try turnOnSound(.playAndRecord, options: Self.besideOthers)
    }

    private static let loud: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay]
    /// Другие программы этого же iPhone не замолкают, и песню из ролика в них тоже слышно
    private static let besideOthers = loud.union(.mixWithOthers)

    private func turnOnSound(_ category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) throws {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(category, mode: .default, options: options)
        try audioSession.setActive(true)
    }

    private func startEngine() throws {
        closeMicrophone()
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // С пустым форматом installTap роняет приложение
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Shazam", code: 1, userInfo: [NSLocalizedDescriptionKey: "он сейчас недоступен"])
        }

        let session = SHSession()
        session.delegate = self
        self.session = session
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
            session.matchStreamingBuffer(buffer, at: time)
        }
        engine.prepare()
        try engine.start()
    }

    private func startCountdown() {
        listensUntil = Date().addingTimeInterval(Self.listenSeconds)
        timeoutWork?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.state == .listening else { return }
            self.stopListening()
            self.state = .notFound
        }
        timeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.listenSeconds, execute: timeout)
        if let song = rehearsal {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.handleMatch(song) }
        }
    }

    private func closeMicrophone() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        session?.delegate = nil
        session = nil
    }

    private func stopListening() {
        timeoutWork?.cancel()
        timeoutWork = nil
        closeMicrophone()
        giveSoundBack()
    }

    /// Звук — снова плееру, а если он был не у него — другим программам
    private func giveSoundBack() {
        if AudioPlayerManager.hasSound {
            isSoundOn = false
            AudioPlayerManager.usePlaybackCategory()
        } else if !holdsSound || !HiddenLaunch.isSpent {
            turnOffSound()
        } // Иначе держим, пока видна карточка: на ней есть «Ещё раз», а второй раз iOS звук этому процессу не включит
        guard resumesMusic else { return }
        resumesMusic = false
        // Не дала звук — пауза честнее, чем песня, которая «играет» в тишине
        if AudioPlayerManager.shared.playbackState == .paused, AudioPlayerManager.takeSound() { AudioPlayerManager.shared.togglePlayPause() }
    }

    /// Карточка ушла или приложение открыли — слушать ещё раз отсюда уже не попросят
    func releaseSound() {
        guard holdsSound, state != .listening else { return }
        turnOffSound()
    }

    private func turnOffSound() {
        isSoundOn = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        AudioPlayerManager.usePlaybackCategory()
    }

    /// Ошибки звуковой системы Apple описывает по номеру или по четырём буквам, которые в нём записаны
    private static func reason(_ error: Error) -> String {
        let error = error as NSError
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: error.code >> (24 - 8 * $0)) }
        let letters = bytes.allSatisfy { (32..<127).contains($0) } ? "«\(String(decoding: bytes, as: UTF8.self))» " : ""
        return "\(letters)\(error.domain) \(error.code)"
    }

    // MARK: Проверка в симуляторе

    /// Ни микрофона, ни каталога Shazam в симуляторе нет, поэтому там «находится» песня, которую оставил `ScreenshotTour`.
    /// Всё остальное — как на iPhone
    static let rehearsalKey = "shazamRehearsal"

    var permission: AVAudioSession.RecordPermission {
        rehearsal == nil ? AVAudioSession.sharedInstance().recordPermission : .granted
    }

    /// С аргументом `-shazamRefuses YES` микрофона в фоне нет: так iPhone отвечает приложению, которое уже открывали,
    /// если рядом звучит другая программа. Процессу, который iOS запустит сама, аргумент не достанется
    private func refuseForRehearsal() throws {
        #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "shazamRefuses") { throw NSError(domain: "Проверка", code: 1) }
        #endif
    }

    private var rehearsal: ShazamRecord? {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.data(forKey: Self.rehearsalKey).flatMap { try? JSONDecoder().decode(ShazamRecord.self, from: $0) }
        #else
        return nil
        #endif
    }

    // MARK: Результат

    fileprivate func handleMatch(_ record: ShazamRecord) {
        guard state == .listening else { return }
        stopListening()
        HapticManager.shared.triggerNotification(type: .success)
        state = .result(record)
        addToHistory(record)
        AppleSongPlayback.shared.prepare(record.song)
    }

    fileprivate func handleError(_ error: Error) {
        guard state == .listening else { return }
        stopListening()
        let code = (error as NSError).code
        state = .failed("Shazam сейчас недоступен (код \(code)). Проверьте интернет и попробуйте ещё раз.")
    }

    // MARK: История

    private func addToHistory(_ record: ShazamRecord) {
        history.removeAll { $0.id == record.id }
        history.insert(record, at: 0)
        if history.count > 50 {
            history.removeLast(history.count - 50)
        }
        saveHistory()
        // Звук этой песни мог быть уже известен — из чарта, альбома или прошлого раза
        keepPairs(AppleSongPlayback.shared.resolved)
    }

    /// Экран открыт: у песен истории должны сразу работать ♥ и «Слушать»
    func prepareHistory() {
        let playback = AppleSongPlayback.shared
        for record in history where playback.youTubeID(for: record.song) == nil {
            if let track = record.youTubeTrack {
                playback.preset(track, for: record.song.id)
            }
        }
        let unknown = history.map { $0.song }.filter { playback.youTubeID(for: $0) == nil }
        if !unknown.isEmpty {
            playback.prefetch(unknown)
        }
    }

    /// Записать к песням истории найденный для них звук. Вызывается на каждую новую пару в приложении
    private func keepPairs(_ found: [String: YouTubeTrack]) {
        guard withoutPair.contains(where: { found[$0] != nil }) else { return }
        var updated = history
        for index in updated.indices where updated[index].youTubeID == nil {
            guard let track = found[updated[index].songID] else { continue }
            updated[index].youTubeID = track.id
            updated[index].youTubeDuration = track.duration
        }
        history = updated
        saveHistory()
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let decoded = try? JSONDecoder().decode([ShazamRecord].self, from: data) else { return }
        history = decoded
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }
}

// MARK: - ShazamKit

extension ShazamService: SHSessionDelegate {
    func session(_ session: SHSession, didFind match: SHMatch) {
        guard let item = match.mediaItems.first else { return }
        let title = item.title ?? "Без названия"
        let artist = item.artist ?? ""
        let record = ShazamRecord(
            id: item.shazamID ?? "\(title)|\(artist)",
            title: title,
            artist: artist,
            artworkURLString: item.artworkURL?.absoluteString,
            appleMusicURLString: item.appleMusicURL?.absoluteString,
            youTubeID: nil,
            youTubeDuration: nil,
            foundAt: Date()
        )
        DispatchQueue.main.async { [weak self] in
            self?.handleMatch(record)
        }
    }

    func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        // Без ошибки — просто не узнали этот отрезок: слушаем дальше до таймаута
        guard let error = error else { return }
        DispatchQueue.main.async { [weak self] in
            self?.handleError(error)
        }
    }
}
