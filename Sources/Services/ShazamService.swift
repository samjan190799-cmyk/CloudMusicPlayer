import Foundation
import AVFoundation
import ShazamKit

/// Песня, найденная Shazam (и её версия в YouTube Music, если нашлась)
struct ShazamRecord: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let artworkURLString: String?
    let appleMusicURLString: String?
    var youTubeID: String?
    var youTubeTitle: String?
    var youTubeArtist: String?
    var youTubeDuration: Int?
    let foundAt: Date

    var artworkURL: URL? {
        artworkURLString.flatMap { URL(string: $0) }
    }

    /// Трек YouTube Music для воспроизведения и скачивания (обложка — из Shazam, она квадратная и чёткая)
    var youTubeTrack: YouTubeTrack? {
        guard let id = youTubeID else { return nil }
        return YouTubeTrack(
            id: id,
            title: youTubeTitle ?? title,
            uploader: youTubeArtist ?? artist,
            duration: youTubeDuration ?? 0,
            thumbnailUrl: artworkURLString ?? "https://img.youtube.com/vi/\(id)/hqdefault.jpg"
        )
    }
}

/// Распознавание музыки вокруг через ShazamKit: слушает микрофон до 15 секунд,
/// находит песню в каталоге Shazam, а затем её же — в YouTube Music, чтобы сразу слушать или скачать.
final class ShazamService: NSObject, ObservableObject {
    static let shared = ShazamService()

    enum State: Equatable {
        case idle
        case listening
        /// Shazam узнал песню, ищем её в YouTube Music
        case searching(ShazamRecord)
        case result(ShazamRecord)
        case notFound
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var history: [ShazamRecord] = []

    private let engine = AVAudioEngine()
    private var session: SHSession?
    private var timeoutWork: DispatchWorkItem?
    private let historyKey = "shazamHistory"
    private let listenSeconds: Double = 15

    private override init() {
        super.init()
        loadHistory()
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
        state = .searching(record)

        Task { [weak self] in
            let query = record.artist.isEmpty ? record.title : "\(record.artist) \(record.title)"
            let found = await YouTubeService.shared.searchMusicSongs(query: query)?.tracks.first
            await MainActor.run {
                guard let self = self else { return }
                var updated = record
                if let track = found {
                    updated.youTubeID = track.id
                    updated.youTubeTitle = track.title
                    updated.youTubeArtist = track.uploader
                    updated.youTubeDuration = track.duration
                    YouTubeService.shared.rememberTrack(track)
                }
                // Пока искали, пользователь мог закрыть результат или начать заново
                if case .searching(let current) = self.state, current.id == record.id {
                    self.state = .result(updated)
                }
                self.addToHistory(updated)
            }
        }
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
            youTubeTitle: nil,
            youTubeArtist: nil,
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
