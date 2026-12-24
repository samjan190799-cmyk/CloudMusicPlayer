import Foundation
import Combine
import UIKit
import AVFoundation

/// Источник трека
enum TrackSource: String, Codable {
    case google = "google"
    case yandex = "yandex"
    case youtube = "youtube"
    case device = "device"
    
    var displayName: String {
        switch self {
        case .google: return "Google Drive"
        case .yandex: return "Яндекс Диск"
        case .youtube: return "YouTube"
        case .device: return "Устройство / Файлы"
        }
    }
}

/// Модель локального (офлайн) трека
struct LocalTrack: Identifiable, Codable {
    let id: String
    let title: String
    let source: TrackSource
    var relativePath: String // Путь относительно директории Documents
    let size: Int64
    let addedAt: Date
    var artist: String? = nil
    var duration: Double? = nil
    var localCoverPath: String? = nil
    /// Песня была в избранном ещё до загрузки — с этого дня она в медиатеке
    var likedAt: Date? = nil

    /// Место в списке «Недавние»: загрузка песню не двигает
    var inLibrarySince: Date { likedAt ?? addedAt }
    
    var localURL: URL {
        if relativePath.hasPrefix("ipod-library://") || relativePath.hasPrefix("file://") {
            return URL(string: relativePath) ?? URL(fileURLWithPath: relativePath)
        }
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsDirectory.appendingPathComponent(relativePath)
    }
    
    var localCoverURL: URL? {
        guard let coverPath = localCoverPath else { return nil }
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsDirectory.appendingPathComponent(coverPath)
    }
}


/// Состояние загрузки трека
enum DownloadStatus {
    case notDownloaded
    case downloading(progress: Double)
    case downloaded
    case failed(error: String)
}

/// Модель активной фоновой загрузки
struct ActiveDownload: Identifiable {
    let id: String // trackId
    let title: String
    var artist: String = ""
    let source: TrackSource
    let progress: Double
    /// Ждёт, пока освободится место в очереди
    var isQueued = false
}

/// Счёт текущей пачки загрузок — «скачано 4 из 60». Новая начинается, когда прежняя закончилась вся
struct DownloadBatch {
    private var pending: Set<String> = []
    private(set) var done = 0
    private(set) var failed: Set<String> = []

    var isActive: Bool { !pending.isEmpty }
    var total: Int { pending.count + done + failed.count }

    mutating func add(_ key: String) {
        if pending.isEmpty { self = DownloadBatch() }
        pending.insert(key)
        failed.remove(key) // повтор неудачной
    }

    /// Песня скачана или не вышла. false — её в пачке нет: загрузку отменили
    mutating func finish(_ key: String, success: Bool) -> Bool {
        guard pending.remove(key) != nil else { return false }
        if success { done += 1 } else { failed.insert(key) }
        return true
    }

    /// Загрузку отменили — в счёт она не идёт
    mutating func drop(_ key: String) {
        pending.remove(key)
    }
}

/// Загрузка, не дошедшая до конца
struct UnfinishedDownload<Song: Codable>: Codable {
    let song: Song
    /// nil — песня ещё качалась или ждала очереди
    let reason: String?

    /// Причина для списка «Не скачалось»: у песни, которую прервало закрытие приложения, своей нет
    var shownReason: String { reason ?? "загрузка прервалась" }
}

/// Незаконченные загрузки на диске: приложение могли закрыть посреди скачивания,
/// и без этого списка было бы не понять, каких песен не хватает
final class UnfinishedDownloadsFile<Song: Codable> {
    private let url: URL
    private var saveScheduled = false

    init(name: String) {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
    }

    func load() -> [UnfinishedDownload<Song>] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([UnfinishedDownload<Song>].self, from: data)) ?? []
    }

    /// Одна запись на пачку изменений: «Скачать всё» добавляет десятки песен подряд. Только главный поток
    func scheduleSave(_ items: @escaping () -> [UnfinishedDownload<Song>]) {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.async {
            self.saveScheduled = false
            guard let data = try? JSONEncoder().encode(items()) else { return }
            try? data.write(to: self.url, options: .atomic)
        }
    }
}

