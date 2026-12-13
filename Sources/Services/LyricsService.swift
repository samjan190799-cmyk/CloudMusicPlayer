import Foundation

/// Строка текста с временем начала (секунды от начала песни)
struct LyricLine: Identifiable, Equatable, Codable {
    let id: Int
    let time: Double
    let text: String
}

/// Текст песни: построчно с таймкодами (караоке) и/или обычным текстом
struct Lyrics: Equatable, Codable {
    let synced: [LyricLine]
    let plain: String?
    let instrumental: Bool

    var hasContent: Bool {
        instrumental || !synced.isEmpty || !(plain ?? "").isEmpty
    }

    /// Индекс строки, которая звучит в момент `time`
    func lineIndex(at time: Double) -> Int? {
        guard !synced.isEmpty, time >= synced[0].time - 0.3 else { return nil }
        var low = 0
        var high = synced.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if synced[mid].time <= time + 0.3 {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }
}

/// Тексты песен из открытой базы LRCLIB (lrclib.net): без ключа, с таймкодами.
/// Apple Music тексты сторонним приложениям не отдаёт, поэтому берём отсюда.
actor LyricsService {
    static let shared = LyricsService()

    private var memory: [String: Lyrics] = [:]
    private var misses: [String: Date] = [:]
    private var inFlight: [String: Task<Lyrics?, Never>] = [:]

    private static let base = "https://lrclib.net/api"
    /// LRCLIB просит указывать приложение в User-Agent
    private static let userAgent = "CloudPlayer iOS (lyrics via LRCLIB)"

    private static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Текст для песни; `duration` помогает выбрать нужную версию
    func lyrics(title: String, artist: String, album: String?, duration: Double) async -> Lyrics? {
        let key = Self.key(title: title, artist: artist)
        guard !key.isEmpty else { return nil }
        if let cached = memory[key] { return cached }
        if let missed = misses[key], Date().timeIntervalSince(missed) < 600 { return nil }
        if let stored = Self.loadFromDisk(key) {
            memory[key] = stored
            return stored
        }
        if let task = inFlight[key] { return await task.value }

        let task = Task<Lyrics?, Never> {
            await Self.fetch(title: title, artist: artist, album: album, duration: duration)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result = result, result.hasContent {
            memory[key] = result
            Self.saveToDisk(result, key: key)
            return result
        }
        misses[key] = Date()
        return nil
    }

    // MARK: Запросы

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private static func fetch(title: String, artist: String, album: String?, duration: Double) async -> Lyrics? {
        let cleanTitle = AppleSongPlayback.cleanTitle(title)
        let mainArtist = AppleSongPlayback.primaryArtist(artist)

        // 1. Поиск по названию и исполнителю, 2. общий поиск строкой
        var candidates = await search([
            URLQueryItem(name: "track_name", value: cleanTitle),
            URLQueryItem(name: "artist_name", value: mainArtist)
        ])
        if candidates.isEmpty {
            candidates = await search([URLQueryItem(name: "q", value: "\(mainArtist) \(cleanTitle)")])
        }
        guard let best = pick(candidates, duration: duration) else { return nil }
        return lyrics(from: best)
    }

    private static func search(_ query: [URLQueryItem]) async -> [Record] {
        guard var components = URLComponents(string: base + "/search") else { return [] }
        components.queryItems = query
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: result.0)) ?? []
    }

    /// Ближайшая по длительности запись; с таймкодами — в приоритете
    private static func pick(_ records: [Record], duration: Double) -> Record? {
        let usable = records.filter { ($0.instrumental ?? false) || !($0.syncedLyrics ?? "").isEmpty || !($0.plainLyrics ?? "").isEmpty }
        guard !usable.isEmpty else { return nil }
        func distance(_ record: Record) -> Double {
            guard duration > 0, let length = record.duration else { return 30 }
            return abs(length - duration)
        }
        let close = usable.filter { distance($0) <= 8 }
        let pool = close.isEmpty ? usable : close
        return pool.first { !($0.syncedLyrics ?? "").isEmpty } ?? pool.min { distance($0) < distance($1) }
    }

    private static func lyrics(from record: Record) -> Lyrics {
        Lyrics(
            synced: parseLRC(record.syncedLyrics ?? ""),
            plain: record.plainLyrics,
            instrumental: record.instrumental ?? false
        )
    }

    /// «[01:23.45] строка» → строки с временем (в строке может быть несколько меток)
    static func parseLRC(_ text: String) -> [LyricLine] {
        var lines: [(Double, String)] = []
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = parseTime(String(tag)) {
                    times.append(time)
                }
                rest = rest[rest.index(after: close)...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            for time in times {
                lines.append((time, line))
            }
        }
        return lines
            .sorted { $0.0 < $1.0 }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    private static func parseTime(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }

    // MARK: Кэш на диске

    private static func key(title: String, artist: String) -> String {
        let t = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(title))
        guard !t.isEmpty else { return "" }
        return t + "_" + AppleMusicCatalog.normalized(AppleSongPlayback.primaryArtist(artist))
    }

    private static func fileURL(_ key: String) -> URL {
        folder.appendingPathComponent(String(key.prefix(120))).appendingPathExtension("json")
    }

    private static func loadFromDisk(_ key: String) -> Lyrics? {
        guard let data = try? Data(contentsOf: fileURL(key)) else { return nil }
        return try? JSONDecoder().decode(Lyrics.self, from: data)
    }

    private static func saveToDisk(_ lyrics: Lyrics, key: String) {
        if let data = try? JSONEncoder().encode(lyrics) {
            try? data.write(to: fileURL(key), options: .atomic)
        }
    }
}
