import Foundation
import AVFoundation
import MediaToolbox
import YouTubeKit

// Смоук-тест YouTube-части CloudMusicPlayer на реальной сети.
// Прогоняет НАСТОЯЩИЙ YouTubeService приложения: поиск, пагинацию, чарты, извлечение аудиопотока
// через YouTubeKit, скачивание фрагмента без подмены заголовков и открытие потока в AVFoundation.
//
// Использование: ./run.sh [videoId ...]   — дополнительные видео для проверки потока

// MARK: - Мини-фреймворк отчёта

var failures: [String] = []
var warnings: [String] = []
var reportLines: [String] = []

@MainActor
func check(_ condition: Bool, _ name: String, _ detail: String = "") {
    let line = condition ? "✅ \(name)" : "❌ \(name)\(detail.isEmpty ? "" : " — \(detail)")"
    print(line)
    reportLines.append(line)
    if !condition { failures.append(name) }
}

@MainActor
func warn(_ message: String) {
    let line = "⚠️ \(message)"
    print(line)
    reportLines.append(line)
    warnings.append(message)
}

@MainActor
func section(_ title: String) {
    print("\n=== \(title) ===")
    reportLines.append("\n**\(title)**\n")
}

@MainActor
func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return condition()
}

func audioURL(for videoId: String) async -> URL? {
    await withCheckedContinuation { continuation in
        YouTubeService.shared.getAudioURL(for: videoId) { continuation.resume(returning: $0) }
    }
}

let service = YouTubeService.shared
// Сервис сам начал готовить программу плеера YouTube — ждём её и меряем, сколько занимает первый раз
let programStarted = Date()
await YouTubeLinks.shared.warmUp()
let programSeconds = Date().timeIntervalSince(programStarted)

// MARK: - Помощники для проверки больших файлов

/// Считает байты, которые сервер отдал одним запросом (как это делает загрузка файла целиком)
final class ThroughputProbe: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var bytes = 0
    private var httpStatus = -1

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock(); httpStatus = (response as? HTTPURLResponse)?.statusCode ?? -1; lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); bytes += data.count; lock.unlock()
    }

    var snapshot: (bytes: Int, status: Int) {
        lock.lock(); defer { lock.unlock() }
        return (bytes, httpStatus)
    }
}

/// Скорость запроса файла целиком (без Range) за `seconds` секунд, КБ/с
func measureSingleRequest(_ url: URL, seconds: Double) async -> (kbps: Int, status: Int, bytes: Int) {
    let probe = ThroughputProbe()
    let session = URLSession(configuration: .ephemeral, delegate: probe, delegateQueue: nil)
    let task = session.dataTask(with: URLRequest(url: url))
    task.resume()
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    task.cancel()
    session.invalidateAndCancel()
    let result = probe.snapshot
    return (Int(Double(result.bytes) / 1024 / seconds), result.status, result.bytes)
}

/// Один Range-запрос: статус, полный размер файла из Content-Range и число полученных байт
func rangeProbe(_ url: URL, offset: Int64, length: Int64) async -> (status: Int, total: Int64?, bytes: Int) {
    var request = URLRequest(url: url)
    request.timeoutInterval = 30
    request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
    guard let result = try? await URLSession.shared.data(for: request),
          let http = result.1 as? HTTPURLResponse else {
        return (-1, nil, 0)
    }
    return (http.statusCode, RangedDownloader.parseTotalLength(http.value(forHTTPHeaderField: "Content-Range")), result.0.count)
}

/// Сколько звука в файле на самом деле: по меткам времени сэмплов и по их числу (кадры / частота)
func decodedSeconds(of asset: AVURLAsset) async -> (byTimestamps: Double?, byFrames: Double?)? {
    guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
          let reader = try? AVAssetReader(asset: asset) else { return nil }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    guard reader.canAdd(output) else { return nil }
    reader.add(output)
    guard reader.startReading() else { return nil }
    var last = CMTime.zero
    var frames: Double = 0
    var sampleRate: Double = 0
    while let buffer = output.copyNextSampleBuffer() {
        let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
        let length = CMSampleBufferGetDuration(buffer)
        if pts.isNumeric && length.isNumeric {
            let end = CMTimeAdd(pts, length)
            if end.isNumeric && CMTimeCompare(end, last) > 0 { last = end }
        }
        if let format = CMSampleBufferGetFormatDescription(buffer),
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            sampleRate = basic.mSampleRate
            let perPacket = basic.mFramesPerPacket > 0 ? Double(basic.mFramesPerPacket) : 1024
            frames += Double(CMSampleBufferGetNumSamples(buffer)) * perPacket
        }
    }
    let byTimestamps = CMTimeGetSeconds(last)
    return (byTimestamps.isFinite && byTimestamps > 0 ? byTimestamps : nil,
            sampleRate > 0 ? frames / sampleRate : nil)
}

func secondsText(_ value: Double?) -> String {
    guard let value = value, value.isFinite else { return "?" }
    return String(Int(value))
}

/// Как приложение поступает со ссылками резервного клиента: скачивает файл кусками (Range)
/// и открывает локально — целиком googlevideo такие ссылки не отдаёт (403)
func downloadAndOpenLocally(_ url: URL, name: String) async -> (ok: Bool, detail: String) {
    let partial = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).part")
    let started = Date()
    guard await RangedDownloader.download(from: url, to: partial) else {
        return (false, "загрузка кусками не удалась")
    }
    let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
    do {
        let ext = AudioFileSniffer.fileExtension(for: partial, fallback: "m4a")
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).\(ext)")
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: partial, to: local)
        defer { try? FileManager.default.removeItem(at: local) }
        let size = (try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? Int) ?? 0
        let asset = AVURLAsset(url: local)
        let (isPlayable, duration) = try await asset.load(.isPlayable, .duration)
        let seconds = CMTimeGetSeconds(duration)
        // Настоящая длина звука — по последнему сэмплу; `dur` — длительность из ссылки googlevideo
        let decoded = await decodedSeconds(of: asset)
        let samples = "\(secondsText(decoded?.byTimestamps)) с по меткам, \(secondsText(decoded?.byFrames)) с по кадрам"
        let dur = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "dur" }?.value ?? "нет"
        return (isPlayable && seconds > 0, ".\(ext), \(size / 1024) КБ за \(elapsed) с, длительность \(secondsText(seconds)) с, звук: \(samples), dur=\(dur), playable=\(isPlayable)")
    } catch {
        return (false, error.localizedDescription)
    }
}

// MARK: - 1. Определение формата файла (AudioFileSniffer)

section("AudioFileSniffer")
do {
    let tmp = FileManager.default.temporaryDirectory
    let samples: [(String, [UInt8], String)] = [
        ("M4A (ftyp)", [0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20], "m4a"),
        ("MP3 (ID3)", [0x49, 0x44, 0x33, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], "mp3"),
        ("MP3 (sync)", [0xFF, 0xFB, 0x90, 0x64, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], "mp3"),
        ("AAC (ADTS)", [0xFF, 0xF1, 0x50, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00], "aac"),
        ("FLAC", [0x66, 0x4C, 0x61, 0x43, 0x00, 0x00, 0x00, 0x22, 0x00, 0x00, 0x00, 0x00], "flac"),
        ("WAV", [0x52, 0x49, 0x46, 0x46, 0x24, 0x08, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45], "wav"),
        ("HTML-ошибка", Array("<html><body>".utf8), "mp3")
    ]
    for (name, bytes, expected) in samples {
        let url = tmp.appendingPathComponent(UUID().uuidString)
        try Data(bytes).write(to: url)
        let detected = AudioFileSniffer.fileExtension(for: url)
        check(detected == expected, "Сигнатура \(name) → .\(expected)", "получено .\(detected)")
        try? FileManager.default.removeItem(at: url)
    }
} catch {
    check(false, "Запись временных файлов", error.localizedDescription)
}

// MARK: - 2. Поиск InnerTube

section("Поиск")
let query = "Rammstein Sonne"
service.search(query: query)
let searchDone = await waitUntil(timeout: 25) { !service.tracks.isEmpty || service.errorMessage != nil }
check(searchDone && !service.tracks.isEmpty, "Поиск «\(query)» вернул результаты",
      service.errorMessage ?? (searchDone ? "пусто" : "таймаут"))
check(service.tracks.allSatisfy { $0.duration > 0 }, "В выдаче нет прямых эфиров (у всех есть длительность)")
if let first = service.tracks.first {
    print("   первый результат: \(first.title) — \(first.uploader) [\(first.id), \(first.duration)с]")
}
let firstPageCount = service.tracks.count
print("   результатов на первой странице: \(firstPageCount)")

// MARK: - 3. Пагинация

section("Пагинация")
if service.canLoadMore {
    // search() завершается асинхронно — ждём, пока снимется флаг загрузки
    _ = await waitUntil(timeout: 5) { !service.isLoading }
    service.loadMore()
    let grew = await waitUntil(timeout: 25) { service.tracks.count > firstPageCount }
    check(grew, "Подгрузка следующей страницы", "было \(firstPageCount), стало \(service.tracks.count)")
    check(Set(service.tracks.map(\.id)).count == service.tracks.count, "Без дубликатов между страницами")
} else {
    warn("YouTube не вернул токен продолжения — пагинация не проверена")
}

// MARK: - 3a. Поиск песен YouTube Music

section("Поиск песен YouTube Music")
var musicSongIds: [String] = []
if let songsPage = await service.searchMusicSongs(query: query) {
    check(!songsPage.tracks.isEmpty, "Каталог песен вернул результаты", "пусто — возможно, изменилась разметка ответа")
    check(songsPage.tracks.allSatisfy { $0.duration > 0 }, "У всех песен есть длительность")
    check(songsPage.tracks.allSatisfy { !$0.uploader.isEmpty && $0.uploader != "YouTube Music" },
          "У песен распознан исполнитель")
    for song in songsPage.tracks.prefix(3) {
        print("   \(song.title) — \(song.uploader) [\(song.id), \(song.duration)с]")
    }
    if let first = songsPage.tracks.first, !first.title.localizedCaseInsensitiveContains("sonne") {
        warn("Первая песня не «Sonne»: \(first.title)")
    }
    musicSongIds = songsPage.tracks.prefix(1).map(\.id)

    if let token = songsPage.nextToken {
        if let nextPage = await service.searchMusicSongs(query: query, continuation: token) {
            check(!nextPage.tracks.isEmpty, "Следующая страница песен", "пусто")
            let firstIds = Set(songsPage.tracks.map(\.id))
            let repeated = nextPage.tracks.filter { firstIds.contains($0.id) }.count
            check(repeated < nextPage.tracks.count || nextPage.tracks.isEmpty, "Следующая страница песен не повторяет первую",
                  "повторов: \(repeated)")
        } else {
            check(false, "Следующая страница песен", "сетевая ошибка")
        }
    } else {
        warn("YouTube Music не вернул токен продолжения — догрузка песен не проверена")
    }
} else {
    check(false, "Каталог песен YouTube Music отвечает", "сетевая ошибка или HTTP ≠ 200")
}

// search() параллельно наполняет и список песен для экрана поиска
let songsPublished = await waitUntil(timeout: 20) { !service.songs.isEmpty || !service.isSongsLoading }
check(songsPublished && !service.songs.isEmpty, "search() показывает песни на экране поиска", "songs пуст")

check(YouTubeService.songSearchQuery(title: "Rammstein - Sonne (Official Video)", artist: "Rammstein Official") == "Rammstein - Sonne",
      "Запрос для поиска другой загрузки очищается от «(Official Video)»",
      YouTubeService.songSearchQuery(title: "Rammstein - Sonne (Official Video)", artist: "Rammstein Official"))
check(YouTubeService.songSearchQuery(title: "Du hast", artist: "Rammstein - Topic") == "Rammstein Du hast",
      "Запрос добавляет исполнителя без « - Topic»",
      YouTubeService.songSearchQuery(title: "Du hast", artist: "Rammstein - Topic"))