/// Менеджер загрузок и управления локальной медиатекой
class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()
    
    @Published var localTracks: [LocalTrack] = []
    @Published var activeDownloads: [String: Double] = [:] // ID трека -> Прогресс (0.0 ... 1.0)
    /// Неудачные загрузки (ID трека -> причина) — кнопка показывает «Повторить»
    @Published var failedDownloads: [String: String] = [:] {
        didSet {
            if oldValue != failedDownloads { saveUnfinished() }
        }
    }
    /// Последнее сообщение об ошибке загрузки для показа пользователю
    @Published var downloadErrorMessage: String? = nil
    /// Всё, что поставили качать, пока очередь не опустела, — для «скачано 4 из 60»
    @Published private(set) var batch = DownloadBatch()

    // Состояние загрузок YouTube (только главный поток)
    /// Сколько песен качаем сразу. Ссылка на звук — секунды работы процессора (замер: 5,7 с одна и 8,4 с
    /// вместе с фоновой), а ждём её не дольше 20 с: десятки извлечений разом в это время не уложились бы
    private static let parallelDownloads = 3
    private var queuedIDs: [String] = []                      // ждут, пока освободится место
    private var runs: [String: Int] = [:]                     // идут сейчас: id → номер запуска
    private var lastRun = 0
    /// Начатые и ещё не сохранённые загрузки (в том числе неудачные — для «Повторить»); копия лежит на диске
    private var youTubeDownloadMeta: [String: YouTubeTrack] = [:] {
        didSet {
            if Set(oldValue.keys) != Set(youTubeDownloadMeta.keys) { saveUnfinished() }
        }
    }
    private var youTubeRetried: Set<String> = []              // уже был автоповтор после ошибки сервера
    private var rangedTasks: [String: Task<Void, Never>] = [:] // загрузки кусками (ссылки резервного клиента)
    
    private let libraryFileName = "Library.json"
    private let unfinishedFile = UnfinishedDownloadsFile<YouTubeTrack>(name: "UnfinishedDownloads.json")
    private let offlineFolder = "OfflineMusic"
    private let coversFolder = "OfflineCovers"
    
    private var downloadTasks: [String: URLSessionDownloadTask] = [:]
    private var urlSession: URLSession!
    
    override init() {
        super.init()
        self.urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        createOfflineDirectory()
        createCoversDirectory()
        loadLibrary()
        restoreUnfinished()
    }

    /// Загрузки, которые прервало закрытие приложения, показываем неудачными — их можно повторить
    private func restoreUnfinished() {
        let unfinished = unfinishedFile.load()
        guard !unfinished.isEmpty else { return }
        // После loadLibrary(): список скачанного к этому моменту уже на месте
        DispatchQueue.main.async {
            for item in unfinished where self.youTubeDownloadMeta[item.song.id] == nil && !self.isDownloaded(trackId: item.song.id) {
                self.youTubeDownloadMeta[item.song.id] = item.song
                self.failedDownloads[item.song.id] = item.shownReason
            }
        }
    }

    private func saveUnfinished() {
        unfinishedFile.scheduleSave {
            self.youTubeDownloadMeta.values.map { UnfinishedDownload(song: $0, reason: self.failedDownloads[$0.id]) }
        }
    }
    
    /// Список активных загрузок в удобном для UI формате: сначала идущие, за ними очередь по порядку
    var activeDownloadsList: [ActiveDownload] {
        var list: [ActiveDownload] = []
        let places = Dictionary(zip(queuedIDs, queuedIDs.indices), uniquingKeysWith: min)
        for (trackId, progress) in activeDownloads {
            if let task = downloadTasks[trackId],
               let taskDescription = task.taskDescription {
                let components = taskDescription.components(separatedBy: ":::")
                if components.count >= 3 {
                    let title = String(components[1])
                    let sourceRaw = String(components[2])
                    let source = TrackSource(rawValue: sourceRaw) ?? .youtube
                    list.append(ActiveDownload(id: trackId, title: title, source: source, progress: progress))
                }
            } else {
                let track = youTubeDownloadMeta[trackId]
                list.append(ActiveDownload(id: trackId, title: track?.title ?? "Загрузка...", artist: track?.uploader ?? "",
                                           source: .youtube, progress: progress, isQueued: places[trackId] != nil))
            }
        }
        // Идущие — по названию, чтобы строки не прыгали
        return list.sorted {
            let left = places[$0.id] ?? -1, right = places[$1.id] ?? -1
            return left == right ? $0.title < $1.title : left < right
        }
    }

    /// Доля готового в текущей пачке: законченные песни и проценты тех, что качаются
    var batchProgress: Double {
        guard batch.total > 0 else { return 0 }
        let finished = Double(batch.done + batch.failed.count) + activeDownloads.values.reduce(0, +)
        return min(finished / Double(batch.total), 1)
    }

    /// Неудачные загрузки: остаются в «Скачанном», пока их не повторят или не уберут
    var failedDownloadsList: [UnfinishedDownload<YouTubeTrack>] {
        youTubeDownloadMeta.values
            .filter { failedDownloads[$0.id] != nil }
            .sorted { $0.title < $1.title }
            .map { UnfinishedDownload(song: $0, reason: failedDownloads[$0.id]) }
    }

    /// Повторить неудачную загрузку
    func retryDownload(trackId: String) {
        guard let track = youTubeDownloadMeta[trackId] else { return }
        downloadYouTubeTrack(track)
    }

    /// Убрать песню из списка «Не скачалось»
    func dismissFailedDownload(trackId: String) {
        failedDownloads.removeValue(forKey: trackId)
        youTubeDownloadMeta.removeValue(forKey: trackId)
    }

    /// Отмена активной загрузки по ID трека
    func cancelDownload(trackId: String) {
        cancelDownloads([trackId])
    }

    /// Отмена нескольких загрузок. Все вместе, а не по одной: иначе на место каждой отменённой
    /// успевала бы начаться следующая из очереди
    func cancelDownloads(_ trackIds: [String]) {
        DispatchQueue.main.async {
            for trackId in trackIds {
                self.stopRun(trackId)
                self.downloadTasks.removeValue(forKey: trackId)?.cancel()
                self.activeDownloads.removeValue(forKey: trackId)
                self.youTubeDownloadMeta.removeValue(forKey: trackId)
                self.batch.drop(trackId)
            }
            self.startQueuedDownloads()
        }
    }

    /// Отмечает загрузку неудачной и сообщает пользователю
    private func markFailed(trackId: String, title: String, reason: String) {
        DispatchQueue.main.async {
            self.activeDownloads.removeValue(forKey: trackId)
            self.downloadTasks.removeValue(forKey: trackId)
            self.failedDownloads[trackId] = reason
            self.stopRun(trackId)
            self.startQueuedDownloads()
            self.finishInBatch(trackId, failure: "Не удалось скачать «\(title)»: \(reason)")
        }
    }

    // MARK: Пачка загрузок (только главный поток)

    /// Песни, которые качать ещё рано: очередь Apple Music сначала ищет их пару на YouTube.
    /// В счёт пачки они входят сразу, под своими ключами
    func addToBatch(_ keys: [String]) {
        keys.forEach { batch.add($0) }
    }

    func dropFromBatch(_ key: String) {
        batch.drop(key)
    }

    /// Песня пачки закончилась; `failure` — что пошло не так. О единственной песне говорим сразу,
    /// о пачке — один раз в конце: иначе каждая неудачная из шестидесяти показала бы своё сообщение
    func finishInBatch(_ key: String, failure: String? = nil) {
        guard batch.finish(key, success: failure == nil) else { return }
        if batch.total == 1 {
            if let failure = failure { downloadErrorMessage = failure }
        } else if !batch.isActive {
            if batch.failed.isEmpty {
                AppRouter.shared.showToast("Скачано: \(Formatters.tracks(batch.done))", icon: "checkmark.circle.fill")
            } else {
                downloadErrorMessage = "Скачано \(batch.done) из \(batch.total). Что не вышло и почему — Медиатека → Скачанное"
            }
        }
    }
    
    /// Создание папки для офлайн музыки
    private func createOfflineDirectory() {
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentsURL.appendingPathComponent(offlineFolder)
        if !FileManager.default.fileExists(atPath: folderURL.path) {
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }
    }
    
    /// Создание папки для обложек офлайн
    private func createCoversDirectory() {
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentsURL.appendingPathComponent(coversFolder)
        if !FileManager.default.fileExists(atPath: folderURL.path) {
            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }
    }
    
    /// Фоновое скачивание изображения обложки
    func downloadCover(from urlString: String, filename: String, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(nil)
            return
        }
        
        let task = URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            guard let self = self, let data = data, error == nil else {
                completion(nil)
                return
            }
            
            let safeFilename = "\(filename.uuidCompatible).jpg"
            let relativePath = "\(self.coversFolder)/\(safeFilename)"
            let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let fileURL = documentsURL.appendingPathComponent(relativePath)
            
            do {
                try data.write(to: fileURL)
                completion(relativePath)
            } catch {
                print("Ошибка при записи обложки: \(error)")
                completion(nil)
            }
        }
        task.resume()
    }
    
    /// Путь к файлу базы данных Library.json
    private var libraryURL: URL {
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsURL.appendingPathComponent(libraryFileName)
    }
    
    /// Загрузка базы данных библиотеки
    func loadLibrary() {
        guard FileManager.default.fileExists(atPath: libraryURL.path) else {
            DispatchQueue.main.async {
                self.localTracks = []
            }
            return
        }
        
        do {
            let data = try Data(contentsOf: libraryURL)
            var tracks = try JSONDecoder().decode([LocalTrack].self, from: data)
            let migrated = fixMisnamedAudioFiles(in: &tracks)
            DispatchQueue.main.async {
                self.localTracks = tracks
                if migrated { self.saveLibrary() }
            }
        } catch {
            print("Ошибка загрузки медиатеки: \(error)")
            DispatchQueue.main.async {
                self.localTracks = []
            }
        }
    }
    
    /// Ранее YouTube-треки (M4A/AAC) сохранялись с расширением .mp3, из-за чего AVPlayer не мог их открыть.
    /// Переименовываем такие файлы по реальной сигнатуре содержимого.
    private func fixMisnamedAudioFiles(in tracks: inout [LocalTrack]) -> Bool {
        let fileManager = FileManager.default
        let documentsDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var changed = false
        
        for index in tracks.indices {
            let path = tracks[index].relativePath
            guard path.hasPrefix(offlineFolder + "/"), path.lowercased().hasSuffix(".mp3") else { continue }
            let oldURL = documentsDirectory.appendingPathComponent(path)
            guard fileManager.fileExists(atPath: oldURL.path) else { continue }
            
            let realExtension = AudioFileSniffer.fileExtension(for: oldURL)
            guard realExtension != "mp3" else { continue }
            
            let newPath = (path as NSString).deletingPathExtension + "." + realExtension
            let newURL = documentsDirectory.appendingPathComponent(newPath)
            do {
                if fileManager.fileExists(atPath: newURL.path) {
                    try fileManager.removeItem(at: newURL)
                }
                try fileManager.moveItem(at: oldURL, to: newURL)
                tracks[index].relativePath = newPath
                changed = true
                print("DownloadManager: 🔧 Исправлено расширение файла: \(path) → \(newPath)")
            } catch {
                print("DownloadManager: не удалось переименовать \(path): \(error)")
            }
        }
        return changed
    }
    
    /// Сохранение базы данных библиотеки
    private func saveLibrary() {
        do {
            let data = try JSONEncoder().encode(localTracks)
            try data.write(to: libraryURL)
        } catch {
            print("Ошибка сохранения медиатеки: \(error)")
        }
    }
    
    /// Проверка, скачан ли трек
    func isDownloaded(trackId: String) -> Bool {
        return localTracks.contains(where: { $0.id == trackId })
    }
    
    /// Получение статуса загрузки трека
    func getDownloadStatus(for trackId: String) -> DownloadStatus {
        if isDownloaded(trackId: trackId) {
            return .downloaded
        }
        if let progress = activeDownloads[trackId] {
            return .downloading(progress: progress)
        }
        if let reason = failedDownloads[trackId] {
            return .failed(error: reason)
        }
        return .notDownloaded
    }
    
    /// Запуск загрузки трека с YouTube: песня встаёт в очередь
    func downloadYouTubeTrack(_ track: YouTubeTrack) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.downloadYouTubeTrack(track) }
            return
        }
        let trackId = track.id
        guard activeDownloads[trackId] == nil, !isDownloaded(trackId: trackId) else { return }

        // Индикатор появляется сразу, даже если до песни ещё не дошла очередь
        batch.add(trackId)
        activeDownloads[trackId] = 0.0
        failedDownloads.removeValue(forKey: trackId)
        youTubeDownloadMeta[trackId] = track
        youTubeRetried.remove(trackId)
        queuedIDs.append(trackId)
        startQueuedDownloads()
    }

    private func startQueuedDownloads() {
        while runs.count < Self.parallelDownloads, !queuedIDs.isEmpty {
            guard let track = youTubeDownloadMeta[queuedIDs.removeFirst()] else { continue }
            beginYouTubeDownload(track)
        }
    }

    /// Песня больше не стоит в очереди и не занимает в ней место
    private func stopRun(_ trackId: String) {
        queuedIDs.removeAll { $0 == trackId }
        runs.removeValue(forKey: trackId)
        rangedTasks.removeValue(forKey: trackId)?.cancel()
    }

    /// Ищет ссылку на звук и качает. Повторный вызов для той же песни — новая попытка на том же месте.
    /// Вызывается только на главном потоке
    private func beginYouTubeDownload(_ track: YouTubeTrack) {
        let trackId = track.id
        // Номер отличает ответ этого запуска от ответов прежних, уже отменённых
        lastRun += 1
        let run = lastRun
        runs[trackId] = run

        // Название и длительность помогут найти другую загрузку песни, если ролик недоступен
        YouTubeService.shared.rememberTrack(track)

        YouTubeService.shared.getAudioURL(for: trackId, urgent: true) { [weak self] audioUrl in
            guard let self = self else { return }
            DispatchQueue.main.async {
                // Пользователь отменил загрузку, пока извлекалась ссылка
                guard self.runs[trackId] == run else { return }

                guard let audioUrl = audioUrl else {
                    print("DownloadManager: ❌ YouTube не отдал ссылку для \(trackId)")
                    let explanation = YouTubeService.shared.userFacingFailureMessage(for: trackId)
                    self.markFailed(trackId: trackId, title: track.title, reason: explanation.lowercasedFirstLetter)
                    return
                }

                // YouTube всегда качаем кусками (Range): googlevideo режет скорость и обрывает
                // запрос на весь файл, а у длинных треков (миксы, аудиокниги) файл большой.
                // Куски идут без подмены заголовков — ссылка подписана под клиент YouTubeKit.
                self.startRangedDownload(track: track, url: audioUrl, run: run)
            }
        }
    }
    
    /// Скачивание Range-запросами по 1 МБ (вызывается на главном потоке)
    private func startRangedDownload(track: YouTubeTrack, url: URL, run: Int) {
        let trackId = track.id
        activeDownloads[trackId] = 0.01

        let partial = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(trackId.uuidCompatible)-\(run).part")

        rangedTasks[trackId] = Task { [weak self] in
            let success = await RangedDownloader.download(from: url, to: partial) { progress in
                DispatchQueue.main.async {
                    guard let self = self, self.runs[trackId] == run else { return }
                    self.activeDownloads[trackId] = max(progress, 0.01)
                }
            }
            await MainActor.run {
                guard let self = self else { return }
                // Запуск уже не тот — загрузку отменил пользователь
                guard self.runs[trackId] == run else {
                    try? FileManager.default.removeItem(at: partial)
                    return
                }
                self.rangedTasks.removeValue(forKey: trackId)
                guard success else {
                    try? FileManager.default.removeItem(at: partial)
                    YouTubeService.shared.invalidateStreamCache(for: trackId)
                    // Ссылка могла устареть посреди долгой загрузки — один раз пробуем со свежей
                    if self.youTubeRetried.insert(trackId).inserted {
                        print("DownloadManager: 🔄 Повторная загрузка \(trackId) со свежей ссылкой")
                        self.activeDownloads[trackId] = 0.0
                        self.beginYouTubeDownload(track)
                    } else {
                        self.markFailed(trackId: trackId, title: track.title, reason: "YouTube прервал загрузку")
                    }
                    return
                }
                // Файл на месте: пока подбирается обложка, следующая песня уже может качаться
                self.stopRun(trackId)
                self.startQueuedDownloads()
                self.saveDownloadedFile(
                    at: partial,
                    trackId: trackId,
                    title: track.title,
                    source: .youtube,
                    size: 0,
                    artist: track.uploader,
                    duration: Double(track.duration),
                    thumbnailUrl: track.thumbnailUrl
                )
            }
        }
    }

    /// Внутренний метод запуска задачи скачивания
    private func startDownload(
        trackId: String,
        title: String,
        source: TrackSource,
        request: URLRequest,
        size: Int64,
        artist: String? = nil,
        duration: Double? = nil,
        thumbnailUrl: String? = nil
    ) {
        DispatchQueue.main.async {
            self.activeDownloads[trackId] = 0.0
        }
        
        let task = urlSession.downloadTask(with: request)
        
        let artistStr = artist ?? ""
        let durationStr = duration != nil ? String(duration!) : "0"
        let thumbnailStr = thumbnailUrl ?? ""
        
        // Добавляем метаданные в описание задачи
        task.taskDescription = "\(trackId):::\(title):::\(source.rawValue):::\(size):::\(artistStr):::\(durationStr):::\(thumbnailStr)"
        downloadTasks[trackId] = task
        task.resume()
    }
    
    /// Удаление локального файла трека и его записи из медиатеки
    func deleteTrack(trackId: String) {
        guard let index = localTracks.firstIndex(where: { $0.id == trackId }) else { return }
        let track = localTracks[index]
        
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: track.localURL.path) {
            try? fileManager.removeItem(at: track.localURL)
        }
        
        localTracks.remove(at: index)
        saveLibrary()
    }
}

