import Foundation
import Combine

/// «Песня дня»: одна песня из вашей музыки на целый день — крупно, с историей, текстом и обложкой, без очереди.
/// Выбирается из избранного, истории и медиатеки; любимые и часто слушаемые попадаются чаще,
/// а песни последнего месяца не повторяются. Выбор дня сохраняется — весь день это одна и та же песня.
final class SongOfDay: ObservableObject {
    static let shared = SongOfDay()

    private static let storageKey = "songOfDay"
    /// Сколько прошлых песен дня не повторять
    private static let recentLimit = 30

    private struct Stored: Codable {
        var day: String
        var track: PlaylistTrack
        var recent: [String]
    }

    /// Песня на сегодня (nil — пока не из чего выбрать)
    @Published private(set) var track: PlaylistTrack?
    private var stored: Stored?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = decoded
            if decoded.day == Self.dayKey() { track = decoded.track }
        }
    }

    /// Выбрать песню на сегодня, если её ещё нет, день сменился или песню удалили
    func refresh() {
        let today = Self.dayKey()
        let pool = weightedCandidates()
        if let stored = stored, stored.day == today {
            // Медиатека ещё не загрузилась или песня на месте — оставляем выбор дня
            if pool.isEmpty || pool.contains(where: { $0.id == stored.track.id }) {
                if track?.id != stored.track.id { track = stored.track }
                return
            }
        }
        guard !pool.isEmpty else {
            if track != nil { track = nil }
            return
        }

        var recent = stored?.recent ?? []
        let fresh = pool.filter { !recent.contains($0.id) }
        let choices = (fresh.isEmpty ? pool : fresh).sorted { $0.id < $1.id }
        let pick = choices[Int(Self.fnv1a(today) % UInt64(choices.count))]
        recent = Array(([pick.id] + recent.filter { $0 != pick.id }).prefix(Self.recentLimit))

        let next = Stored(day: today, track: pick, recent: recent)
        stored = next
        track = pick
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    // MARK: Кандидаты

    /// Песни-кандидаты; песня повторяется в списке столько раз, каков её «вес»
    private func weightedCandidates() -> [PlaylistTrack] {
        var weights: [String: Int] = [:]
        var tracks: [String: PlaylistTrack] = [:]
        func add(_ track: PlaylistTrack, weight: Int) {
            guard Self.isEligible(track) else { return }
            if tracks[track.id] == nil { tracks[track.id] = track }
            weights[track.id] = max(weights[track.id] ?? 0, weight)
        }

        if let favorites = PlaylistManager.shared.playlists.first(where: { $0.id == PlaylistManager.favoritesUUID }) {
            favorites.tracks.forEach { add($0, weight: 3) }
        }
        for entry in ListeningHistory.shared.entries {
            add(entry.track, weight: entry.playCount >= 3 ? 2 : 1)
        }
        for local in LibraryStore.shared.tracks {
            add(local.toPlaylistTrack(), weight: 1)
        }

        var result: [PlaylistTrack] = []
        for (id, track) in tracks {
            result.append(contentsOf: Array(repeating: track, count: weights[id] ?? 1))
        }
        return result
    }

    private static func isEligible(_ track: PlaylistTrack) -> Bool {
        if LiveRadio.isLive(track) || AppleSongPlayback.isPlaceholder(track.id) { return false }
        if track.sourceName == "Аудиокниги" || Dislikes.shared.contains(track) { return false }
        if let duration = track.duration, duration >= 20 * 60 { return false }
        return !AudioPlayerManager.isRemovedCloudTrack(track.toPlayerTrack())
    }

    // MARK: День

    static func dayKey(_ date: Date = Date()) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Стабильный хеш строки (FNV-1a): в один и тот же день — одна и та же песня
    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