// MARK: - 3b. Каталог YouTube Music: альбомы, исполнители, плейлисты и их страницы

/// Структура JSON-ответа (ключи и размеры массивов) — чтобы по логам CI подправить разбор
func outline(_ node: Any, key: String = "root", depth: Int = 0, maxDepth: Int = 10, lines: inout [String]) {
    guard lines.count < 500 else { return }
    let pad = String(repeating: " ", count: depth)
    if let dict = node as? [String: Any] {
        lines.append("\(pad)\(key){}")
        guard depth < maxDepth else { return }
        for childKey in dict.keys.sorted() {
            if let child = dict[childKey] {
                outline(child, key: childKey, depth: depth + 1, maxDepth: maxDepth, lines: &lines)
            }
        }
    } else if let array = node as? [Any] {
        lines.append("\(pad)\(key)[\(array.count)]")
        guard depth < maxDepth, let first = array.first else { return }
        outline(first, key: "[0]", depth: depth + 1, maxDepth: maxDepth, lines: &lines)
    } else {
        lines.append("\(pad)\(key)=\(String(String(describing: node).prefix(40)))")
    }
}

func dumpOutline(path: String, payload: [String: Any]) async {
    guard let root = await YouTubeMusicAPI.post(path: path, payload: payload) else {
        print("   (структура недоступна: запрос не удался)")
        return
    }
    var lines: [String] = []
    outline(root, lines: &lines)
    print("   --- структура ответа \(path) ---")
    for line in lines { print("   | \(line)") }
}

section("Каталог YouTube Music: поиск альбомов, исполнителей, плейлистов")
let catalogQuery = "Rammstein"
var firstAlbum: MusicItem?
var firstArtist: MusicItem?
var firstPlaylist: MusicItem?

for scope in [MusicSearchScope.albums, .artists, .playlists] {
    guard let page = await YouTubeMusicAPI.search(query: catalogQuery, scope: scope) else {
        check(false, "Поиск «\(scope.title)» отвечает", "сетевая ошибка или HTTP ≠ 200")
        continue
    }
    check(!page.items.isEmpty, "Поиск «\(scope.title)» вернул результаты", "пусто — возможно, изменилась разметка или фильтр")
    check(page.items.allSatisfy { $0.kind == scope.itemKind }, "«\(scope.title)»: все элементы нужного типа")
    check(page.items.allSatisfy { !$0.title.isEmpty && !$0.id.isEmpty }, "«\(scope.title)»: у всех есть название и идентификатор")
    let withCover = page.items.filter { $0.thumbnailURL != nil }.count
    check(withCover > 0, "«\(scope.title)»: есть обложки", "обложек: \(withCover) из \(page.items.count)")
    for item in page.items.prefix(3) {
        print("   \(item.title) | \(item.subtitle) | артист: \(item.artist) [\(item.id)]")
    }
    if page.items.isEmpty {
        await dumpOutline(path: "search", payload: ["query": catalogQuery, "params": scope.params ?? ""])
    }

    switch scope {
    case .albums:
        firstAlbum = page.items.first
        if let first = page.items.first {
            check(first.id.hasPrefix("MPREb_"), "Альбом: идентификатор вида MPREb_…", first.id)
        }
    case .artists:
        firstArtist = page.items.first
        if let first = page.items.first {
            check(first.id.hasPrefix("UC"), "Исполнитель: идентификатор вида UC…", first.id)
        }
    default:
        firstPlaylist = page.items.first
    }

    if let token = page.nextToken {
        if let next = await YouTubeMusicAPI.search(query: catalogQuery, scope: scope, continuation: token) {
            let firstIds = Set(page.items.map(\.id))
            let fresh = next.items.filter { !firstIds.contains($0.id) }.count
            check(!next.items.isEmpty && fresh > 0, "«\(scope.title)»: следующая страница", "новых: \(fresh)")
        } else {
            check(false, "«\(scope.title)»: следующая страница", "сетевая ошибка")
        }
    } else {
        warn("«\(scope.title)»: нет токена продолжения — догрузка не проверена")
    }
}

section("Каталог YouTube Music: официальные страницы исполнителей")
var dumpedTopResult = false
for artistQuery in ["Eminem", "Miyagi", "Imagine Dragons", "Макс Корж"] {
    let all = await YouTubeMusicAPI.search(query: artistQuery, scope: .all)
    let artists = await YouTubeMusicAPI.search(query: artistQuery, scope: .artists)
    let top = all?.topResult
    let topText = top.map { "\($0.kind.rawValue): \($0.title) [\($0.id)]" } ?? "нет"
    let artistsText = artists.map { $0.items.prefix(3).map(\.title).joined(separator: " | ") } ?? "ошибка"
    print("   «\(artistQuery)»: лучший результат — \(topText); исполнители — \(artistsText)")

    func matches(_ item: MusicItem) -> Bool {
        item.kind == .artist && (item.title.localizedCaseInsensitiveContains(artistQuery)
            || artistQuery.localizedCaseInsensitiveContains(item.title))
    }
    let foundInTop = top.map(matches) ?? false
    let foundInList = artists?.items.prefix(3).contains(where: matches) ?? false
    check(foundInTop || foundInList, "«\(artistQuery)»: найдена официальная страница исполнителя",
          "лучший результат: \(topText); исполнители: \(artistsText)")
    if top == nil {
        warn("«\(artistQuery)»: в общей выдаче нет карточки «Лучший результат»")
        if !dumpedTopResult {
            dumpedTopResult = true
            await dumpOutline(path: "search", payload: ["query": artistQuery])
        }
    }
}

section("Каталог YouTube Music: полный альбом вместо плейлиста канала")
if let albums = await YouTubeMusicAPI.search(query: "Kamikaze Eminem", scope: .albums) {
    let album = albums.items.first { $0.title.localizedCaseInsensitiveContains("kamikaze") }
    check(album != nil, "Альбом «Kamikaze» находится в поиске альбомов",
          albums.items.prefix(3).map { "\($0.title) — \($0.artist)" }.joined(separator: " | "))
    if let album = album {
        print("   альбом: \(album.title) — \(album.artist) [\(album.id)]")
        if let page = await YouTubeMusicAPI.browse(id: album.id) {
            check(page.tracks.count >= 13, "Альбом «Kamikaze»: все песни", "треков: \(page.tracks.count)")
            print("   «\(page.title)» — \(page.artist): \(page.tracks.count) треков; обложка: \(page.coverURL?.absoluteString.prefix(60) ?? "нет")")
        } else {
            check(false, "Альбом «Kamikaze» открывается", "сетевая ошибка")
        }
    }
} else {
    check(false, "Поиск альбома «Kamikaze» отвечает", "сетевая ошибка")
}

section("Каталог YouTube Music: страницы")

if let album = firstAlbum {
    print("   альбом: \(album.title) [\(album.id)]")
    if let page = await YouTubeMusicAPI.browse(id: album.id) {
        check(!page.title.isEmpty, "Страница альбома: есть название", page.title)
        check(page.tracks.count >= 2, "Страница альбома: список треков", "треков: \(page.tracks.count)")
        check(page.tracks.allSatisfy { $0.duration > 0 }, "Страница альбома: у всех треков есть длительность")
        check(page.tracks.allSatisfy { !$0.uploader.isEmpty }, "Страница альбома: у всех треков есть исполнитель")
        check(page.coverURL != nil, "Страница альбома: есть обложка")
        check(!page.artist.isEmpty, "Страница альбома: распознан исполнитель", page.artist)
        if page.artistBrowseId == nil {
            warn("Страница альбома: нет ссылки на исполнителя")
        }
        check(page.tracks.allSatisfy { $0.thumbnailUrl == page.coverURL?.absoluteString },
              "Страница альбома: треки используют обложку альбома")
        print("   «\(page.title)» — \(page.artist); \(page.subtitle); \(page.detail); треков: \(page.tracks.count); секций: \(page.sections.count)")
        for track in page.tracks.prefix(3) {
            print("   • \(track.title) — \(track.uploader) [\(track.id), \(track.duration)с]")
        }
        if page.tracks.isEmpty || page.title.isEmpty {
            await dumpOutline(path: "browse", payload: ["browseId": album.id])
        }
    } else {
        check(false, "Страница альбома загружается", "сетевая ошибка")
    }
} else {
    check(false, "Страница альбома: нет альбома для проверки")
}

if let artist = firstArtist {
    print("   исполнитель: \(artist.title) [\(artist.id)]")
    if let page = await YouTubeMusicAPI.browse(id: artist.id) {
        check(!page.title.isEmpty, "Страница исполнителя: есть название", page.title)
        check(page.coverURL != nil, "Страница исполнителя: есть фото")
        check(!page.tracks.isEmpty, "Страница исполнителя: популярные песни", "песен: \(page.tracks.count)")
        check(!page.sections.isEmpty, "Страница исполнителя: есть подборки", "секций: \(page.sections.count)")
        let albumItems = page.sections.flatMap(\.items).filter { $0.kind == .album }
        check(!albumItems.isEmpty, "Страница исполнителя: в подборках есть альбомы", "альбомов: \(albumItems.count)")
        check(albumItems.allSatisfy { $0.id.hasPrefix("MPREb_") }, "Страница исполнителя: альбомы вида MPREb_…")
        print("   «\(page.title)»: \(page.subtitle); песен: \(page.tracks.count); секции: \(page.sections.map { "\($0.title) (\($0.items.count))" }.joined(separator: ", "))")
        if page.sections.isEmpty || page.tracks.isEmpty {
            await dumpOutline(path: "browse", payload: ["browseId": artist.id])
        }
    } else {
        check(false, "Страница исполнителя загружается", "сетевая ошибка")
    }
} else {
    check(false, "Страница исполнителя: нет исполнителя для проверки")
}

if let playlist = firstPlaylist {
    print("   плейлист: \(playlist.title) [\(playlist.id)]")
    let browseId = playlist.id.hasPrefix("VL") ? playlist.id : "VL" + playlist.id
    if let page = await YouTubeMusicAPI.browse(id: browseId) {
        check(!page.title.isEmpty, "Страница плейлиста: есть название", page.title)
        check(!page.tracks.isEmpty, "Страница плейлиста: список треков", "треков: \(page.tracks.count)")
        print("   «\(page.title)»: \(page.subtitle); треков: \(page.tracks.count)")
        for track in page.tracks.prefix(3) {
            print("   • \(track.title) — \(track.uploader) [\(track.id), \(track.duration)с]")
        }
        if page.tracks.isEmpty {
            await dumpOutline(path: "browse", payload: ["browseId": browseId])
        }
    } else {
        check(false, "Страница плейлиста загружается", "сетевая ошибка")
    }
} else {
    warn("Страница плейлиста: в поиске нет плейлистов для проверки")
}

if let sections = await YouTubeMusicAPI.browseSections(id: "FEmusic_new_releases_albums") {
    let albums = sections.flatMap(\.items).filter { $0.kind == .album }
    check(!albums.isEmpty, "Новинки: есть альбомы", "секций: \(sections.count), альбомов: \(albums.count)")
    if albums.isEmpty {
        await dumpOutline(path: "browse", payload: ["browseId": "FEmusic_new_releases_albums"])
    }
} else {
    check(false, "Новинки загружаются", "сетевая ошибка")
}

// MARK: - 3c. Официальные каналы и лейблы (обычный YouTube)

func dumpWebOutline(path: String, payload: [String: Any]) async {
    guard let root = await YouTubeChannelAPI.post(path: path, payload: payload) else {
        print("   (структура недоступна: запрос не удался)")
        return
    }
    var lines: [String] = []
    outline(root, lines: &lines)
    print("   --- структура ответа YouTube \(path) ---")
    for line in lines { print("   | \(line)") }
}

section("Каналы: где живёт лейбл «Hajime Records»")
let labelQuery = "Hajime Records"

