import Foundation

/// Запас песен внутри приложения: у каждой станции — проверенные песни, ролики которых уже известны. YouTube не открыл
/// человеку ни плейлистов, ни поиска (страна, сеть, VPN) — станция и волна всё равно начинаются, а остальное найдётся,
/// когда он ответит. Список один на все версии: `android/core/src/main/resources/radio/starters.txt`
enum RadioStarters {
    private static let stations: [String: [AppleSong]] = {
        guard let url = Bundle.main.url(forResource: "starters", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return parse(text)
    }()

    static func songs(for stationID: String) -> [AppleSong] {
        stations[stationID] ?? []
    }

    /// «# станция», а под ней строки «ролик|секунды|исполнитель|название», в конце «|e» — пометка Explicit
    static func parse(_ text: String) -> [String: [AppleSong]] {
        var stations: [String: [AppleSong]] = [:]
        var station = ""
        for line in text.split(whereSeparator: { $0.isNewline }) {
            if line.hasPrefix("#") {
                station = line.dropFirst().trimmingCharacters(in: .whitespaces)
                continue
            }
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 4, let seconds = Int(parts[1]) else { continue }
            let isExplicit = parts.count > 4 && parts[4] == "e" ? true : nil
            stations[station, default: []].append(
                RadioSongs.song(videoID: parts[0], title: parts[3], artist: parts[2], seconds: seconds, isExplicit: isExplicit)
            )
        }
        return stations
    }

    /// Станции, близкие к вкусу: русских исполнителей узнаём по справочнику, остальных — если они есть в запасе станции
    static func near(_ seeds: [WaveSeed]) -> [String] {
        let genres = RadioStation.genres.filter { $0.scene == nil }.map { station in
            (id: station.id, artists: Set(songs(for: station.id).map { WaveBuilder.artistKey($0.artist) }))
        }
        var weights: [String: Double] = [:]
        for seed in seeds.prefix(60) {
            if let scene = RussianArtists.scene(of: seed.name) {
                if scene.contains(.pop) { weights["rrupop", default: 0] += seed.weight }
                if scene.contains(.rap) { weights["rrurap", default: 0] += seed.weight }
                if scene.contains(.chanson) { weights["schanson", default: 0] += seed.weight }
            } else {
                for genre in genres where genre.artists.contains(seed.key) { weights[genre.id, default: 0] += seed.weight }
            }
        }
        // О вкусе ещё ничего не известно — русский и зарубежный поп
        guard !weights.isEmpty else { return ["rrupop", "g14"] }
        return weights.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3).map { $0.key }
    }
}
