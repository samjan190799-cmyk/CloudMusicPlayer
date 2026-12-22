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
    /// Длительность записи, под которую расставлены таймкоды (у старого кэша — неизвестна)
    var duration: Double? = nil

    var hasContent: Bool {
        instrumental || !synced.isEmpty || !(plain ?? "").isEmpty
    }

    /// Строку подсвечиваем чуть заранее — глаз успевает перейти к ней ровно к началу пения
    static let lead: Double = 0.12

    /// Индекс строки, которая звучит в момент `time` (время песни в таймкодах текста)
    func lineIndex(at time: Double) -> Int? {
        guard !synced.isEmpty, time >= synced[0].time - Self.lead else { return nil }
        var low = 0
        var high = synced.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if synced[mid].time <= time + Self.lead {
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
            // v2: в старом кэше могли остаться тексты чужих песен (выбор был только по длительности)
            .appendingPathComponent("Lyrics-v2", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Текст для песни; `duration` — настоящая длина звучащей записи: по ней выбираем версию текста,
    /// таймкоды которой совпадут со звуком (альбомная, клип с вступлением, live — у всех разные)
    func lyrics(title: String, artist: String, album: String?, duration: Double) async -> Lyrics? {
        let key = Self.key(title: title, artist: artist)
        guard !key.isEmpty else { return nil }
        if let cached = memory[key], Self.fits(cached, duration: duration) { return cached }
        if let missed = misses[key], Date().timeIntervalSince(missed) < 600, memory[key] == nil { return nil }
        if memory[key] == nil, let stored = Self.loadFromDisk(key), Self.fits(stored, duration: duration) {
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
        // Другой версии не нашлось — лучше уже известный текст, чем ничего
        if let known = memory[key] ?? Self.loadFromDisk(key) {
            memory[key] = known
            return known
        }
        misses[key] = Date()
        return nil
    }

    /// Сохранённый текст подходит к записи, если таймкоды расставлены под ту же длину (±3 с)
    private static func fits(_ lyrics: Lyrics, duration: Double) -> Bool {
        guard duration > 0, !lyrics.synced.isEmpty else { return true }
        guard let length = lyrics.duration else { return false }
        return abs(length - duration) <= 3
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

        // 0. Точное совпадение по «подписи» записи: название, исполнитель и длительность (±2 с)
        if duration > 0, duration.isFinite, let exact = await getExact(title: cleanTitle, artist: mainArtist, album: album, duration: duration),
           !(exact.syncedLyrics ?? "").isEmpty, sameSong(exact, title: title, artist: artist, duration: duration) {
            return lyrics(from: exact)
        }
        // 1. Поиск по названию и исполнителю, 2. общий поиск строкой.
        // В выдаче бывают другие песни того же исполнителя и одноимённые песни других — берём только ту же песню
        var candidates = await search([
            URLQueryItem(name: "track_name", value: cleanTitle),
            URLQueryItem(name: "artist_name", value: mainArtist)
        ]).filter { sameSong($0, title: title, artist: artist, duration: duration) }
        if candidates.isEmpty || pick(candidates, duration: duration).map({ distance($0, duration) > 3 }) ?? true {
            candidates += await search([URLQueryItem(name: "q", value: "\(mainArtist) \(cleanTitle)")])
                .filter { sameSong($0, title: title, artist: artist, duration: duration) }
        }
        guard let best = pick(candidates, duration: duration) else {
            print("Lyrics: «\(mainArtist) — \(cleanTitle)» — в LRCLIB нет текста именно этой песни")
            return nil
        }
        print("Lyrics: «\(mainArtist) — \(cleanTitle)» запись \(Int(duration.isFinite ? duration : 0)) с, текст под \(best.duration.map { "\(Int($0)) с" } ?? "?")\((best.syncedLyrics ?? "").isEmpty ? " (без таймкодов)" : "")")
        return lyrics(from: best)
    }

    private static func getExact(title: String, artist: String, album: String?, duration: Double) async -> Record? {
        guard var components = URLComponents(string: base + "/get") else { return nil }
        var query = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded())))
        ]
        if let album = album, !album.isEmpty {
            query.append(URLQueryItem(name: "album_name", value: album))
        }
        components.queryItems = query
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let record = try? JSONDecoder().decode(Record.self, from: result.0) else { return nil }
        // Подстраховка: сервер сам сверяет длительность, но проверим
        guard let length = record.duration, abs(length - duration) <= 3 else { return nil }
        return record
    }

    /// Это та же песня: название совпадает (без «feat.», скобок и «- Remastered»), и совпадает исполнитель
    /// или длина записи (до 3 с — исполнитель может быть записан иначе: «Miyagi» / «Мияги»).
    /// У одного исполнителя бывают разные песни с одним названием («Нутро» 2016 и «Нутро (feat. Ollane & TumaniYO)»):
    /// длина отличается > 25 с — другая песня; > 8 с и в тексте нет приглашённых исполнителей — тоже другая
    private static func sameSong(_ record: Record, title: String, artist: String, duration: Double) -> Bool {
        let wanted = titleVariants(title)
        let got = titleVariants(record.trackName ?? "")
        guard !wanted.isEmpty, !wanted.isDisjoint(with: got) else { return false }
        if duration > 0, let length = record.duration {
            let gap = abs(length - duration)
            if gap > 25 { return false }
            let featured = featuredArtists(title: title, artist: artist)
            if gap > 8, !featured.isEmpty {
                let recordText = AppleMusicCatalog.normalized((record.artistName ?? "") + " " + (record.trackName ?? ""))
                if !featured.contains(where: { recordText.contains($0) }) { return false }
            }
        }
        let wantedArtist = AppleMusicCatalog.normalized(AppleSongPlayback.primaryArtist(artist))
        let gotArtist = AppleMusicCatalog.normalized(record.artistName ?? "")
        if !wantedArtist.isEmpty, !gotArtist.isEmpty,
           gotArtist.contains(wantedArtist) || wantedArtist.contains(AppleMusicCatalog.normalized(AppleSongPlayback.primaryArtist(record.artistName ?? ""))) {
            return true
        }
        return distance(record, duration) <= 3
    }

    /// Приглашённые исполнители: из «(feat. A & B)» в названии и из «X, A & B» в исполнителе (без главного)
    private static func featuredArtists(title: String, artist: String) -> [String] {
        var names: [String] = []
        let lower = title.lowercased()
        for marker in ["feat.", "feat ", "ft.", "ft ", "featuring "] {
            guard let range = lower.range(of: marker) else { continue }
            var tail = String(title[range.upperBound...])
            if let close = tail.firstIndex(where: { $0 == ")" || $0 == "]" }) {
                tail = String(tail[..<close])
            }
            names += tail.components(separatedBy: CharacterSet(charactersIn: ",&"))
            break
        }
        let parts = artist.components(separatedBy: CharacterSet(charactersIn: ",&"))
        if parts.count > 1 { names += parts.dropFirst() }
        let main = AppleMusicCatalog.normalized(AppleSongPlayback.primaryArtist(artist))
        return names
            .map { AppleMusicCatalog.normalized($0.replacingOccurrences(of: " and ", with: " ")) }
            .filter { $0.count >= 2 && $0 != main }
    }

    /// «Bohemian Rhapsody - Remastered 2011 (Live)» → {«bohemianrhapsodyremastered2011», «bohemianrhapsody»}
    private static func titleVariants(_ title: String) -> Set<String> {
        let clean = AppleSongPlayback.cleanTitle(title)
        var variants: Set<String> = [AppleMusicCatalog.normalized(clean)]
        if let dash = clean.range(of: " - ") ?? clean.range(of: " – ") ?? clean.range(of: " — "), dash.lowerBound > clean.startIndex {
            variants.insert(AppleMusicCatalog.normalized(String(clean[..<dash.lowerBound])))
        }
        variants.remove("")
        return variants
    }

    private static func distance(_ record: Record, _ duration: Double) -> Double {
        guard duration > 0, let length = record.duration else { return 30 }
        return abs(length - duration)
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

    /// Версия текста под звучащую запись: с таймкодами и ближайшая по длительности.
    /// Раньше бралась первая с таймкодами в пределах 8 с (или вообще любая) — отсюда рассинхрон
    private static func pick(_ records: [Record], duration: Double) -> Record? {
        let usable = records.filter { ($0.instrumental ?? false) || !($0.syncedLyrics ?? "").isEmpty || !($0.plainLyrics ?? "").isEmpty }
        guard !usable.isEmpty else { return nil }
        let synced = usable.filter { !($0.syncedLyrics ?? "").isEmpty }
            .sorted { distance($0, duration) < distance($1, duration) }
        if let best = synced.first, duration <= 0 || distance(best, duration) <= 8 {
            return best
        }
        // Таймкоды есть только у другой версии — всё равно берём ближайшую (сдвиг можно подстроить)
        let closest = usable.min { distance($0, duration) < distance($1, duration) }
        if let best = synced.first, let closest = closest, distance(best, duration) <= distance(closest, duration) + 5 {
            return best
        }
        return closest
    }

    private static func lyrics(from record: Record) -> Lyrics {
        Lyrics(
            synced: parseLRC(record.syncedLyrics ?? ""),
            plain: record.plainLyrics,
            instrumental: record.instrumental ?? false,
            duration: record.duration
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