// Что про лейбл знает каталог YouTube Music (для диагностики)
if let musicAll = await YouTubeMusicAPI.search(query: labelQuery, scope: .all) {
    print("   YouTube Music, общая выдача: " + musicAll.items.prefix(8).map { "\($0.kind.rawValue):\($0.title)" }.joined(separator: " | "))
}
if let musicArtists = await YouTubeMusicAPI.search(query: labelQuery, scope: .artists) {
    print("   YouTube Music, исполнители: " + musicArtists.items.prefix(5).map(\.title).joined(separator: " | "))
}

section("Каналы YouTube: поиск и страница")
var labelChannel: MusicItem?
if let channels = await YouTubeChannelAPI.searchChannels(query: labelQuery) {
    check(!channels.items.isEmpty, "Поиск каналов вернул результаты", "пусто — возможно, изменилась разметка")
    check(channels.items.allSatisfy { $0.kind == .channel && $0.id.hasPrefix("UC") }, "Каналы: тип и идентификатор UC…")
    check(channels.items.contains { $0.thumbnailURL != nil }, "Каналы: есть аватарки")
    for item in channels.items.prefix(5) {
        print("   \(item.title) | \(item.subtitle) [\(item.id)]")
    }
    labelChannel = channels.items.first { $0.title.localizedCaseInsensitiveContains("hajime") } ?? channels.items.first
    if channels.items.isEmpty {
        await dumpWebOutline(path: "search", payload: ["query": labelQuery, "params": "EgIQAg=="])
    }
    if let token = channels.nextToken {
        if let next = await YouTubeChannelAPI.searchChannels(query: labelQuery, continuation: token) {
            check(!next.items.isEmpty, "Каналы: следующая страница", "пусто")
        } else {
            check(false, "Каналы: следующая страница", "сетевая ошибка")
        }
    } else {
        warn("Каналы: нет токена продолжения — догрузка не проверена")
    }
} else {
    check(false, "Поиск каналов отвечает", "сетевая ошибка или HTTP ≠ 200")
}

if let channel = labelChannel {
    print("   канал: \(channel.title) [\(channel.id)]")
    if let page = await YouTubeChannelAPI.channelVideos(id: channel.id, uploader: channel.title) {
        check(!(page.info?.title.isEmpty ?? true), "Страница канала: есть название", page.info?.title ?? "")
        check(page.info?.avatarURL != nil, "Страница канала: есть аватарка")
        if (page.info?.subscribers ?? "").isEmpty {
            warn("Страница канала: не распознано число подписчиков")
        }
        check(page.videos.count >= 5, "Страница канала: список видео", "видео: \(page.videos.count)")
        check(page.videos.allSatisfy { $0.duration > 0 && !$0.title.isEmpty && !$0.uploader.isEmpty },
              "Страница канала: у всех видео есть название, автор и длительность")
        print("   «\(page.info?.title ?? "")» — \(page.info?.subscribers ?? "?"); видео на странице: \(page.videos.count)")
        for track in page.videos.prefix(3) {
            print("   • \(track.title) — \(track.uploader) [\(track.id), \(track.duration)с]")
        }
        if page.videos.isEmpty {
            await dumpWebOutline(path: "browse", payload: ["browseId": channel.id, "params": "EgZ2aWRlb3PyBgQKAjoA"])
        }
        if let token = page.nextToken {
            if let next = await YouTubeChannelAPI.channelVideos(id: channel.id, uploader: channel.title, continuation: token) {
                let firstIds = Set(page.videos.map(\.id))
                let fresh = next.videos.filter { !firstIds.contains($0.id) }.count
                check(fresh > 0, "Страница канала: следующая страница видео", "новых: \(fresh), всего на странице: \(next.videos.count)")
                if fresh == 0 {
                    await dumpWebOutline(path: "browse", payload: ["continuation": token])
                }
            } else {
                check(false, "Страница канала: следующая страница видео", "сетевая ошибка")
            }
        } else {
            warn("Страница канала: нет токена продолжения — догрузка видео не проверена")
        }
    } else {
        check(false, "Страница канала загружается", "сетевая ошибка")
    }

    if let playlists = await YouTubeChannelAPI.channelPlaylists(id: channel.id) {
        if playlists.items.isEmpty {
            warn("У канала не найдено плейлистов (возможно, их нет или изменилась разметка)")
            await dumpWebOutline(path: "browse", payload: ["browseId": channel.id, "params": "EglwbGF5bGlzdHPyBgQKAkIA"])
        } else {
            check(playlists.items.allSatisfy { $0.kind == .playlist && $0.id.hasPrefix("VL") }, "Плейлисты канала: тип и идентификатор VL…")
            for item in playlists.items.prefix(3) {
                print("   плейлист: \(item.title) | \(item.subtitle) [\(item.id)]")
            }
            // Открываем первый плейлист обоими путями: каталог YouTube Music и обычный YouTube
            if let first = playlists.items.first {
                if let page = await YouTubeMusicAPI.browse(id: first.id), !page.tracks.isEmpty {
                    print("   плейлист через YouTube Music: \(page.tracks.count) треков")
                } else {
                    warn("Плейлист канала не открылся через YouTube Music — используется запасной путь")
                }
                if let page = await YouTubeChannelAPI.playlistPage(id: first.id) {
                    check(!page.tracks.isEmpty, "Плейлист канала открывается через обычный YouTube", "треков: \(page.tracks.count)")
                } else {
                    check(false, "Плейлист канала открывается через обычный YouTube")
                }
            }
        }
    } else {
        check(false, "Плейлисты канала загружаются", "сетевая ошибка")
    }
} else {
    check(false, "Нет канала для проверки страницы")
}

// MARK: - 3d. Поле «Вставьте ссылку из YouTube»: то, чем делятся приложения YouTube и YouTube Music

section("Ссылка из приложения YouTube")
if case .video(let id, nil)? = PastedLink.find(in: "https://youtu.be/dQw4w9WgXcQ?si=smoke"),
   case .song(let track)? = await YouTubeChannelAPI.video(id: id) {
    check(track.title.contains("Never Gonna Give You Up") && track.uploader.contains("Rick Astley"),
          "Видео по ссылке: название и автор", "\(track.title) — \(track.uploader)")
    print("   длительность: \(track.duration > 0 ? "\(track.duration) с" : "неизвестна (придёт со ссылкой на звук)")")
} else {
    check(false, "Видео по ссылке открывается")
}
if case .missing? = await YouTubeChannelAPI.video(id: "aaaaaaaaaaa") {
    check(true, "Удалённое видео: понятно, что его нет")
} else {
    check(false, "Удалённое видео: понятно, что его нет")
}
if case .page(let address)? = PastedLink.find(in: "https://youtube.com/@Queen?si=smoke") {
    let (link, _) = await YouTubeChannelAPI.resolve(address)
    check(link == .channel("UCiMhD4jzUqG-IgPzUmmytRQ"), "Канал по имени «@Queen»", "\(String(describing: link))")
} else {
    check(false, "Канал по имени «@Queen»", "ссылка не разобрана")
}
let nobody = await YouTubeChannelAPI.resolve(URL(string: "https://www.youtube.com/@net-takogo-kanala-1234567")!)
check(nobody.link == nil && nobody.answered, "Имя, которого нет: YouTube так и отвечает")
if case .playlist(let id)? = PastedLink.find(in: "https://youtube.com/playlist?list=PL4fGSI1pDJn6puJdseH2Rt9sMvt9E2M4i&si=smoke"),
   let page = await YouTubeChannelAPI.playlistPage(id: id) {
    check(!page.tracks.isEmpty && !page.title.isEmpty, "Плейлист по ссылке", "\(page.title): \(page.tracks.count) треков")
} else {
    check(false, "Плейлист по ссылке")
}
let noPlaylist = await YouTubeChannelAPI.playlist(id: "VLPLq0fUa1kZ3xWc7Tn5Rb9Yd2Hs8Mv4Ge6J")
check(noPlaylist.page == nil && noPlaylist.isClosed, "Плейлист, которого нет: YouTube так и отвечает")

// MARK: - 4. Чарты (грузятся при создании сервиса)

section("Канал исполнителя («тема»): альбомы и синглы")
// «Все видео канала» на странице исполнителя открывает канал с тем же id — у Eminem это «Eminem – тема»
if let artistSearch = await YouTubeMusicAPI.search(query: "Eminem", scope: .all),
   let artist = artistSearch.topResult.flatMap({ $0.kind == .artist ? $0 : nil })
    ?? artistSearch.items.first(where: { $0.kind == .artist }) {
    let channelInfo = await YouTubeChannelAPI.channelVideos(id: artist.id, uploader: artist.title)
    let channelTitle = channelInfo?.info?.title ?? "?"
    print("   канал \(artist.id): «\(channelTitle)», тема: \(YouTubeChannelAPI.topicArtistName(channelTitle) ?? "нет"), видео: \(channelInfo?.videos.count ?? -1)")

    let playlists = await YouTubeChannelAPI.channelPlaylists(id: artist.id)
    let releases = await YouTubeChannelAPI.channelReleases(id: artist.id)
    let musicPage = await YouTubeMusicAPI.browse(id: artist.id)
    let musicReleases = musicPage?.sections.flatMap { $0.items.filter { $0.kind == .album || $0.kind == .playlist } } ?? []
    print("   плейлисты: \(playlists?.items.count ?? -1); релизы: \(releases?.items.count ?? -1) — " + (releases?.items.prefix(4).map(\.title).joined(separator: " | ") ?? ""))
    print("   YouTube Music, разделы: " + (musicPage?.sections.map { "\($0.title) (\($0.items.count))" }.joined(separator: " | ") ?? "ошибка"))
    check(!(releases?.items.isEmpty ?? true) || !musicReleases.isEmpty,
          "Канал «\(channelTitle)»: есть альбомы и синглы",
          "релизы: \(releases?.items.count ?? -1), из YouTube Music: \(musicReleases.count)")
    if releases?.items.isEmpty ?? true {
        warn("Вкладка «Релизы» пуста — смотрим структуру ответа")
        await dumpWebOutline(path: "browse", payload: ["browseId": artist.id, "params": YouTubeChannelAPI.releasesTabParams])
    }
} else {
    check(false, "Исполнитель «Eminem» находится для проверки канала", "сетевая ошибка или нет карточки исполнителя")
}

section("Чарт Apple Music → YouTube: свежие песни с «feat.»")
// Так приложение ищет пару для песни из чарта: «исполнитель + название без feat.», затем полностью
for (artist, title) in [("Miyagi", "Бездна (feat. Эндшпиль)"), ("Miyagi", "Костры (feat. Castle)"),
                        ("Miyagi", "Память"), ("Miyagi", "LaRusso"), ("SCIRENA & MACAN", "Падаю")] {
    let clean = title.components(separatedBy: " (").first ?? title
    let primary = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespaces) ?? artist
    let short = await service.searchMusicSongs(query: "\(primary) \(clean)")
    let full = await service.searchMusicSongs(query: "\(artist) \(title)")
    let shortTop = short?.tracks.first.map { "\($0.title) — \($0.uploader)" } ?? (short == nil ? "ошибка" : "пусто")
    let fullTop = full?.tracks.first.map { "\($0.title) — \($0.uploader)" } ?? (full == nil ? "ошибка" : "пусто")
    print("   «\(primary) \(clean)»: \(shortTop); полностью: \(fullTop)")
    check(!(short?.tracks.isEmpty ?? true) || !(full?.tracks.isEmpty ?? true), "Пара на YouTube для «\(artist) — \(title)»", "кратко: \(shortTop); полностью: \(fullTop)")
}

section("Чарт Apple Music → YouTube: малоизвестный исполнитель")
// «Не виновен» — Icegergert & A-THIS 52 (№1 в чарте Армении): где эта песня есть на YouTube
do {
    let query = "Icegergert Не виновен"
    let songs = await service.searchMusicSongs(query: query)
    let videos = await YouTubeMusicAPI.search(query: query, scope: .videos)
    let web = await YouTubeChannelAPI.searchVideos(query: query)
    print("   песни YouTube Music: " + (songs.map { $0.tracks.prefix(3).map { "\($0.title) — \($0.uploader)" }.joined(separator: " | ") } ?? "ошибка"))
    print("   видео YouTube Music: " + (videos.map { $0.items.prefix(3).map { "\($0.title) — \($0.artist)" }.joined(separator: " | ") } ?? "ошибка"))
    print("   обычный YouTube: " + (web.map { $0.prefix(3).map { "\($0.title) — \($0.uploader) (\($0.duration) с)" }.joined(separator: " | ") } ?? "ошибка"))
    check(web != nil, "Обычный поиск YouTube (видео) отвечает", "nil")
    check(!(web?.isEmpty ?? true), "Обычный поиск YouTube находит видео", "пусто — возможно, изменилась разметка")
}

