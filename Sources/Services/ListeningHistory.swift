import Foundation
import Combine

/// Запись истории прослушиваний
struct HistoryEntry: Codable, Identifiable {
    var track: PlaylistTrack
    var lastPlayed: Date
    var playCount: Int
    /// Когда трек включили впервые (у записей старых версий приложения нет)
    var firstPlayed: Date? = nil

    var id: String { track.id }
}

/// История прослушиваний: «Продолжить слушать» и «Часто слушаете» на главной.
/// Хранится локально в Documents/ListeningHistory.json.
final class ListeningHistory: ObservableObject {
    static let shared = ListeningHistory()

    /// Отсортировано от последнего к самому давнему
    @Published private(set) var entries: [HistoryEntry] = []
    /// Файла нет или он не прочитался (см. `PlaylistManager.isUnread`)
    private(set) var isUnread = false

    private let fileName = "ListeningHistory.json"
    private let maxEntries = 300
    /// По очереди: иначе прежний список мог бы лечь в файл поверх нового
    private static let saving = DispatchQueue(label: "com.samvel.cloudmusicplayer.history", qos: .utility)
    private var cancellable: AnyCancellable?

    private var fileURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent(fileName)
    }

    private init() {
        load()
        cancellable = AudioPlayerManager.shared.$currentTrack
            .compactMap { $0 }
            // Заглушка песни Apple Music (звук ещё ищется) — в историю попадёт уже найденный трек
            .filter { !AppleSongPlayback.isPlaceholder($0.id) }
            // Трек, восстановленный после перезапуска приложения, уже записан, когда его слушали
            .filter { $0.id != AudioPlayerManager.shared.restoredTrackID }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] track in
                self?.record(track)
            }
    }

    /// Недавно прослушанные треки
    func recentTracks(limit: Int = 20) -> [PlaylistTrack] {
        Array(entries.prefix(limit)).map { $0.track }
    }

    /// Самые прослушиваемые треки (минимум 2 прослушивания)
    func topTracks(limit: Int = 10) -> [PlaylistTrack] {
        let top = entries
            .filter { $0.playCount >= 2 }
            .sorted { lhs, rhs in
                if lhs.playCount == rhs.playCount {
                    return lhs.lastPlayed > rhs.lastPlayed
                }
                return lhs.playCount > rhs.playCount
            }
        return Array(top.prefix(limit)).map { $0.track }
    }

    func entry(for trackId: String) -> HistoryEntry? {
        entries.first(where: { $0.id == trackId })
    }

    func playCount(for trackId: String) -> Int {
        entries.first(where: { $0.id == trackId })?.playCount ?? 0
    }

    func clear() {
        entries = []
        save()
    }

    /// История со всех устройств или та, что была до самопроверки: своих тестовых песен она не оставляет
    func replace(with next: [HistoryEntry]) {
        entries = next
        save()
    }

    private func record(_ track: PlayerTrack) {
        var updated = entries
        var count = 1
        var firstPlayed: Date? = Date()
        if let index = updated.firstIndex(where: { $0.id == track.id }) {
            count = updated[index].playCount + 1
            firstPlayed = updated[index].firstPlayed
            updated.remove(at: index)
        }
        updated.insert(
            HistoryEntry(track: track.toPlaylistTrack(), lastPlayed: Date(), playCount: count, firstPlayed: firstPlayed),
            at: 0
        )
        if updated.count > maxEntries {
            updated.removeLast(updated.count - maxEntries)
        }
        entries = updated
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) else {
            isUnread = true
            return
        }
        entries = decoded
    }

    private func save() {
        let snapshot = entries
        let url = fileURL
        Self.saving.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
