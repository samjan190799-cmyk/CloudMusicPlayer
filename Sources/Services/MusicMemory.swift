import Foundation

/// Память ассистента: что человек рассказал ему о своём вкусе. Хранится только на телефоне
/// (`Documents/MusicMemory.json`); модели ИИ она уходит вместе с вопросом и когда та подбирает волну. ♥ и 👎
/// хранятся не здесь, а у избранного и `Dislikes` — ассистент берёт их оттуда (`TasteMemory`)
final class MusicMemory: ObservableObject {
    static let shared = MusicMemory()

    enum Opinion: String, Codable {
        /// «Люблю …» — радио и волна ставят исполнителя чаще
        case love
        /// «Не включай …» — сам больше не включится: ни в радио, ни в волне, ни в подборках
        case ban
    }

    struct Fact: Codable, Identifiable, Equatable {
        var id = UUID()
        /// Как это записано: «Любит джаз по вечерам»
        var text: String
        /// О ком запись — её слушаются радио, волна и подборки
        var artist: String? = nil
        /// Название, если речь об одной песне, а не обо всём исполнителе
        var song: String? = nil
        var opinion: Opinion? = nil
        var date = Date()
    }

    /// Свежие в конце
    @Published private(set) var facts: [Fact] = []
    /// Файла нет или он не прочитался (см. `PlaylistManager.isUnread`)
    private(set) var isUnread = false

    /// Кого и что не включать (`key`). Подборки спрашивают об этом и в фоне
    private var bans: Set<String> = []
    /// Подпись исполнителя → ключи всех названных в ней: одни и те же имена встречаются сотни раз
    private var names: [String: [String]] = [:]
    private let lock = NSLock()

    /// Больше модели и не показать: вопрос с памятью должен оставаться коротким
    private static let limit = 100

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("MusicMemory.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL), let saved = try? JSONDecoder().decode([Fact].self, from: data) {
            facts = saved
        } else {
            isUnread = true
        }
        rebuildBans()
    }

    // MARK: Мнения

    /// Песню или кого-то из её исполнителей просили не включать. Можно спрашивать с любого потока
    func isBanned(_ song: SongIdentity) -> Bool {
        let bans = lock.withLock { self.bans }
        guard !bans.isEmpty else { return false }
        let shown = song.display
        let artists = keys(of: shown.artist)
        guard !artists.contains(where: bans.contains) else { return true }
        let title = Self.titleKey(shown.title)
        return artists.contains { bans.contains($0 + title) }
    }

    /// Имена исполнителей, о которых рассказали
    func artists(_ opinion: Opinion) -> [String] {
        facts.filter { $0.opinion == opinion && $0.song == nil }.compactMap { $0.artist }
    }

    /// Записи, кроме «не включать исполнителя»: эти перечисляем отдельно, вместе с ушедшими после 👎
    var notes: [String] {
        facts.filter { $0.opinion != .ban || $0.song != nil }.map { $0.text }
    }

    private func keys(of artist: String) -> [String] {
        if let known = lock.withLock({ names[artist] }) { return known }
        let keys = Array(Set((WaveBuilder.artists(in: artist) + [artist]).map(NameMatching.nameKey))).filter { !$0.isEmpty }
        lock.withLock {
            if names.count > 3000 { names = [:] }
            names[artist] = keys
        }
        return keys
    }

    /// Имя, а у записи об одной песне — ещё и название
    private static func key(of fact: Fact) -> String? {
        guard fact.opinion != nil, let artist = fact.artist else { return nil }
        return NameMatching.nameKey(artist) + (fact.song.map(titleKey) ?? "")
    }

    /// «На дне (feat. Егор Крид)» и «На дне» — одна песня
    private static func titleKey(_ title: String) -> String {
        "|" + NameMatching.nameKey(NameMatching.titleParts(title).first ?? title)
    }

    // MARK: Запомнить и забыть

    /// Новое мнение об исполнителе заменяет прежнее, а повтор того же самого не записывается. true — запомнили новое
    @discardableResult
    func remember(_ fact: Fact) -> Bool {
        var fact = fact
        fact.text = String(fact.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        fact.artist = fact.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Мнение без исполнителя ни на что не влияет, а любовь к одной песне — ещё не к исполнителю
        if (fact.artist ?? "").isEmpty || (fact.opinion == .love && fact.song != nil) { fact.opinion = nil }
        if fact.opinion == nil { fact.artist = nil; fact.song = nil }
        let key = Self.key(of: fact)
        guard !fact.text.isEmpty, !facts.contains(where: { old in
            Self.isSame(old.text, fact.text) || (key != nil && old.opinion == fact.opinion && Self.key(of: old) == key)
        }) else { return false }
        if key != nil { facts.removeAll { Self.key(of: $0) == key } }
        facts.append(fact)
        facts.removeFirst(max(facts.count - Self.limit, 0))
        changed()
        return true
    }

    func forget(_ ids: Set<UUID>) {
        guard facts.contains(where: { ids.contains($0.id) }) else { return }
        facts.removeAll { ids.contains($0.id) }
        changed()
    }

    /// Записи, собранные со всех устройств
    func replace(with next: [Fact]) {
        facts = next
        changed()
    }

    private func changed() {
        rebuildBans()
        if let data = try? JSONEncoder().encode(facts) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
        // Радио и волна подстраиваются сразу
        AppleSongPlayback.shared.tasteChanged()
    }

    private func rebuildBans() {
        let next = Set(facts.filter { $0.opinion == .ban }.compactMap(Self.key))
        lock.withLock { bans = next }
    }

    private static func isSame(_ first: String, _ second: String) -> Bool {
        AppleMusicCatalog.normalized(first) == AppleMusicCatalog.normalized(second)
    }
}

extension SongIdentity {
    /// Можно включить без просьбы: у песни нет 👎, и ни её, ни исполнителя не просили больше не ставить
    var isWelcome: Bool {
        !Dislikes.shared.contains(self) && !MusicMemory.shared.isBanned(self)
    }
}

/// Что человек думает об исполнителях: ♥, подписки, 👎 и просьбы ассистенту (ключ везде — `WaveBuilder.artistKey`)
struct ArtistOpinions {
    /// Сколько у исполнителя песен с ♥ и с 👎
    var likes: [String: Int] = [:]
    var dislikes: [String: Int] = [:]
    /// Подписка или «люблю …» в чате
    var favorites: Set<String> = []
    /// «Не включай …» в чате
    var banned: Set<String> = []

    /// Больше не ставить. 👎 ставят в любом плеере, и у любимого исполнителя бывают неудачные песни: он уходит,
    /// только если отметок не меньше `atLeast` и больше, чем ♥, и на него не подписаны
    func isOut(_ artist: String, dislikes atLeast: Int = 2) -> Bool {
        if banned.contains(artist) { return true }
        let count = dislikes[artist] ?? 0
        return count >= atLeast && count > (likes[artist] ?? 0) && !favorites.contains(artist)
    }

    /// Как часто радио ставит исполнителя: 1 — обычно, любимого — до трёх раз чаще, с 👎 — редко, 0 — никогда
    func weight(_ artist: String) -> Double {
        if isOut(artist) { return 0 }
        if isOut(artist, dislikes: 1) { return 0.2 }
        let hearts = (likes[artist] ?? 0) - (dislikes[artist] ?? 0)
        return 1 + Double(min(max(favorites.contains(artist) ? 2 : hearts, 0), 2))
    }
}