section("Подбор пары: исполнитель кириллицей / армянскими буквами (транслит)")
// Apple Music пишет «Арам Асатрян», на YouTube — «Aram Asatryan»: раньше такая песня давала «нет на YouTube»
do {
    check(NameMatching.alike("Арам Асатрян", "Aram Asatryan"), "Имя кириллицей = имя латиницей (Арам Асатрян / Aram Asatryan)")
    check(NameMatching.alike("Արամ Ասատրյան", "Aram Asatryan"), "Имя армянскими буквами = имя латиницей")
    check(NameMatching.alike("Вардери Партез", "Varderi Partez"), "Название кириллицей = название латиницей")
    check(NameMatching.alike("Хачатрян", "Khachatryan") && NameMatching.alike("Александр", "Aleksandr"), "Разные написания «х», «ц», «кс» сводятся к одному")
    check(NameMatching.titlesAlike("Varteri Bardez / Yes Tsarav Em", "Varderi Partez (Yes Tsarav Em)"), "Название иначе написано (Varteri Bardez / Varderi Partez, «д/т», «п/б»)")
    check(NameMatching.titlesAlike("Yes Tsarav Em", "Varderi Partez (Yes Tsarav Em)"), "Совпадает второе название в скобках")
    check(!NameMatching.titlesAlike("Song Alpha (Remastered 2011)", "Another Beta (Remastered 2011)"), "Одинаковая пометка версии («Remastered») песню не подтверждает")
    check(!NameMatching.titlesAlike("Havata", "Varderi Partez (Yes Tsarav Em)"), "Другая песня того же исполнителя не совпадает")
    check(!NameMatching.alike("Арам Асатрян", "Karen Asatryan"), "Другой исполнитель с той же фамилией не совпадает")
    check(NameMatching.contains("Aram Asatryan - Topic Varderi Partez", "Арам Асатрян"), "Исполнитель находится в подписи ролика")
    check(!NameMatching.contains("Karen Asatryan Varderi Partez", "Арам Асатрян"), "Чужой исполнитель в подписи ролика не подходит")
    check(NameMatching.latinName("Арам Асатрян") == "Aram Asatryan" && NameMatching.latinName("Aram Asatryan") == nil,
          "Запрос латиницей строится только для не-латинских имён", NameMatching.latinName("Арам Асатрян") ?? "nil")

    // Живой поиск, как в приложении: песня (песни YouTube Music), клип (видео YouTube Music), обычный YouTube
    let wantedArtist = "Арам Асатрян"
    let wantedTitle = "Varderi Partez"
    let wantedFullTitle = "Varderi Partez (Yes Tsarav Em)"
    var candidates: [YouTubeTrack] = []
    for query in ["\(wantedArtist) \(wantedTitle)", "\(NameMatching.latinName(wantedArtist) ?? wantedArtist) \(wantedTitle)"] {
        let songs = await service.searchMusicSongs(query: query)?.tracks.prefix(6) ?? []
        let videos = await YouTubeMusicAPI.search(query: query, scope: .videos)?.items.prefix(6).map { $0.youTubeTrack } ?? []
        let web = await YouTubeChannelAPI.searchVideos(query: query)?.prefix(8) ?? []
        print("   «\(query)»: песни \(songs.count), клипы \(videos.count), обычный YouTube \(web.count)")
        for track in (Array(songs) + videos + Array(web)).prefix(10) {
            print("     • \(track.title) — \(track.uploader) (\(track.duration) с)")
        }
        candidates += Array(songs) + videos + Array(web)
    }
    // Как strictMatch в приложении: название (полное, как у Apple Music) и исполнитель совпадают с точностью до транслита
    let hit = candidates.first { track in
        NameMatching.titlesAlike(track.title, wantedFullTitle) && NameMatching.contains(track.uploader + " " + track.title, wantedArtist)
    }
    if let hit = hit {
        check(true, "Пара для «\(wantedArtist) — \(wantedTitle)» находится", "\(hit.title) — \(hit.uploader), \(hit.duration) с")
    } else if candidates.isEmpty {
        warn("Поиск пары для «\(wantedArtist) — \(wantedTitle)»: YouTube ничего не вернул (сеть или лимит раннера)")
    } else {
        check(false, "Пара для «\(wantedArtist) — \(wantedTitle)» находится", "в выдаче есть \(candidates.count) роликов, но ни один не подошёл по названию и исполнителю")
    }
}

section("Тексты песен: LRCLIB")
// Тот же запрос, что делает LyricsService в приложении
for (artist, title) in [("Eminem", "Lose Yourself"), ("Imagine Dragons", "Believer")] {
    var components = URLComponents(string: "https://lrclib.net/api/search")!
    components.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
    var request = URLRequest(url: components.url!)
    request.timeoutInterval = 15
    request.setValue("CloudPlayer iOS (lyrics via LRCLIB)", forHTTPHeaderField: "User-Agent")
    if let result = try? await URLSession.shared.data(for: request),
       let records = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]] {
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? -1
        let synced = records.compactMap { $0["syncedLyrics"] as? String }.first { !$0.isEmpty } ?? ""
        let stamped = synced.components(separatedBy: .newlines).filter { $0.hasPrefix("[") }.count
        print("   «\(artist) — \(title)»: HTTP \(status), записей \(records.count), строк с таймкодами \(stamped)")
        check(status == 200 && !records.isEmpty, "LRCLIB находит «\(artist) — \(title)»", "HTTP \(status), записей \(records.count)")
        // Версии одной песни: у каждой своя длительность и свои таймкоды
        let versions = records.compactMap { record -> String? in
            guard let length = record["duration"] as? Double else { return nil }
            let hasSync = !((record["syncedLyrics"] as? String) ?? "").isEmpty
            return "\(Int(length)) с\(hasSync ? "⏱" : "")"
        }
        print("   версии: " + versions.prefix(12).joined(separator: ", "))
        // Точный запрос по длительности (/api/get), как в приложении: должен вернуть ту же версию (±2 с)
        if let syncedRecord = records.first(where: { !(($0["syncedLyrics"] as? String) ?? "").isEmpty }),
           let length = syncedRecord["duration"] as? Double {
            var exact = URLComponents(string: "https://lrclib.net/api/get")!
            exact.queryItems = [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: artist),
                URLQueryItem(name: "duration", value: String(Int(length.rounded())))
            ]
            var exactRequest = URLRequest(url: exact.url!)
            exactRequest.timeoutInterval = 15
            exactRequest.setValue("CloudPlayer iOS (lyrics via LRCLIB)", forHTTPHeaderField: "User-Agent")
            if let exactResult = try? await URLSession.shared.data(for: exactRequest),
               let record = try? JSONSerialization.jsonObject(with: exactResult.0) as? [String: Any] {
                let exactStatus = (exactResult.1 as? HTTPURLResponse)?.statusCode ?? -1
                let got = record["duration"] as? Double ?? -1
                let firstStamp = ((record["syncedLyrics"] as? String) ?? "").components(separatedBy: .newlines).first ?? ""
                print("   /api/get без альбома, длительность \(Int(length)) с: HTTP \(exactStatus), версия \(Int(got)) с, первая строка «\(firstStamp.prefix(60))»")
                if exactStatus == 200 && abs(got - length) <= 3 {
                    check(true, "LRCLIB: точный запрос по длительности работает (\(artist))")
                } else {
                    warn("LRCLIB /api/get без альбома не нашёл версию \(Int(length)) с (HTTP \(exactStatus)) — в приложении сработает запасной поиск")
                }
            } else {
                warn("LRCLIB /api/get не ответил JSON — в приложении сработает запасной поиск")
            }
        }
    } else {
        check(false, "LRCLIB отвечает на поиск «\(artist) — \(title)»", "сетевая ошибка или не JSON")
    }
}

// Что LRCLIB отдаёт по песне, где раньше подставлялся чужой текст (только для журнала)
for (artist, title) in [("Miyagi", "Нутро")] {
    for query in [[URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)],
                  [URLQueryItem(name: "q", value: "\(artist) \(title)")]] {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = query
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        request.setValue("CloudPlayer iOS (lyrics via LRCLIB)", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              let records = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]] else { continue }
        let kind = query.count == 2 ? "по названию и исполнителю" : "строкой"
        let lines = records.prefix(8).map { record -> String in
            let name = record["trackName"] as? String ?? "?"
            let who = record["artistName"] as? String ?? "?"
            let length = Int(record["duration"] as? Double ?? 0)
            let synced = ((record["syncedLyrics"] as? String) ?? "").isEmpty ? "" : "⏱"
            return "«\(who) — \(name)» \(length) с\(synced)"
        }
        print("   LRCLIB «\(artist) — \(title)» \(kind): " + (lines.isEmpty ? "пусто" : lines.joined(separator: "; ")))
    }
}

section("Чарты")
let chartsLoaded = await waitUntil(timeout: 30) { !service.trendingTracks.isEmpty }
check(chartsLoaded, "Чарты «\(service.selectedRegion.title)» загружены", "пусто")
print("   треков в чарте: \(service.trendingTracks.count)")

// MARK: - 5. Аудиопотоки: YouTubeKit → HTTP → формат → AVFoundation

section("Аудиопотоки")
var videoIds = ["dQw4w9WgXcQ"] + Array(CommandLine.arguments.dropFirst())
videoIds += service.tracks.prefix(3).map(\.id)
videoIds += musicSongIds // официальная аудиодорожка из каталога YouTube Music
videoIds = videoIds.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

var extractedCount = 0
var botBlockedCount = 0
for videoId in videoIds {
    let started = Date()
    guard let streamURL = await audioURL(for: videoId) else {
        let reason = service.lastExtractionFailureReason(for: videoId) ?? "YouTubeKit не вернул ссылку"
        if reason.localizedCaseInsensitiveContains("not a bot") {
            // Антибот-проверка YouTube для IP дата-центров GitHub: код отработал верно, на телефоне её обычно нет
            botBlockedCount += 1
            warn("[\(videoId)] YouTube требует подтверждения «не бот» для IP раннера — пропущено (\(reason))")
        } else {
            check(false, "[\(videoId)] Извлечение аудиопотока", reason)
        }
        continue
    }
    extractedCount += 1
    let elapsed = String(format: "%.1f", Date().timeIntervalSince(started))
    check(true, "[\(videoId)] Ссылка получена за \(elapsed) с")

    // Скачиваем первые 256 КБ без каких-либо своих заголовков — как это делают AVPlayer и DownloadManager
    var request = URLRequest(url: streamURL)
    request.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
    request.timeoutInterval = 20
    do {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        check([200, 206].contains(status), "[\(videoId)] googlevideo отдаёт данные", "HTTP \(status)")

        let chunkURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(videoId).chunk")
        try data.write(to: chunkURL)
        let ext = AudioFileSniffer.fileExtension(for: chunkURL, fallback: "unknown")
        if ext == "m4a" {
            check(true, "[\(videoId)] Контейнер M4A (AAC), \(data.count / 1024) КБ")
        } else {
            warn("[\(videoId)] Неожиданный контейнер: .\(ext)")
        }
        try? FileManager.default.removeItem(at: chunkURL)
    } catch {
        check(false, "[\(videoId)] Скачивание фрагмента", error.localizedDescription)
    }

    // Открываем так же, как плеер приложения: ссылки резервного клиента он сначала скачивает
    if service.requiresDownloadBeforePlayback(streamURL) {
        let result = await downloadAndOpenLocally(streamURL, name: videoId)
        check(result.ok, "[\(videoId)] Ссылка резервного клиента: скачанный файл играет в AVFoundation", result.detail)
    } else {
        let asset = AVURLAsset(url: streamURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])
        do {
            let (isPlayable, duration) = try await asset.load(.isPlayable, .duration)
            let seconds = CMTimeGetSeconds(duration)
            check(isPlayable && seconds > 0, "[\(videoId)] AVFoundation открывает поток",
                  "playable=\(isPlayable), duration=\(seconds)")
        } catch {
            check(false, "[\(videoId)] AVFoundation открывает поток", error.localizedDescription)
        }
    }
}

