import Foundation

/// Что радио помнит о станции между запусками приложения
struct RadioMemory: Codable {
    struct Liked: Codable, Equatable {
        let videoID: String
        let title: String
        let artist: String

        var song: AppleSong {
            AppleSong(id: RadioSongs.prefix + videoID, title: title, artist: artist, album: nil, durationSeconds: 0, artworkTemplate: nil)
        }
    }

    /// Песня, которой станция ещё не включала: ролик известен, искать её не нужно
    struct Spare: Codable {
        let videoID: String
        let title: String
        let artist: String
        let seconds: Int

        var song: AppleSong {
            RadioSongs.song(videoID: videoID, title: title, artist: artist, seconds: seconds)
        }
    }

    /// Звучавшее (id песен и «исполнитель|название»), свежее в конце: не повторяется, пока есть новое
    var heard: [String] = []
    /// Песни с пометкой Explicit: при включённом фильтре их не нужно проверять в Apple Music каждый раз
    var explicit: [String] = []
    /// Песни, которым поставили ♥ на этой станции, свежие в конце: она начинает с похожего на них
    var liked: [Liked] = []
    var dislikes = 0
    /// ♥ минус 👎 по плейлистам, из которых взяты песни
    var scores: [String: Int] = [:]
    /// По каким правилам подбирали песни (`RadioGuard.version`)
    var rules: Int? = nil
    /// Что не успело прозвучать: с этих песен станция начнёт, если в следующий раз YouTube ничего не откроет
    var next: [Spare]? = nil
}

/// План радио: какая песня следующая. Только расчёт — без сети, файлов и плеера, поэтому проверяется отдельно.
///
/// Песни лежат в источниках: это плейлисты YouTube по запросу станции и «похожее» на песни с ♥. Случайно
/// выбирается источник, а потом песня из его начала, но с весами: ♥ делает источник и исполнителя вероятнее,
/// 👎 — реже, после нескольких 👎 источник уходит. Звучавшее повторяется, только когда новое кончилось
struct RadioMix {
    struct Item {
        let song: AppleSong
        /// По чему узнаём исполнителя, чтобы он не звучал слишком часто, и по чему ищем мнение о нём
        let artist: String
        let opinionKey: String
        /// По чему узнаём песню: её id и «исполнитель|название» — ту же песню выкладывают разными роликами
        let marks: [String]

        init(_ song: AppleSong) {
            self.song = song
            opinionKey = WaveBuilder.artistKey(song.artist)
            artist = RadioMix.artistKey(song.artist)
            marks = RadioMix.marks(of: song)
        }
    }

    struct Source {
        enum Kind {
            /// Плейлист по запросу станции (или запасные чарты Apple Music)
            case station
            /// Похожее на песни станции — когда её плейлисты кончились
            case similar
            /// Похожее на песню с ♥
            case liked
        }

        let id: String
        let kind: Kind
        let items: [Item]
    }

    private(set) var memory: RadioMemory
    /// Прошлые песни подобраны по старым правилам: среди них могут быть чужие
    let isOutdated: Bool
    private var sources: [Source] = []
    /// Стоят в очереди: по чему узнаём песню → её id
    private var planned: [String: String] = [:]
    /// Не подошли: фильтр содержания, 👎
    private var dropped: Set<String> = []
    /// Звучавшее → порядковый номер (больше — позже)
    private var heardAt: [String: Int]
    /// Исполнители последних звучавших песен
    private var lastArtists: [String]
    /// Из какого источника взяли песню: ему и достанутся ♥ или 👎
    private var origins: [String: String] = [:]
    /// Сколько песен источника подошло станции по жанру и сколько оказалось чужими
    private var fitting: [String: Int] = [:]
    private var strangers: [String: Int] = [:]

    private static let heardLimit = 600
    /// На сколько песен вперёд помним, кто звучал
    private static let artistWindow = 24