// Реализация URLSessionDelegate для отслеживания прогресса и завершения загрузки
extension DownloadManager: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let taskDescription = downloadTask.taskDescription else { return }
        let components = taskDescription.components(separatedBy: ":::")
        guard components.count >= 4 else { return }
        let trackId = components[0]
        
        let expectedBytes = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : (Int64(components[3]) ?? 1)
        let progress = Double(totalBytesWritten) / Double(expectedBytes)
        
        DispatchQueue.main.async {
            self.activeDownloads[trackId] = min(max(progress, 0.0), 1.0)
        }
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let taskDescription = downloadTask.taskDescription else { return }
        let components = taskDescription.components(separatedBy: ":::")
        guard components.count >= 4 else { return }
        
        let trackId = String(components[0])
        let title = String(components[1])
        let sourceRaw = String(components[2])
        let size = Int64(components[3]) ?? 0
        let source = TrackSource(rawValue: sourceRaw) ?? .google
        
        // Считываем опциональные параметры
        let artist: String? = components.count >= 5 && !components[4].isEmpty ? String(components[4]) : nil
        let duration: Double? = components.count >= 6 && !components[5].isEmpty ? Double(components[5]) : nil
        let thumbnailUrl: String? = components.count >= 7 && !components[6].isEmpty ? String(components[6]) : nil
        
        // Сервер вернул ошибку (например, 403 от googlevideo) — не сохраняем HTML/JSON как трек
        guard AudioFileSniffer.isSuccessfulDownload(downloadTask) else {
            print("DownloadManager: ❌ Сервер вернул ошибку при скачивании \(trackId)")
            if source == .youtube {
                YouTubeService.shared.invalidateStreamCache(for: trackId)
            }
            DispatchQueue.main.async {
                self.downloadTasks.removeValue(forKey: trackId)
                // Ссылка YouTube могла устареть — один раз пробуем заново со свежей
                if source == .youtube,
                   let meta = self.youTubeDownloadMeta[trackId],
                   !self.youTubeRetried.contains(trackId) {
                    self.youTubeRetried.insert(trackId)
                    print("DownloadManager: 🔄 Повторная загрузка \(trackId) со свежей ссылкой")
                    self.beginYouTubeDownload(meta)
                } else {
                    self.markFailed(trackId: trackId, title: title, reason: "сервер отклонил запрос")
                }
            }
            return
        }
        
        saveDownloadedFile(
            at: location,
            trackId: trackId,
            title: title,
            source: source,
            size: size,
            artist: artist,
            duration: duration,
            thumbnailUrl: thumbnailUrl
        )
    }

    /// Переносит скачанный файл в медиатеку, подбирает обложку и метаданные.
    /// Вызывается синхронно: `location` удаляется системой после возврата из делегата.
    private func saveDownloadedFile(
        at location: URL,
        trackId: String,
        title: String,
        source: TrackSource,
        size: Int64,
        artist: String?,
        duration: Double?,
        thumbnailUrl: String?
    ) {
        // Генерируем уникальное локальное имя файла; расширение — по реальному содержимому (YouTube отдаёт M4A)
        let fileExtension = AudioFileSniffer.fileExtension(for: location)
        let safeFileName = "\(trackId.uuidCompatible).\(fileExtension)"
        let relativeFilePath = "\(offlineFolder)/\(safeFileName)"
        
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destinationURL = documentsDirectory.appendingPathComponent(relativeFilePath)
        
        // Если файл уже существует, удаляем его перед копированием
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: destinationURL)
        }
        
        do {
            try fileManager.moveItem(at: location, to: destinationURL)
            
            // Вычисляем реальный размер файла на диске после успешного скачивания
            var fileSize: Int64 = size
            if let attributes = try? fileManager.attributesOfItem(atPath: destinationURL.path),
               let sizeValue = attributes[.size] as? Int64 {
                fileSize = sizeValue
            }
            
            // Замыкание для записи в библиотеку
            let saveTrack = { (finalTitle: String, finalArtist: String?, finalDuration: Double?, finalCoverPath: String?) in
                let newTrack = LocalTrack(
                    id: trackId,
                    title: finalTitle,
                    source: source,
                    relativePath: relativeFilePath,
                    size: fileSize,
                    addedAt: Date(),
                    artist: finalArtist,
                    duration: finalDuration,
                    localCoverPath: finalCoverPath
                )
                
                DispatchQueue.main.async {
                    var saved = newTrack
                    saved.likedAt = PlaylistManager.shared.favoriteDates[trackId]
                    // Пока подбиралась обложка, загрузку могли отменить и начать заново: песня уже есть, вторая не нужна
                    self.stopRun(trackId)
                    self.localTracks.removeAll { $0.id == trackId }
                    self.localTracks.append(saved)
                    self.saveLibrary()
                    self.activeDownloads.removeValue(forKey: trackId)
                    self.downloadTasks.removeValue(forKey: trackId)
                    self.failedDownloads.removeValue(forKey: trackId)
                    self.youTubeDownloadMeta.removeValue(forKey: trackId)
                    self.youTubeRetried.remove(trackId)
                    self.startQueuedDownloads()
                    self.finishInBatch(trackId)
                }
            }
            
            // Вспомогательная функция для продолжения сохранения
            func proceedSaving(finalTitle: String, finalArtist: String?, finalDuration: Double?, finalCoverPath: String?) {
                // YouTube — только звук: название, исполнитель и обложка из Apple Music, если песня нашлась
                if source == .youtube && AppleMusicCatalog.isActive {
                    Task {
                        let display = TrackText.display(title: finalTitle, artist: finalArtist)
                        let apple = await AppleMusicCatalog.shared.song(title: display.title, artist: display.artist)
                        let title = apple?.title ?? finalTitle
                        let artist = apple?.artist ?? finalArtist
                        if let appleCover = apple?.artworkURL(size: 1000)?.absoluteString {
                            self.downloadCover(from: appleCover, filename: trackId) { coverPath in
                                saveTrack(title, artist, finalDuration, coverPath ?? finalCoverPath)
                            }
                        } else if let coverPath = finalCoverPath {
                            saveTrack(title, artist, finalDuration, coverPath)
                        } else if let thumbUrl = thumbnailUrl {
                            self.downloadCover(from: thumbUrl, filename: trackId) { coverPath in
                                saveTrack(title, artist, finalDuration, coverPath)
                            }
                        } else {
                            saveTrack(title, artist, finalDuration, nil)
                        }
                    }
                    return
                }
                if let coverPath = finalCoverPath {
                    // Используем извлеченный кадр
                    saveTrack(finalTitle, finalArtist, finalDuration, coverPath)
                } else if source == .youtube {
                    if let thumbUrl = thumbnailUrl {
                        self.downloadCover(from: thumbUrl, filename: trackId) { coverPath in
                            saveTrack(finalTitle, finalArtist, finalDuration, coverPath)
                        }
                    } else {
                        saveTrack(finalTitle, finalArtist, finalDuration, nil)
                    }
                } else {
                    // Скачано из облака (Google/Yandex) - ищем на YouTube
                    let searchQuery = finalTitle.sanitizedForSearch
                    YouTubeService.shared.findMetadata(for: searchQuery) { ytTrack in
                        if let ytTrack = ytTrack {
                            self.downloadCover(from: ytTrack.thumbnailUrl, filename: trackId) { coverPath in
                                saveTrack(finalTitle, ytTrack.uploader, Double(ytTrack.duration), coverPath)
                            }
                        } else {
                            saveTrack(finalTitle, nil, nil, nil)
                        }
                    }
                }
            }
            
            // Проверяем настройки ИИ
            let providerRaw = UserDefaults.standard.string(forKey: "selectedAIProvider") ?? AIProvider.gemini.rawValue
            let provider = AIProvider(rawValue: providerRaw) ?? .gemini
            let activeApiKey: String
            switch provider {
            case .gemini: activeApiKey = UserDefaults.standard.string(forKey: "geminiApiKey") ?? ""
            case .chatgpt: activeApiKey = UserDefaults.standard.string(forKey: "openaiApiKey") ?? ""
            case .claude: activeApiKey = UserDefaults.standard.string(forKey: "anthropicApiKey") ?? ""
            }
            
            let isAIEnabled = !activeApiKey.isEmpty
            
            if isAIEnabled && source == .youtube {
                print("ИИ: очистка метаданных для видео '\(title)'...")
                AIService.shared.cleanMetadata(rawTitle: title) { aiTitle, aiArtist in
                    let finalTitle = aiTitle ?? title
                    let finalArtist = aiArtist ?? artist
                    print("ИИ: очищенные метаданные -> Title: '\(finalTitle)', Artist: '\(finalArtist ?? "")'")
                    
                    print("ИИ: получение видеопотока для захвата кадра...")
                    YouTubeService.shared.getVideoURL(for: trackId) { videoURL in
                        if let videoURL = videoURL {
                            self.extractFrame(from: videoURL, filename: trackId) { coverPath in
                                proceedSaving(finalTitle: finalTitle, finalArtist: finalArtist, finalDuration: duration, finalCoverPath: coverPath)
                            }
                        } else {
                            proceedSaving(finalTitle: finalTitle, finalArtist: finalArtist, finalDuration: duration, finalCoverPath: nil)
                        }
                    }
                }
            } else {
                proceedSaving(finalTitle: title, finalArtist: artist, finalDuration: duration, finalCoverPath: nil)
            }
            
        } catch {
            print("Ошибка при сохранении скачанного файла: \(error)")
            markFailed(trackId: trackId, title: title, reason: "не удалось сохранить файл — проверьте свободное место")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
             print("Ошибка загрузки: \(error.localizedDescription)")
             guard let taskDescription = task.taskDescription else { return }
             let components = taskDescription.components(separatedBy: ":::")
             guard components.count >= 1 else { return }
             let trackId = components[0]
             let title = components.count >= 2 ? components[1] : "трек"
             
             if (error as NSError).code == NSURLErrorCancelled {
                 DispatchQueue.main.async {
                     self.activeDownloads.removeValue(forKey: trackId)
                     self.downloadTasks.removeValue(forKey: trackId)
                 }
             } else {
                 markFailed(trackId: trackId, title: title, reason: "проверьте подключение к интернету")
             }
        }
    }
    
    /// Извлечение кадра из видеопотока на 15-й секунде, кадрирование и сжатие в 800x800
    func extractFrame(from videoURL: URL, filename: String, completion: @escaping (String?) -> Void) {
        let asset = AVAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        
        let time = CMTime(seconds: 15.0, preferredTimescale: 600)
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self] _, cgImage, _, _, error in
            guard let self = self else {
                completion(nil)
                return
            }
            if let cgImage = cgImage {
                let rawImage = UIImage(cgImage: cgImage)
                // Сжимаем кадр до 800x800 (квадрат высокого разрешения)
                let resizedImage = rawImage.resized(to: CGSize(width: 800, height: 800)) ?? rawImage
                
                if let data = resizedImage.jpegData(compressionQuality: 0.85) {
                    let fileManager = FileManager.default
                    guard let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
                        completion(nil)
                        return
                    }
                    let relativePath = "\(self.coversFolder)/\(filename.uuidCompatible).jpg"
                    let fileURL = documentsURL.appendingPathComponent(relativePath)
                    
                    // Убедимся, что директория существует
                    let coversDir = documentsURL.appendingPathComponent(self.coversFolder, isDirectory: true)
                    try? fileManager.createDirectory(at: coversDir, withIntermediateDirectories: true)
                    
                    do {
                        try data.write(to: fileURL)
                        print("Кадр успешно извлечен, сжат в 800x800 и сохранен: \(relativePath)")
                        completion(relativePath)
                    } catch {
                        print("Ошибка сохранения кадра на диск: \(error)")
                        completion(nil)
                    }
                } else {
                    completion(nil)
                }
            } else {
                print("Ошибка извлечения кадра из видеопотока: \(error?.localizedDescription ?? "unknown error")")
                completion(nil)
            }
        }
    }
}