// Хотя бы одно видео должно извлекаться, иначе проверка потоков ничего не доказывает
check(extractedCount > 0, "Хотя бы один поток извлечён и проверен", "YouTube заблокировал все запросы с раннера")

if extractedCount == 0 && !service.tracks.isEmpty && botBlockedCount == 0 {
    warn("Поиск работает, но ни один поток не извлечён. На серверах GitHub YouTube часто требует " +
         "«подтвердите, что вы не бот» для IP дата-центров — на телефоне результат может отличаться. " +
         "Смотрите сообщения YouTubeKit выше.")
}

// MARK: - 5a. Резервный клиент: скачать целиком и играть файл

section("Резервный клиент")
if let fallbackURL = await service.fallbackAudioURL(for: "dQw4w9WgXcQ") {
    check(service.requiresDownloadBeforePlayback(fallbackURL), "Ссылка резервного клиента помечена «сначала скачать»")
    let result = await downloadAndOpenLocally(fallbackURL, name: "fallback-dQw4w9WgXcQ")
    check(result.ok, "Ссылка резервного клиента скачивается кусками и играет в AVFoundation", result.detail)
    print("   \(result.detail)")
} else {
    let reason = service.lastExtractionFailureReason(for: "dQw4w9WgXcQ") ?? "нет ссылки"
    warn("Резервный клиент не вернул ссылку (\(reason)) — проверка скачивания пропущена")
}

// MARK: - 6a. Локальный прокси для длинных треков

section("Локальный прокси")

/// Проверяет прокси на одной ссылке: Range, открытый диапазон, перемотка и чтение через AVFoundation
@MainActor
func verifyProxy(name: String, remote: URL) async {
    let direct = await rangeProbe(remote, offset: 0, length: 1)
    guard let total = direct.total else {
        warn("[\(name)] не удалось узнать размер файла напрямую — прокси не проверен")
        return
    }
    guard let local = await StreamProxy.shared.localURL(for: remote) else {
        check(false, "[\(name)] прокси выдал локальный адрес", "nil")
        return
    }
    check(local.host == "127.0.0.1", "[\(name)] адрес прокси локальный", local.absoluteString)

    // 1. Маленький диапазон
    let small = await rangeProbe(local, offset: 0, length: 2)
    check(small.status == 206 && small.total == total && small.bytes == 2,
          "[\(name)] Range 0-1: 206, Content-Range совпадает с сервером", "HTTP \(small.status), total \(String(describing: small.total)), байт \(small.bytes)")

    // 2. Открытый диапазон «до конца» — именно так просит файл AVPlayer
    var openRequest = URLRequest(url: local)
    openRequest.timeoutInterval = 60
    openRequest.setValue("bytes=0-", forHTTPHeaderField: "Range")
    if let result = try? await URLSession.shared.data(for: openRequest), let http = result.1 as? HTTPURLResponse {
        check(http.statusCode == 206 && Int64(result.0.count) == total,
              "[\(name)] Range «0-» отдаёт файл целиком (\(total / 1024) КБ)", "HTTP \(http.statusCode), получено \(result.0.count) из \(total)")
        let ext = AudioFileSniffer.fileExtension(for: {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("proxy-head.bin")
            try? result.0.prefix(64).write(to: url)
            return url
        }(), fallback: "unknown")
        check(ext == "m4a" || ext == "mp4", "[\(name)] содержимое — MP4/M4A", ".\(ext)")
    } else {
        check(false, "[\(name)] Range «0-» отвечает", "сетевая ошибка")
    }

    // 3. Перемотка: запрос с середины файла
    let middle = total / 2
    var middleRequest = URLRequest(url: local)
    middleRequest.timeoutInterval = 60
    middleRequest.setValue("bytes=\(middle)-", forHTTPHeaderField: "Range")
    if let result = try? await URLSession.shared.data(for: middleRequest), let http = result.1 as? HTTPURLResponse {
        check(http.statusCode == 206 && Int64(result.0.count) == total - middle,
              "[\(name)] перемотка: Range с середины файла", "HTTP \(http.statusCode), получено \(result.0.count) из \(total - middle)")
        // Те же байты, что отдаёт сам сервер
        let reference = await rangeProbe(remote, offset: middle, length: 1)
        check(reference.status == 206, "[\(name)] сервер отдаёт середину файла напрямую", "HTTP \(reference.status)")
    } else {
        check(false, "[\(name)] перемотка отвечает", "сетевая ошибка")
    }

    // 4. Запрос за пределами файла
    let beyond = await rangeProbe(local, offset: total + 10, length: 10)
    check(beyond.status == 416, "[\(name)] Range за концом файла: 416", "HTTP \(beyond.status)")

    // 5. AVFoundation читает файл через прокси так же, как плеер
    let asset = AVURLAsset(url: local)
    do {
        let (isPlayable, duration) = try await asset.load(.isPlayable, .duration)
        let seconds = CMTimeGetSeconds(duration)
        check(isPlayable && seconds > 0, "[\(name)] AVFoundation открывает поток прокси",
              "playable=\(isPlayable), duration=\(seconds)")

        // Плеер приложения: AVPlayerItem буферизует поток прокси и выдерживает перемотку.
        // (AVAssetReader сетевые файлы читать не умеет, поэтому проверяем именно плеер.)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = false
        player.play()

        _ = await waitUntil(timeout: 25) { item.status != .unknown }
        check(item.status == .readyToPlay, "[\(name)] AVPlayerItem готов к воспроизведению через прокси",
              item.error?.localizedDescription ?? "status=\(item.status.rawValue)")

        if item.status == .readyToPlay {
            _ = await waitUntil(timeout: 20) {
                (item.loadedTimeRanges.first?.timeRangeValue.duration.seconds ?? 0) > 5 || item.status == .failed
            }
            let loaded = item.loadedTimeRanges.first?.timeRangeValue.duration.seconds ?? 0
            check(item.status != .failed, "[\(name)] плеер читает поток через прокси без ошибок",
                  item.error?.localizedDescription ?? "")
            if loaded <= 5 {
                warn("[\(name)] плеер загрузил только \(Int(loaded)) с звука (на раннере без звуковой карты буфер может не расти)")
            } else {
                print("   [\(name)] плеер загрузил \(Int(loaded)) с звука через прокси")
            }

            // Как идут часы плеера на файле YouTube: за 6 с реального времени
            let clockStart = player.currentTime().seconds
            let wallStart = Date()
            _ = await waitUntil(timeout: 6) { false }
            let clockDelta = player.currentTime().seconds - clockStart
            let wallDelta = Date().timeIntervalSince(wallStart)
            print(String(format: "   [\(name)] часы плеера: +%.1f с за %.1f с реального времени (rate=%.1f, длительность файла %.0f с)",
                         clockDelta, wallDelta, player.rate, seconds))

            // Перемотка на 60 % — плеер запросит другой диапазон файла
            let target = CMTime(seconds: seconds * 0.6, preferredTimescale: 600)
            let seekFinished = await item.seek(to: target)
            check(seekFinished && item.status != .failed, "[\(name)] перемотка на 60 % через прокси",
                  item.error?.localizedDescription ?? "seek finished=\(seekFinished)")
            _ = await waitUntil(timeout: 15) {
                item.loadedTimeRanges.contains { CMTimeRangeContainsTime($0.timeRangeValue, time: target) } || item.status == .failed
            }
            check(item.status != .failed, "[\(name)] после перемотки плеер продолжает читать поток",
                  item.error?.localizedDescription ?? "")
        }
        player.pause()
    } catch {
        check(false, "[\(name)] AVFoundation читает поток через прокси", error.localizedDescription)
    }
}

if let url = await audioURL(for: "dQw4w9WgXcQ") {
    await verifyProxy(name: "YouTubeKit", remote: url)
} else {
    warn("Ссылка YouTubeKit не получена — прокси на ней не проверен")
}
if let fallbackURL = await service.fallbackAudioURL(for: "dQw4w9WgXcQ") {
    await verifyProxy(name: "резервный клиент", remote: fallbackURL)
} else {
    warn("Ссылка резервного клиента не получена — прокси на ней не проверен")
}

// MARK: - 5b. Что реально звучит в плеере на файле YouTube

/// «Прослушка» после микшера: сколько кадров звука прошло, громкость и где это место на шкале файла
final class AudioMeter {
    let lock = NSLock()
    var frames = 0
    var energy: Double = 0
    var samples = 0
    var sourceStart: Double = -1

    func reset() {
        lock.lock(); frames = 0; energy = 0; samples = 0; sourceStart = -1; lock.unlock()
    }

    func snapshot() -> (frames: Int, rms: Double, source: Double) {
        lock.lock(); defer { lock.unlock() }
        return (frames, samples > 0 ? (energy / Double(samples)).squareRoot() : 0, sourceStart)
    }
}

func attachMeter(to item: AVPlayerItem, track: AVAssetTrack) -> AudioMeter? {
    let meter = AudioMeter()
    var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: Unmanaged.passRetained(meter).toOpaque(),
        init: { _, clientInfo, storageOut in
            storageOut.pointee = clientInfo
        },
        finalize: nil,
        prepare: nil,
        unprepare: nil,
        process: { tap, frameCount, _, bufferList, framesOut, flagsOut in
            var range = CMTimeRange()
            let status = MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, &range, framesOut)
            guard status == noErr else { return }
            let meter = Unmanaged<AudioMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            var energy: Double = 0
            var count = 0
            for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
                guard let data = buffer.mData else { continue }
                let values = data.assumingMemoryBound(to: Float.self)
                let total = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                for index in 0..<total {
                    energy += Double(values[index] * values[index])
                }
                count += total
            }
            meter.lock.lock()
            meter.frames += Int(framesOut.pointee)
            meter.energy += energy
            meter.samples += count
            if range.start.isNumeric { meter.sourceStart = range.start.seconds }
            meter.lock.unlock()
        }
    )
    var tap: MTAudioProcessingTap?
    guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
          let created = tap else { return nil }
    let parameters = AVMutableAudioMixInputParameters(track: track)
    parameters.audioTapProcessor = created
    let mix = AVMutableAudioMix()
    mix.inputParameters = [parameters]
    item.audioMix = mix
    return meter
}