    init(memory: RadioMemory, hidesExplicit: Bool) {
        self.memory = memory
        self.memory.rules = RadioGuard.version
        isOutdated = memory.rules != RadioGuard.version
        heardAt = Dictionary(memory.heard.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        lastArtists = memory.heard.filter { $0.contains("|") }.suffix(Self.artistWindow).map { Self.artistKey(String($0.prefix { $0 != "|" })) }
        if hidesExplicit { dropped = Set(memory.explicit) }
    }

    /// Память стёрли, а станция играет дальше — как в первый раз
    mutating func forget() {
        memory = RadioMemory(rules: RadioGuard.version)
        heardAt = [:]
        lastArtists = []
    }

    // MARK: Источники

    /// Добавить плейлист или «похожее». Возвращает, сколько в нём ещё не звучавших песен
    mutating func add(_ source: Source) -> Int {
        guard !source.items.isEmpty, !sources.contains(where: { $0.id == source.id }) else { return 0 }
        sources.append(source)
        return source.items.filter(isFresh).count
    }

    mutating func removeSource(_ id: String) {
        sources.removeAll { $0.id == id }
    }

    /// Сколько песен ещё не звучало и не стоит в очереди. У одного исполнителя считаем до трёх: полсотни песен
    /// Хаски в запасе — ещё не «Русский рэп»
    var freshCount: Int {
        var songs: [String: Set<String>] = [:]
        for item in sources.filter({ weight(of: $0) > 0 }).flatMap({ $0.items }) where isFresh(item) {
            songs[item.artist, default: []].insert(item.marks[0])
        }
        return songs.values.reduce(0) { $0 + min($1.count, 3) }
    }

    /// Песни из плейлистов станции — вокруг них ищется ещё музыка, когда плейлисты кончились.
    /// Вокруг «похожего» не ищем: за сотню песен станция ушла бы в другой жанр
    var stationSongs: [AppleSong] {
        sources.filter { $0.kind == .station && weight(of: $0) > 0 }.flatMap { $0.items.map { $0.song } }
    }

    /// Песни, которые не успели прозвучать, — по одной от исполнителя, из разных источников
    func spare(_ count: Int) -> [RadioMemory.Spare] {
        var artists = Set<String>()
        var result: [RadioMemory.Spare] = []
        for item in sources.filter({ weight(of: $0) > 0 }).flatMap({ $0.items }).shuffled() where result.count < count {
            guard let video = RadioSongs.video(of: item.song), !item.marks.contains(where: { dropped.contains($0) || heardAt[$0] != nil }),
                  artists.insert(item.artist).inserted else { continue }
            result.append(.init(videoID: video.id, title: item.song.title, artist: item.song.artist, seconds: item.song.durationSeconds))
        }
        return result
    }

    // MARK: Что с песней

    /// Стоит в очереди
    mutating func reserve(_ songs: [AppleSong]) {
        for song in songs {
            marks(ofKnown: song).forEach { planned[$0] = song.id }
        }
    }

    /// Убрали из очереди, не дождавшись, — может прийти позже
    mutating func release(_ songs: [AppleSong]) {
        let ids = Set(songs.map { $0.id })
        planned = planned.filter { !ids.contains($0.value) }
    }

    mutating func hear(_ song: AppleSong) {
        let marks = marks(ofKnown: song)
        release([song])
        memory.heard.removeAll { marks.contains($0) }
        memory.heard.append(contentsOf: marks)
        if memory.heard.count > Self.heardLimit {
            memory.heard.removeFirst(memory.heard.count - Self.heardLimit)
        }
        let next = (heardAt.values.max() ?? 0) + 1
        marks.forEach { heardAt[$0] = next }
        lastArtists = (lastArtists + [Self.artistKey(song.artist)]).suffix(Self.artistWindow)
    }

    /// Больше не предлагать эту песню; `onlyVideo` — только этот ролик, а сама песня уже есть под другим
    mutating func drop(_ song: AppleSong, onlyVideo: Bool = false) {
        release([song])
        if onlyVideo {
            dropped.insert(song.id)
            return
        }
        dropped.formUnion(marks(ofKnown: song))
        if song.isExplicit == true {
            memory.explicit = Array((memory.explicit.filter { $0 != song.id } + [song.id]).suffix(Self.heardLimit))
        }
    }

    /// С подписями Apple Music видно, что это песня, которая уже звучала или стоит в очереди, — просто другой ролик
    func isTwin(_ song: AppleSong) -> Bool {
        let key = Self.marks(of: song)[1]
        if let owner = planned[key] { return owner != song.id }
        return key != keyBeforeCaptions[song.id] && heardAt[key] != nil && heardAt[song.id] == nil
    }

    // MARK: Жанр

    /// Песня из жанра станции
    mutating func approve(_ song: AppleSong) {
        guard let source = origins[song.id] else { return }
        fitting[source, default: 0] += 1
    }

    /// Песня из другого жанра. Когда таких в источнике большинство, уходит и он сам. Если это «похожее» на песню с ♥ —
    /// станция забывает и ♥: вокруг него другая музыка
    mutating func refuse(_ song: AppleSong) {
        drop(song)
        guard let id = origins[song.id], let source = sources.first(where: { $0.id == id }) else { return }
        let count = strangers[id, default: 0] + 1
        strangers[id] = count
        guard count >= 4, count > fitting[id, default: 0] else { return }
        if source.kind == .liked {
            removeSource(id)
            memory.liked.removeAll { id.hasSuffix($0.videoID) }
        } else {
            memory.scores[id] = -3
        }
    }

    /// Забыть ♥ на песнях, которым на станции не место
    mutating func forgetLikes(where isStranger: (RadioMemory.Liked) -> Bool) {
        memory.liked.removeAll(where: isStranger)
    }

    // MARK: ♥ и 👎

    mutating func like(_ song: AppleSong, videoID: String) {
        rate(song, by: 1)
        memory.liked.removeAll { $0.videoID == videoID }
        memory.liked = Array((memory.liked + [.init(videoID: videoID, title: song.title, artist: song.artist)]).suffix(12))
    }

    /// false — на этой станции ♥ не было
    mutating func unlike(_ song: AppleSong, videoID: String) -> Bool {
        guard memory.liked.contains(where: { $0.videoID == videoID }) else { return false }
        rate(song, by: -1)
        memory.liked.removeAll { $0.videoID == videoID }
        return true
    }

    mutating func dislike(_ song: AppleSong) {
        rate(song, by: -1)
        memory.dislikes += 1
        drop(song)
    }

    mutating func undoDislike(_ song: AppleSong) {
        rate(song, by: 1)
        memory.dislikes = max(memory.dislikes - 1, 0)
        dropped.subtract(marks(ofKnown: song))
    }

    private mutating func rate(_ song: AppleSong, by points: Int) {
        guard let source = origins[song.id] ?? sources.first(where: { $0.items.contains { $0.song.id == song.id } })?.id else { return }
        let score = (memory.scores[source] ?? 0) + points
        memory.scores[source] = score == 0 ? nil : score
    }

    // MARK: Следующие песни

    /// Выбрать `count` песен. `recent` — исполнители, которые звучат перед ними (один и тот же не идёт часто),
    /// `first` — источник первой песни (сразу после ♥ — похожее на неё), `weight` — отношение к исполнителю:
    /// 1 — обычный, больше — любимый, 0 — не ставить
    mutating func take<Random: RandomNumberGenerator>(
        _ count: Int, after recent: [String], startingWith first: String? = nil,
        weight: (String) -> Double, using random: inout Random
    ) -> [AppleSong] {
        // Исполнитель текущей песни есть в обоих списках
        var artists = lastArtists
        if let current = recent.first, artists.last == current { artists.removeLast() }
        artists += recent
        var result: [AppleSong] = []
        while result.count < count {
            guard let (item, source) = next(after: artists, from: result.isEmpty ? first : nil, weight: weight, using: &random)
                    ?? next(after: artists, from: nil, weight: weight, using: &random)
                    ?? oldest(after: artists, weight: weight) else { break }
            item.marks.forEach { planned[$0] = item.song.id }
            origins[item.song.id] = source
            keyBeforeCaptions[item.song.id] = item.marks[1]
            artists.append(item.artist)
            result.append(item.song)
        }
        return result
    }

    private func next<Random: RandomNumberGenerator>(
        after artists: [String], from only: String?, weight: (String) -> Double, using random: inout Random
    ) -> (Item, String)? {
        let last = Array(artists.suffix(3))
        func isRare(_ artist: String, among count: Int) -> Bool {
            !last.contains(artist) && artists.suffix(count).filter { $0 == artist }.count < 2
        }
        // Сначала — чтобы исполнитель не повторялся часто (любимый может чаще), потом — хотя бы не подряд, потом — любой
        let rules: [(_ artist: String, _ liking: Double) -> Bool] = [
            { isRare($0, among: $1 > 1 ? 12 : Self.artistWindow) },
            { artist, _ in isRare(artist, among: 12) },
            { artist, _ in artists.last != artist },
            { _, _ in true }
        ]
        for rule in rules {
            var options: [(value: (id: String, items: [(value: Item, weight: Double)]), weight: Double, isLiked: Bool)] = []
            for source in sources where only == nil || source.id == only {
                let sourceWeight = self.weight(of: source)
                guard sourceWeight > 0 else { continue }
                var items: [(value: Item, weight: Double)] = []
                var fromDepth = Set<String>()
                for item in source.items {
                    let liking = weight(item.opinionKey)
                    // Выбираем из начала плейлиста — там самое популярное; у любимых исполнителей — и по песне из глубины
                    let isAhead = items.count < 12
                    guard isAhead ? liking > 0 : liking > 1 && !fromDepth.contains(item.artist) else { continue }
                    guard rule(item.artist, liking), isFresh(item) else { continue }
                    if !isAhead { fromDepth.insert(item.artist) }
                    items.append((item, liking / (1 + Double(min(items.count, 11)) / 6)))
                }
                if !items.isEmpty { options.append(((source.id, items), sourceWeight, source.kind == .liked)) }
            }
            // «Похожего» — не больше 60%: станция остаётся собой
            let liked = options.filter { $0.isLiked }.reduce(0) { $0 + $1.weight }
            let others = options.filter { !$0.isLiked }.reduce(0) { $0 + $1.weight }
            let scale = others > 0 && liked > others * 1.5 ? others * 1.5 / liked : 1
            let weighted = options.map { (value: $0.value, weight: $0.isLiked ? $0.weight * scale : $0.weight) }
            if let source = Self.pick(weighted, using: &random), let item = Self.pick(source.items, using: &random) {
                return (item, source.id)
            }
        }
        return nil
    }

    /// Новое кончилось — та, что звучала раньше всех. Из источников, которые ушли после 👎, — только если больше неоткуда
    private func oldest(after artists: [String], weight: (String) -> Double) -> (Item, String)? {
        var best: (item: Item, source: String, order: Int)? = nil
        for source in sources {
            let last = self.weight(of: source) > 0 ? 0 : 2_000_000
            for item in source.items where isAllowed(item) && weight(item.opinionKey) > 0 {
                let order = last + (item.marks.compactMap { heardAt[$0] }.max() ?? 0) + (artists.last == item.artist ? 1_000_000 : 0)
                if order < best?.order ?? .max { best = (item, source.id, order) }
            }
        }
        return best.map { ($0.item, $0.source) }
    }

    private func weight(of source: Source) -> Double {
        let score = memory.scores[source.id] ?? 0
        guard score > -3 else { return 0 }
        let base = source.kind == .liked ? 3.0 : 1.0
        return base * pow(score > 0 ? 1.4 : 2, Double(min(score, 4)))
    }

    private static func pick<Value, Random: RandomNumberGenerator>(
        _ options: [(value: Value, weight: Double)], using random: inout Random
    ) -> Value? {
        var rest = Double.random(in: 0..<1, using: &random) * options.reduce(0) { $0 + $1.weight }
        for option in options {
            rest -= option.weight
            if rest < 0 { return option.value }
        }
        return options.last?.value
    }

    private func isAllowed(_ item: Item) -> Bool {
        !item.marks.contains { planned[$0] != nil || dropped.contains($0) }
    }

    private func isFresh(_ item: Item) -> Bool {
        isAllowed(item) && !item.marks.contains { heardAt[$0] != nil }
    }

    // MARK: Как узнаём песню и исполнителя

    /// Подписью часто служит канал: «EminemMusic», «oxxxymironofficial» — это те же Eminem и Oxxxymiron.
    /// «Баста / Гуф» и «Basta» — Баста, «группа Бутырка» — просто «Бутырка»
    static func artistKey(_ artist: String) -> String {
        var name = WaveBuilder.primaryArtist(artist.components(separatedBy: " / ")[0])
        if let ending = name.range(of: channelEnding, options: [.regularExpression, .caseInsensitive]),
           name[..<ending.lowerBound].count >= 3 {
            name = String(name[..<ending.lowerBound])
        }
        return RussianArtists.key(name)
    }

    private static let channelEnding = "(\\s*(official|music|vevo|tv))+$"

    /// Ключ песни до подписей Apple Music: был «hybelabels|illititsme», стал «illit|itsme»
    private var keyBeforeCaptions: [String: String] = [:]

    private static func marks(of song: AppleSong) -> [String] {
        [song.id, WaveBuilder.songKey(artist: song.artist, title: song.title)]
    }

    private func marks(ofKnown song: AppleSong) -> [String] {
        Array(Set(Self.marks(of: song) + [keyBeforeCaptions[song.id]].compactMap { $0 }))
    }
}

/// Память радио на телефоне: `Documents/RadioMemory.json`
final class RadioMemoryStore: ObservableObject {
    static let shared = RadioMemoryStore()

    /// id станции → что о ней помним
    @Published private(set) var stations: [String: RadioMemory] = [:]
    private let queue = DispatchQueue(label: "radio-memory", qos: .utility)

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("RadioMemory.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode([String: RadioMemory].self, from: data) {
            stations = saved
        }
    }

    func save(_ memory: RadioMemory, for stationID: String) {
        stations[stationID] = memory
        write()
    }

    func forget(_ stationID: String) {
        stations[stationID] = nil
        write()
    }

    private func write() {
        let snapshot = stations
        queue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}
