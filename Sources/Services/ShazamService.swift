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
/// Звук для неё сразу же ищет `AppleSongPlayback`.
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

    private let engine = AVAudioEngine()
    private var session: SHSession?
    private var timeoutWork: DispatchWorkItem?
    private var pairs: AnyCancellable?
    /// id песен истории, звук для которых ещё не нашли
    private var withoutPair: [String] = []
    private let historyKey = "shazamHistory"
    private let listenSeconds: Double = 15

    private override init() {
        super.init()
        loadHistory()
        pairs = AppleSongPlayback.shared.$resolved.sink { [weak self] in self?.keepPairs($0) }
    }

    var isListening: Bool {
        state == .listening
    }

    // MARK: Управление

    func start() {
        guard state != .listening else { return }
        let audioSession = AVAudioSession.sharedInstance()
        switch audioSession.recordPermission {
        case .granted:
            beginListening()
        case .denied:
            state = .failed("Нет доступа к микрофону. Разрешите его: Настройки iPhone → CloudPlayer → Микрофон.")
        case .undetermined:
            audioSession.requestRecordPermission { [weak self] granted in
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
        // Музыку приложения ставим на паузу: Shazam должен слышать то, что играет рядом
        let player = AudioPlayerManager.shared
        if player.playbackState == .playing {
            player.togglePlayPause()
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .default, options: [])
            try audioSession.setActive(true)

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                restorePlaybackSession()
                state = .failed("Микрофон недоступен.")
                return
            }

            let session = SHSession()
            session.delegate = self
            self.session = session

            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
                session.matchStreamingBuffer(buffer, at: time)
            }
            engine.prepare()
            try engine.start()

            state = .listening
            HapticManager.shared.triggerImpact(style: .medium)

            let timeout = DispatchWorkItem { [weak self] in
                guard let self = self, self.state == .listening else { return }
                self.stopListening()
                self.state = .notFound
            }
            timeoutWork = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + listenSeconds, execute: timeout)
        } catch {
            stopListening()
            state = .failed("Не удалось включить микрофон: \(error.localizedDescription)")
        }
    }

    private func stopListening() {
        timeoutWork?.cancel()
        timeoutWork = nil
        if engine.isRunning {
            engine.stop()
        }
        engine.inputNode.removeTap(onBus: 0)
        session?.delegate = nil
        session = nil
        restorePlaybackSession()
    }

    /// Возвращаем аудиосессию плеера (воспроизведение в фоне, AirPlay, Bluetooth)
    private func restorePlaybackSession() {
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [.allowAirPlay, .allowBluetooth])
        try? audioSession.setActive(true)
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