/// Где на шкале файла есть звук: перематываем 1:1 и «×2» и слушаем по 4 секунды
@MainActor
func probeTimeline(_ remote: URL, name: String) async {
    let durText = URLComponents(url: remote, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "dur" }?.value ?? ""
    guard let dur = Double(durText), dur > 20 else {
        warn("[\(name)] в ссылке нет dur — прослушка пропущена")
        return
    }
    let partial = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(name).part")
    let local = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(name).m4a")
    try? FileManager.default.removeItem(at: local)
    guard await RangedDownloader.download(from: remote, to: partial),
          (try? FileManager.default.moveItem(at: partial, to: local)) != nil else {
        warn("[\(name)] файл для прослушки не скачался")
        return
    }
    defer { try? FileManager.default.removeItem(at: local) }

    let asset = AVURLAsset(url: local)
    guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
        warn("[\(name)] нет звуковой дорожки")
        return
    }
    let fileDuration = (try? await asset.load(.duration))?.seconds ?? 0
    let item = AVPlayerItem(asset: asset)
    guard let meter = attachMeter(to: item, track: track) else {
        warn("[\(name)] прослушку (MTAudioProcessingTap) создать не удалось")
        return
    }
    let player = AVPlayer(playerItem: item)
    player.automaticallyWaitsToMinimizeStalling = false
    player.play()
    _ = await waitUntil(timeout: 15) { item.status != .unknown }
    guard item.status == .readyToPlay else {
        warn("[\(name)] плеер не готов: \(item.error?.localizedDescription ?? "")")
        return
    }
    print(String(format: "   [%@] настоящая длина %.0f с, файл «длится» %.0f с", name, dur, fileDuration))
    for (label, target) in [("с начала", 0.0), ("45% звука, 1:1", dur * 0.45), ("75% звука, 1:1", dur * 0.75), ("75% звука, ×2", dur * 1.5), ("95% файла", fileDuration * 0.95)] {
        _ = await item.seek(to: CMTime(seconds: target, preferredTimescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        _ = await waitUntil(timeout: 1) { false }
        meter.reset()
        let clockStart = player.currentTime().seconds
        _ = await waitUntil(timeout: 4) { false }
        let snap = meter.snapshot()
        let clockEnd = player.currentTime().seconds
        print(String(format: "   [%@] %@: перемотка на %.0f с → часы %.1f→%.1f с, звука %.1f с, громкость %.4f, место на шкале файла %.1f с",
                     name, label, target, clockStart, clockEnd, Double(snap.frames) / 44100.0, snap.rms, snap.source))
    }
    player.pause()
}

section("Звук плеера на файле YouTube (прослушка)")
if let url = await audioURL(for: "dQw4w9WgXcQ") {
    await probeTimeline(url, name: "YouTubeKit")
} else {
    warn("Ссылка не получена — прослушка пропущена")
}

// MARK: - 5c. Мгновенный старт следующего трека: открыть заранее и загрузить начало (preroll)

/// Через сколько секунд после play() реально пошло время трека
@MainActor
func secondsToSound(_ player: AVPlayer) async -> Double? {
    let started = Date()
    player.play()
    let advanced = await waitUntil(timeout: 20) { player.currentTime().seconds > 0.15 }
    player.pause()
    return advanced ? Date().timeIntervalSince(started) : nil
}

@MainActor
func probeWarmStart(_ remote: URL) async {
    // Холодный старт: как раньше при «вперёд» — элемент создаётся в момент нажатия
    let cold = AVPlayer(url: remote)
    cold.automaticallyWaitsToMinimizeStalling = false
    let coldTime = await secondsToSound(cold)
    cold.replaceCurrentItem(with: nil)

    // Заранее: отдельный беззвучный плеер, дождались готовности и загрузили начало
    let item = AVPlayerItem(asset: AVURLAsset(url: remote))
    let warm = AVPlayer(playerItem: item)
    warm.automaticallyWaitsToMinimizeStalling = false
    warm.isMuted = true
    _ = await waitUntil(timeout: 15) { warm.status != .unknown }
    guard warm.status == .readyToPlay else {
        warn("Прогрев: плеер не готов — \(warm.error?.localizedDescription ?? "")")
        return
    }
    let prerolled: Bool = await withCheckedContinuation { continuation in
        warm.preroll(atRate: 1.0) { finished in continuation.resume(returning: finished) }
    }
    _ = await waitUntil(timeout: 1) { false }
    let warmTime = await secondsToSound(warm)
    warm.replaceCurrentItem(with: nil)

    let coldText = coldTime.map { String(format: "%.2f с", $0) } ?? "не заиграл"
    let warmText = warmTime.map { String(format: "%.2f с", $0) } ?? "не заиграл"
    print("   до звука: без подготовки \(coldText), открыт заранее (preroll \(prerolled ? "готов" : "частично")) \(warmText)")
    if coldTime == nil && warmTime == nil {
        // Ссылка резервного клиента напрямую в AVPlayer не играет (в приложении она скачивается целиком)
        warn("Прогрев: ссылка не играет в AVPlayer напрямую — замер пропущен")
        return
    }
    check(warmTime.map { $0 < 1.0 } ?? false, "Заранее открытый трек начинает играть меньше чем за 1 с", warmText)
}

section("Мгновенный старт следующего трека")
if let url = await audioURL(for: "dQw4w9WgXcQ") {
    // Как в приложении: ссылку быстрого пути плеер открывает через локальный прокси
    let playable = service.requiresDownloadBeforePlayback(url) ? await StreamProxy.shared.localURL(for: url) : url
    if let playable = playable {
        await probeWarmStart(playable)
    } else {
        warn("Прокси не открыл ссылку — замер старта пропущен")
    }
} else {
    warn("Ссылка не получена — замер старта пропущен")
}

// Скорость получения ссылки: быстрый путь (/player клиента IOS) против YouTubeKit (страница видео + расшифровка)
section("Скорость получения ссылки")
do {
    let fastStart = Date()
    let fast = await service.fallbackAudioURL(for: "dQw4w9WgXcQ")
    let fastTime = Date().timeIntervalSince(fastStart)
    let kitStart = Date()
    let kitStreams = try? await YouTube(videoID: "dQw4w9WgXcQ").streams
    let kitTime = Date().timeIntervalSince(kitStart)
    print(String(format: "   быстрый путь: %.2f с (%@), YouTubeKit: %.2f с (%@)",
                 fastTime, fast == nil ? "нет ссылки" : "есть ссылка",
                 kitTime, (kitStreams?.isEmpty ?? true) ? "нет потоков" : "\(kitStreams?.count ?? 0) потоков"))
    if fast == nil { warn("Быстрый путь не дал ссылку на раннере — в приложении сработает YouTubeKit") }
}

// Запомненная программа плеера: ссылка должна приходить быстро, а файл — отдаваться целиком
section("Запомненная программа плеера")
do {
    print(String(format: "   подготовка программы (один раз на несколько дней): %.2f с", programSeconds))
    var times: [Double] = []
    var link: URL?
    for _ in 0..<3 {
        let started = Date()
        link = await YouTubeLinks.shared.audioURL(for: "dQw4w9WgXcQ", timeout: 20)
        times.append(Date().timeIntervalSince(started))
        if link == nil { break }
    }
    print("   ссылка, 3 раза подряд: " + times.map { String(format: "%.2f с", $0) }.joined(separator: ", "))
    let kitStart = Date()
    let kit = try? await YouTube(videoID: "dQw4w9WgXcQ").streams
    print(String(format: "   для сравнения YouTubeKit: %.2f с", Date().timeIntervalSince(kitStart)))
    if let link = link {
        let deep = await rangeProbe(link, offset: 1_572_864, length: 65_536)
        check(deep.status == 206 && deep.bytes == 65_536, "Сервер отдаёт файл дальше первого мегабайта", "HTTP \(deep.status)")
        let partial = FileManager.default.temporaryDirectory.appendingPathComponent("links-full.part")
        let finished = await RangedDownloader.download(from: link, to: partial)
        let size = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? 0
        check(finished && size > 0 && size == deep.total, "Файл по быстрой ссылке скачан целиком",
              "скачано \(size) из \(deep.total ?? -1)")
        try? FileManager.default.removeItem(at: partial)
        let playable = (try? await AVURLAsset(url: link).load(.isPlayable)) ?? false
        check(playable, "Плеер открывает быструю ссылку напрямую")
    } else if kit?.isEmpty == false {
        check(false, "Быстрая ссылка получена", "YouTubeKit ссылку даёт, а запомненная программа — нет")
    } else {
        warn("Ссылку не дал ни новый путь, ни YouTubeKit — YouTube закрыт для раннера, сравнить нельзя")
    }
    // В странах ЕС вместо страницы ролика приходит вопрос о cookie, и адрес программы берётся из скрипта для сайтов.
    // Отсюда этого не видно, поэтому запасной адрес проверяем отдельно
    let path = await YouTubeLinks.widgetPath() ?? ""
    var spare = URLRequest(url: URL(string: "https://www.youtube.com" + path)!)
    spare.httpMethod = "HEAD"
    let status = ((try? await URLSession.shared.data(for: spare))?.1 as? HTTPURLResponse)?.statusCode ?? 0
    check(!path.isEmpty && status == 200, "Программа плеера есть и по запасному адресу", "\(path.isEmpty ? "в iframe_api его нет" : path), HTTP \(status)")
}

// Одной и той же песне YouTube то назначает рекламу, то нет, и заказать её нельзя — поэтому ссылку с рекламой и ссылку,
// по которой отдают только начало файла, изображает поддельный сервер
final class FakeVideoServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "googlevideo.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func number(_ name: String) -> Double { items.first { $0.name == name }?.value.flatMap { Double($0) } ?? 0 }
        let range = (request.value(forHTTPHeaderField: "Range") ?? "").dropFirst("bytes=".count)
        let offset = range.split(separator: "-").first.flatMap { Double($0) } ?? 0
        let isServed = Date().timeIntervalSinceReferenceDate >= number("opens") && offset < number("served")
        guard let response = HTTPURLResponse(url: url, statusCode: isServed ? 206 : 403, httpVersion: "HTTP/1.1", headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(count: isServed ? 2 : 0))
        client?.urlProtocolDidFinishLoading(self)
    }
}

section("Ссылка: реклама перед песней и неполный файл")
do {
    URLProtocol.registerClass(FakeVideoServer.self)
    defer { URLProtocol.unregisterClass(FakeVideoServer.self) }
    func link(opensIn seconds: Double = 0, served: Int = 4_000_000) -> URL {
        let opens = Date().addingTimeInterval(seconds).timeIntervalSinceReferenceDate
        return URL(string: "https://googlevideo.test/audio?clen=4000000&served=\(served)&opens=\(opens)")!
    }
    let whole = await YouTubeLinks.servesWholeFile(link())
    check(whole == true, "Файл отдают до конца — ссылка годится")
    let partial = await YouTubeLinks.servesWholeFile(link(served: 1_048_576))
    check(partial == false, "Отдают только первый мегабайт — ссылка не годится")
    let started = Date()
    let opened = await YouTubeLinks.waitUntilOpen(link(opensIn: 2.5), until: started.addingTimeInterval(4), asksEarly: true)
    let waited = Date().timeIntervalSince(started)
    check(opened && waited >= 2.4 && waited < 3.9, "Реклама: песня начинается, как только YouTube открыл ссылку",
          String(format: "ссылка открылась через 2,5 с, дождались: %@ за %.1f с", opened ? "да" : "нет", waited))
    let closed = await YouTubeLinks.waitUntilOpen(link(opensIn: 60), until: Date().addingTimeInterval(1), asksEarly: true)
    check(!closed, "Ссылка закрыта и после рекламы — плееру её не отдаём")

    service.noteRefusal("LOGIN_REQUIRED: Sign in to confirm you’re not a bot", for: "selftest")
    service.noteCutLink(of: "IOS", for: "selftest")
    check(SoundRefusal.isWholeNetwork(service.lastExtractionFailureReason(for: "selftest")), "Отказ всей сети не заслоняет ссылка с началом файла")
}

// MARK: - 6. Объединение одновременных запросов

section("Параллельные запросы")
if let dedupeId = videoIds.first {
    service.invalidateStreamCache(for: dedupeId)
    async let a = audioURL(for: dedupeId)
    async let b = audioURL(for: dedupeId)
    async let c = audioURL(for: dedupeId)
    let results = await [a, b, c]
    check(results.allSatisfy { $0 != nil } && Set(results.compactMap { $0 }).count == 1,
          "3 одновременных запроса получают одну и ту же ссылку")
}

// MARK: - 7. Большие файлы: целиком кусками и глубокие смещения

section("Большие файлы")