// Вспомогательное расширение для получения безопасного имени файла
extension String {
    /// «YouTube не ответил» остаётся как есть, «Сервер…» → «сервер…» (для вставки в середину фразы)
    var lowercasedFirstLetter: String {
        guard let first = first, first.isUppercase, !hasPrefix("YouTube") else { return self }
        return first.lowercased() + dropFirst()
    }

    /// «сервер…» → «Сервер…» (причина отдельной строкой)
    var uppercasedFirstLetter: String {
        return prefix(1).uppercased() + dropFirst()
    }

    var uuidCompatible: String {
        return self.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }
    
    var sanitizedForSearch: String {
        var clean = self
        let extensions = [".mp3", ".wav", ".m4a", ".flac", ".aac", ".ogg", ".wma"]
        for ext in extensions {
            if clean.lowercased().hasSuffix(ext) {
                clean = String(clean.dropLast(ext.count))
            }
        }
        return clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// Расширение для быстрого изменения размера изображений обложек
extension UIImage {
    func resized(to size: CGSize) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, false, 0.0)
        defer { UIGraphicsEndImageContext() }
        self.draw(in: CGRect(origin: .zero, size: size))
        return UIGraphicsGetImageFromCurrentImageContext()
    }
}

// MARK: - Конвертация LocalTrack -> PlaylistTrack & PlayerTrack
extension LocalTrack {
    func toPlaylistTrack(customSourceName: String? = nil) -> PlaylistTrack {
        PlaylistTrack(
            id: id,
            title: title,
            artist: artist ?? source.displayName,
            sourceName: customSourceName ?? source.displayName,
            localRelativePath: relativePath,
            remoteURLString: nil,
            googleFileId: nil,
            localCoverPath: localCoverPath,
            duration: duration
        )
    }
    
    func toPlayerTrack(customSourceName: String? = nil) -> PlayerTrack {
        PlayerTrack(
            id: id,
            title: title,
            artist: artist ?? source.displayName,
            sourceName: customSourceName ?? source.displayName,
            localURL: localURL,
            remoteURL: nil,
            googleFileId: nil,
            localCoverURL: localCoverURL,
            duration: duration
        )
    }
}