// 7a. Файл целиком кусками — как скачивает приложение. Размер должен совпасть с Content-Range.
if let url = await audioURL(for: "dQw4w9WgXcQ") {
    let probe = await rangeProbe(url, offset: 0, length: 1)
    let partial = FileManager.default.temporaryDirectory.appendingPathComponent("yt-full.part")
    let started = Date()
    let finished = await RangedDownloader.download(from: url, to: partial)
    let elapsed = max(Date().timeIntervalSince(started), 0.01)
    let size = (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? 0
    check(finished, "Ссылка YouTubeKit скачивается целиком кусками")
    if let total = probe.total {
        check(size == total, "Скачанный файл совпадает по размеру с Content-Range", "скачано \(size) из \(total)")
    } else {
        warn("Сервер не вернул Content-Range — полный размер не сверен")
    }
    print("   \(size / 1024) КБ за \(String(format: "%.1f", elapsed)) с (\(Int(Double(size) / 1024 / elapsed)) КБ/с)")
    try? FileManager.default.removeItem(at: partial)
} else {
    warn("Не удалось получить ссылку YouTubeKit для проверки скачивания целиком")
}

// 7b. Длинный ролик (> 30 мин): читается ли он с глубоких смещений и как быстро идёт один запрос
// Сбрасываем прошлую выдачу, иначе ожидание завершится сразу со старыми результатами
await MainActor.run { service.tracks = [] }
service.search(query: "1 hour piano music")
_ = await waitUntil(timeout: 25) { !service.tracks.isEmpty || service.errorMessage != nil }
let longCandidates = service.tracks.filter { $0.duration > 1800 }.prefix(5)
print("   результатов поиска: \(service.tracks.count), длинных (> 30 мин): \(longCandidates.count)")

var longChecked = false
for candidate in longCandidates {
    guard let url = await audioURL(for: candidate.id) else {
        let reason = service.lastExtractionFailureReason(for: candidate.id) ?? "ссылка не получена"
        warn("[\(candidate.id)] длинный ролик (\(candidate.duration / 60) мин) недоступен для раннера: \(reason)")
        continue
    }
    longChecked = true
    print("   длинный ролик: \(candidate.title) [\(candidate.id), \(candidate.duration / 60) мин]")

    let head = await rangeProbe(url, offset: 0, length: 1_048_576)
    check([200, 206].contains(head.status), "[\(candidate.id)] начало файла отдаётся", "HTTP \(head.status)")
    let total = head.total ?? 0
    print("   размер файла: \(total / 1_048_576) МБ")

    if total > 6_000_000 {
        for (name, offset) in [("середина", total / 2), ("конец", total - 1_048_576)] {
            let deep = await rangeProbe(url, offset: offset, length: 1_048_576)
            check(deep.status == 206 && deep.bytes > 0,
                  "[\(candidate.id)] \(name) файла (смещение \(offset / 1_048_576) МБ) читается кусками",
                  "HTTP \(deep.status)")
        }
    }

    // Скорость: один запрос на весь файл против последовательных кусков по 1 МБ, по 6 секунд
    let single = await measureSingleRequest(url, seconds: 6)
    print("   один запрос на весь файл: HTTP \(single.status), \(single.kbps) КБ/с")

    var rangedBytes = 0
    let rangedStarted = Date()
    var offset: Int64 = 0
    while Date().timeIntervalSince(rangedStarted) < 6 {
        let chunk = await rangeProbe(url, offset: offset, length: 1_048_576)
        if chunk.status != 206 { break }
        rangedBytes += chunk.bytes
        offset += Int64(chunk.bytes)
    }
    let rangedElapsed = max(Date().timeIntervalSince(rangedStarted), 0.01)
    let rangedKbps = Int(Double(rangedBytes) / 1024 / rangedElapsed)
    print("   куски по 1 МБ: \(rangedKbps) КБ/с")
    check(rangedBytes > 0, "[\(candidate.id)] последовательные куски по 1 МБ работают", "получено \(rangedBytes) байт")
    if single.kbps * 2 < rangedKbps {
        warn("[\(candidate.id)] один запрос в \(rangedKbps / max(single.kbps, 1)) раза медленнее кусков — подтверждена проблема с большими файлами")
    }
    break
}
if !longChecked {
    if longCandidates.isEmpty {
        warn("В выдаче нет длинных роликов — проверка длинных файлов не выполнена")
    } else {
        warn("Ни один длинный ролик не удалось проверить: YouTube требует подтверждения «не бот» для IP раннера")
    }
}

// MARK: - 7a. Одинаковая громкость: обработка звука приложения (AudioLevelMeter) на настоящем AVPlayer

/// Тон 440 Гц заданной амплитуды, 16 с, Float32 стерео — как его видит обработка звука
func makeTone(name: String, amplitude: Float) -> URL? {
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2) else { return nil }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tone-\(name).caf")
    try? FileManager.default.removeItem(at: url)
    let frames = AVAudioFrameCount(44_100 * 16)
    guard let file = try? AVAudioFile(forWriting: url, settings: format.settings),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
          let channels = buffer.floatChannelData else { return nil }
    buffer.frameLength = frames
    for channel in 0..<2 {
        for index in 0..<Int(frames) {
            channels[channel][index] = amplitude * sinf(2 * .pi * 440 * Float(index) / 44_100)
        }
    }
    guard (try? file.write(from: buffer)) != nil else { return nil }
    return url
}

@MainActor
func probeNormalization() async {
    UserDefaults.standard.removeObject(forKey: "trackLoudness")
    var players: [AVPlayer] = []
    var sawLevel = false
    for (name, amplitude) in [("loud", Float(0.9)), ("quiet", Float(0.05))] {
        guard let url = makeTone(name: name, amplitude: amplitude) else {
            warn("Тестовый тон «\(name)» не создан")
            return
        }
        let item = AVPlayerItem(url: url)
        AudioLevelMeter.shared.attach(to: item, trackID: "smoke-\(name)")
        let player = AVPlayer(playerItem: item)
        players.append(player)
        player.play()
        _ = await waitUntil(timeout: 10) { item.status != .unknown }
        guard item.status == .readyToPlay else {
            warn("Тон «\(name)» не открылся: \(item.error?.localizedDescription ?? "")")
            return
        }
        // ~12 с звука: обработке нужно ≥ 8 с, чтобы запомнить громкость
        for _ in 0..<24 {
            _ = await waitUntil(timeout: 0.5) { false }
            if AudioLevelMeter.shared.level != nil { sawLevel = true }
        }
        player.pause()
    }
    // Следующее подключение сохраняет громкость прошлых треков
    if let url = makeTone(name: "flush", amplitude: 0.1) {
        AudioLevelMeter.shared.attach(to: AVPlayerItem(url: url), trackID: "smoke-flush")
    }
    let stored = UserDefaults.standard.dictionary(forKey: "trackLoudness") as? [String: Float] ?? [:]
    let loud = stored["smoke-loud"]
    let quiet = stored["smoke-quiet"]
    // Синус амплитуды A: средний уровень 20·log10(A/√2) → громкий ≈ −3,9 дБ, тихий ≈ −29 дБ
    print("   измерено: громкий \(loud.map { String(format: "%.1f", $0) } ?? "—") дБ, тихий \(quiet.map { String(format: "%.1f", $0) } ?? "—") дБ")
    check(sawLevel, "Обработка звука получает звук плеера (полоса «играет»)", "уровень ни разу не пришёл")
    check(loud.map { $0 > -6 && $0 < -2 } ?? false, "Громкость громкого трека измерена верно (≈ −3,9 дБ)", "\(loud.map { "\($0)" } ?? "нет")")
    check(quiet.map { $0 > -32 && $0 < -26 } ?? false, "Громкость тихого трека измерена верно (≈ −29 дБ)", "\(quiet.map { "\($0)" } ?? "нет")")
    _ = players
}

section("Одинаковая громкость (обработка звука)")
await probeNormalization()

// MARK: - 7b. Эквалайзер: фильтры приложения (EqualizerDSP) на синусе

/// Во сколько дБ эквалайзер меняет синус частоты `frequency` (вместе с общим снижением громкости).
/// Кусками по 1024 отсчёта, как в обработке звука; меряем последние 0,5 с из 2,5 (полосы уже доехали)
func equalizerResponse(gains: [Float], frequency: Float, enabled: Bool = true, sampleRate: Double = 44_100) -> Float {
    let parameters = EqualizerParameters()
    parameters.set(enabled: enabled, gains: gains)
    let dsp = EqualizerDSP(parameters: parameters)
    let block = 1024
    var buffer = [Float](repeating: 0, count: block * 2)
    var phase: Double = 0
    let step = 2 * Double.pi * Double(frequency) / sampleRate
    let blocks = Int(sampleRate * 2.5) / block
    let measureFrom = blocks - Int(sampleRate * 0.5) / block
    var inEnergy: Double = 0
    var outEnergy: Double = 0
    for index in 0..<blocks {
        // Стерео, чередующиеся отсчёты (L R L R …)
        for frame in 0..<block {
            let value = 0.25 * Float(sin(phase))
            buffer[frame * 2] = value
            buffer[frame * 2 + 1] = value
            phase += step
        }
        if index >= measureFrom {
            for value in buffer { inEnergy += Double(value * value) }
        }
        let gain = dsp.beginBlock(frames: block, sampleRate: sampleRate)
        buffer.withUnsafeMutableBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            dsp.process(base, frames: block, stride: 2, channel: 0)
            dsp.process(base + 1, frames: block, stride: 2, channel: 1)
        }
        if index >= measureFrom {
            let scale = gain?.end ?? 1
            for value in buffer { outEnergy += Double(value * scale * value * scale) }
        }
    }
    return Float(10 * log10(max(outEnergy, 1e-20) / max(inEnergy, 1e-20)))
}

@MainActor
func probeEqualizer() async {
    func text(_ value: Float) -> String { String(format: "%+.1f дБ", value) }
    let bass = EQPreset.preset(id: "bass")?.gains ?? EQBands.flat
    let treble = EQPreset.preset(id: "treble")?.gains ?? EQBands.flat
    var single = EQBands.flat
    single[5] = 6 // 1 кГц +6

    let flat = equalizerResponse(gains: EQBands.flat, frequency: 1000)
    let off = equalizerResponse(gains: bass, frequency: 64, enabled: false)
    let singleAt1k = equalizerResponse(gains: single, frequency: 1000)
    let singleAt125 = equalizerResponse(gains: single, frequency: 125)
    let bassAt64 = equalizerResponse(gains: bass, frequency: 64)
    let bassAt4k = equalizerResponse(gains: bass, frequency: 4000)
    let trebleAt8k = equalizerResponse(gains: treble, frequency: 8000)
    let trebleAt100 = equalizerResponse(gains: treble, frequency: 100)
    let lowRateTop = equalizerResponse(gains: treble, frequency: 9000, sampleRate: 22_050)
    print("   ровно: \(text(flat)), выкл: \(text(off)); 1K +6: на 1 кГц \(text(singleAt1k)), на 125 Гц \(text(singleAt125))")
    print("   «Больше басов»: 64 Гц \(text(bassAt64)), 4 кГц \(text(bassAt4k)); «Больше высоких»: 8 кГц \(text(trebleAt8k)), 100 Гц \(text(trebleAt100)); поток 22 кГц: \(text(lowRateTop))")
    check(abs(flat) < 0.1, "Эквалайзер «Ровно» звук не меняет", text(flat))
    check(abs(off) < 0.1, "Выключенный эквалайзер звук не меняет", text(off))
    // +6 на своей частоте и −3 общего снижения (половина самого сильного подъёма)
    check(abs(singleAt1k - 3) < 0.4, "Полоса 1K +6 дБ даёт +6 на 1 кГц (с общим −3 против хрипа)", text(singleAt1k))
    check(abs(singleAt125 + 3) < 0.5, "Полоса 1K не трогает басы (125 Гц — только общее −3)", text(singleAt125))
    check(bassAt64 > 3, "«Больше басов» поднимает басы", text(bassAt64))
    check(abs(bassAt4k + 3) < 0.7, "«Больше басов» не трогает верх (4 кГц — только общее −3)", text(bassAt4k))
    check(trebleAt8k > 1.5, "«Больше высоких» поднимает верх", text(trebleAt8k))
    check(abs(trebleAt100 + 2.75) < 0.7, "«Больше высоких» не трогает басы", text(trebleAt100))
    check(lowRateTop.isFinite && abs(lowRateTop) < 12, "Эквалайзер устойчив на потоке 22 кГц (полоса 16K у предела частоты)", text(lowRateTop))
}

section("Эквалайзер (обработка звука)")
await probeEqualizer()

// MARK: - 8. Эфирное радио: каталог Radio Browser и живой поток (как LiveRadio в приложении)

typealias RadioStream = (name: String, url: String, codec: String)

func radioBrowserStations(tag: String?, country: String?) async -> (mirror: String, records: [[String: Any]])? {
    let mirrors = [
        "https://de1.api.radio-browser.info",
        "https://de2.api.radio-browser.info",
        "https://nl1.api.radio-browser.info",
        "https://fi1.api.radio-browser.info",
        "https://at1.api.radio-browser.info"
    ]
    for mirror in mirrors {
        guard var components = URLComponents(string: mirror + "/json/stations/search") else { continue }
        var items = [
            URLQueryItem(name: "order", value: "clickcount"),
            URLQueryItem(name: "reverse", value: "true"),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "limit", value: "80")
        ]
        if let tag = tag { items.append(URLQueryItem(name: "tag", value: tag)) }
        if let country = country { items.append(URLQueryItem(name: "countrycode", value: country)) }
        components.queryItems = items
        guard let url = components.url else { continue }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("CloudPlayer-iOS/1.0", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let records = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]] else {
            print("   зеркало \(mirror) не ответило")
            continue
        }
        return (mirror, records)
    }
    return nil
}

func playableStreams(_ records: [[String: Any]]) -> [RadioStream] {
    var seen = Set<String>()
    return records.compactMap { record -> RadioStream? in
        guard let name = (record["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let resolved = (record["url_resolved"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (record["url"] as? String ?? "")
        let codec = (record["codec"] as? String ?? "").uppercased()
        guard !resolved.isEmpty,
              codec.contains("MP3") || codec.contains("AAC") || resolved.contains(".m3u8"),
              seen.insert(name.lowercased()).inserted else { return nil }
        return (name, resolved, codec)
    }
}

/// «Что сейчас звучит» из потока (ICY StreamTitle и т. п.)
final class RadioMetadataCollector: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    var titles: [String] = []

    func metadataOutput(_ output: AVPlayerItemMetadataOutput,
                        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        for group in groups {
            for item in group.items {
                if let value = item.stringValue {
                    titles.append("\(item.identifier?.rawValue ?? "?") = \(value)")
                }
            }
        }
    }
}

@MainActor
func probeLiveStream(_ stream: RadioStream) async -> Bool {
    guard let url = URL(string: stream.url) else { return false }
    let item = AVPlayerItem(url: url)
    let collector = RadioMetadataCollector()
    let output = AVPlayerItemMetadataOutput(identifiers: nil)
    output.setDelegate(collector, queue: .main)
    item.add(output)
    let player = AVPlayer(playerItem: item)
    player.volume = 0
    player.play()
    _ = await waitUntil(timeout: 15) { item.status != .unknown }
    guard item.status == .readyToPlay else {
        print("   «\(stream.name)» [\(stream.codec)] не открылся: \(item.error?.localizedDescription ?? "таймаут") — \(stream.url)")
        player.pause()
        return false
    }
    let start = player.currentTime().seconds
    _ = await waitUntil(timeout: 8) { false }
    let advanced = player.currentTime().seconds - start
    player.pause()
    let duration = item.duration.seconds
    let titles = collector.titles.prefix(3).joined(separator: "; ")
    print(String(format: "   «%@» [%@]: за 8 с эфира прошло %.1f с, длительность %@, метаданные: %@",
                 stream.name, stream.codec, advanced, duration.isFinite ? String(format: "%.0f с", duration) : "бесконечная",
                 titles.isEmpty ? "нет" : titles))
    return advanced > 2
}

section("Эфирное радио (Radio Browser)")
var liveCandidates: [RadioStream] = []
for (title, tag, country) in [("Рок", "rock", nil), ("Русское", nil, "RU"), ("Армения", nil, "AM"), ("Техно", "techno", nil), ("Тех-хаус", "tech house", nil)] as [(String, String?, String?)] {
    let response = await radioBrowserStations(tag: tag, country: country)
    let streams = playableStreams(response?.records ?? [])
    let detail = "\(streams.count) станций MP3/AAC, зеркало: \(response?.mirror ?? "ни одно не ответило")"
    if country == "AM" || tag == "tech house" {
        if streams.count < 3 { warn("Эфир «\(title)»: мало станций — \(detail)") } else { print("   «\(title)»: \(detail)") }
    } else {
        check(streams.count >= 5, "Эфир «\(title)»: станции найдены", detail)
    }
    print("   примеры: " + streams.prefix(5).map { "\($0.name) [\($0.codec)]" }.joined(separator: ", "))
    liveCandidates.append(contentsOf: streams.prefix(3))
}
// Жанр «Кавказ» ищет по названию станции (как LiveRadio в приложении)
do {
    var caucasus: [RadioStream] = []
    var seen = Set<String>()
    for name in ["Кавказ", "Kavkaz", "Caucasus"] {
        guard let mirror = ["https://de1.api.radio-browser.info", "https://de2.api.radio-browser.info"].first,
              var components = URLComponents(string: mirror + "/json/stations/search") else { continue }
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "order", value: "clickcount"),
            URLQueryItem(name: "reverse", value: "true"),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "limit", value: "80")
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 10
        request.setValue("CloudPlayer-iOS/1.0", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              let records = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]] else { continue }
        for stream in playableStreams(records) where seen.insert(stream.name.lowercased()).inserted {
            caucasus.append(stream)
        }
    }
    let hit = caucasus.first { $0.name.lowercased().contains("кавказ хит") || $0.name.lowercased().contains("kavkaz hit") }
    print("   «Кавказ»: \(caucasus.count) станций — " + caucasus.prefix(10).map { "\($0.name) [\($0.codec)]" }.joined(separator: ", "))
    if caucasus.isEmpty {
        warn("Эфир «Кавказ»: по названию ничего не нашлось")
    } else {
        check(true, "Эфир «Кавказ»: станции найдены")
    }
    if let hit = hit {
        print("   «Кавказ Хит» есть и в каталоге: \(hit.name) — \(hit.url)")
    }
    // Кавказский шансон: такие станции жанр «Кавказ» ставит сразу после «Кавказ Хит»
    let chansonWords = ["шансон", "chanson", "shanson", "душа кавказа"]
    let chanson = caucasus.filter { stream in chansonWords.contains { stream.name.lowercased().contains($0) } }
    print("   кавказский шансон в «Кавказ»: " + (chanson.isEmpty ? "нет" : chanson.map { "\($0.name) — \($0.url)" }.joined(separator: " | ")))
    var chansonPlays = 0
    for stream in chanson.prefix(3) {
        if await probeLiveStream(stream) { chansonPlays += 1 }
    }
    if chanson.isEmpty {
        warn("Эфир «Кавказ»: станций кавказского шансона в каталоге не нашлось")
    } else {
        check(chansonPlays >= 1, "Эфир «Кавказ»: кавказский шансон играет", "играет \(chansonPlays) из \(min(chanson.count, 3))")
    }
}

// Разведка: кавказский шансон под другими названиями (Дагестан, Чечня, Осетия…) — по названию и тегам
func radioBrowserSearch(_ items: [URLQueryItem]) async -> [[String: Any]] {
    guard var components = URLComponents(string: "https://de1.api.radio-browser.info/json/stations/search") else { return [] }
    components.queryItems = items + [
        URLQueryItem(name: "order", value: "clickcount"),
        URLQueryItem(name: "reverse", value: "true"),
        URLQueryItem(name: "hidebroken", value: "true"),
        URLQueryItem(name: "limit", value: "150")
    ]
    guard let url = components.url else { return [] }
    var request = URLRequest(url: url)
    request.timeoutInterval = 10
    request.setValue("CloudPlayer-iOS/1.0", forHTTPHeaderField: "User-Agent")
    guard let result = try? await URLSession.shared.data(for: request),
          let records = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]] else { return [] }
    return records
}

do {
    let regions = ["кавказ", "kavkaz", "caucas", "дагест", "dagest", "чечен", "chechen", "грозн", "groz", "ингуш", "ingush",
                   "осет", "osset", "alania", "алания", "абхаз", "abkhaz", "кабард", "kabard", "адыг", "adyg", "карача",
                   "karach", "балкар", "balkar", "черкес", "cherkes", "circass", "махачкал", "makhach", "нальчик", "nalchik",
                   "владикав", "vladikav", "армян", "armen", "ереван", "yerevan", "грузин", "georgian", "тбилис", "tbilis",
                   "азер", "azer", "баку", "baku"]
    var found: [String: (url: String, codec: String, tags: String)] = [:]
    let queries: [(String, String)] = [("name", "шансон"), ("name", "chanson"), ("name", "shanson"),
                                       ("tag", "кавказ"), ("tag", "kavkaz"), ("tag", "caucas"), ("tag", "шансон"), ("tag", "chanson")]
    for (field, value) in queries {
        let records = await radioBrowserSearch([URLQueryItem(name: field, value: value)])
        for record in records {
            let name = (record["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tags = record["tags"] as? String ?? ""
            let text = (name + " " + tags).lowercased()
            guard !name.isEmpty, regions.contains(where: { text.contains($0) }) else { continue }
            let resolved = (record["url_resolved"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (record["url"] as? String ?? "")
            found[name] = (resolved, (record["codec"] as? String ?? "?").uppercased(), tags)
        }
        print("   поиск \(field)=«\(value)»: \(records.count) станций")
    }
    let listed = found.sorted { $0.key < $1.key }
    print("   кандидаты кавказского шансона: \(listed.count)")
    for entry in listed.prefix(40) {
        print("     • \(entry.key) [\(entry.value.codec)] {\(entry.value.tags.prefix(80))} \(entry.value.url)")
    }
    let chansonLike = listed.filter { entry in
        let text = (entry.key + " " + entry.value.tags).lowercased()
        let codec = entry.value.codec
        return ["шансон", "chanson", "shanson"].contains(where: { text.contains($0) })
            && (codec.contains("MP3") || codec.contains("AAC") || entry.value.url.contains(".m3u8"))
    }
    for entry in chansonLike.prefix(5) {
        _ = await probeLiveStream((entry.key, entry.value.url, entry.value.codec))
    }
}

// «Радио Кавказ Хит» встроена в приложение (LiveStation.kavkazHit, поток с kavkazhit.com) — поток должен играть
do {
    let kavkazHit: RadioStream = ("Радио Кавказ Хит", "https://kavkazhit.hostingradio.ru:8017/kavkazhit96.mp3", "MP3")
    let plays = await probeLiveStream(kavkazHit)
    check(plays, "Эфир: «Радио Кавказ Хит» (встроенная станция) играет", kavkazHit.url)
}

var livePlayed = 0
var liveTried = 0
for stream in liveCandidates.prefix(6) {
    liveTried += 1
    if await probeLiveStream(stream) { livePlayed += 1 }
}
check(livePlayed >= 1, "Эфир: живой поток открывается и играет в AVPlayer", "играет \(livePlayed) из \(liveTried)")
if livePlayed < liveTried {
    warn("Эфир: не открылось станций — \(liveTried - livePlayed) из \(liveTried) (в приложении «вперёд» переключит на следующую)")
}

// MARK: - Итог

let summary = failures.isEmpty
    ? "✅ Все проверки пройдены (предупреждений: \(warnings.count))"
    : "❌ Провалено проверок: \(failures.count) из \(reportLines.filter { $0.hasPrefix("✅") || $0.hasPrefix("❌") }.count)"
print("\n\(summary)")

if let summaryPath = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"] {
    let markdown = "## YouTube smoke test\n\n\(summary)\n" + reportLines.joined(separator: "\n") + "\n"
    if let handle = FileHandle(forWritingAtPath: summaryPath) {
        handle.seekToEndOfFile()
        handle.write(Data(markdown.utf8))
        try? handle.close()
    }
}

exit(failures.isEmpty ? 0 : 1)
