import Foundation

/// Песни пользователя для ассистента: избранное, медиатека и плейлисты, все под номерами.
/// ИИ видит весь список и отвечает номерами, поэтому в плейлист попадает именно та запись, что лежит у человека:
/// её не ищут заново по названию, и она не теряется и не подменяется другой
struct AssistantLibrary {
    struct Entry {
        let song: AppleSong
        /// Лежит на iPhone — играет без интернета
        let isOnDevice: Bool
        /// «Поп, 2019» — если Apple Music уже рассказал об этой песне
        var note = ""
    }

    struct OwnPlaylist {
        let id: UUID
        let name: String
        let numbers: [Int]
    }

    /// Песня из ответа ИИ: своя (или из этого разговора) — сразу с записью, новую ещё надо найти
    struct Pick {
        var request: AssistantPlaylist.Request
        var song: AppleSong?
    }

    /// Песня номер 1 — `entries[0]`. Сначала ♥, потом остальная медиатека, потом то, что есть только в плейлистах,
    /// в конце — песни, найденные раньше в этом разговоре
    private(set) var entries: [Entry] = []
    private(set) var lastFavorite = 0
    private(set) var lastInLibrary = 0
    private(set) var lastOwn = 0
    /// Плейлисты пользователя: первый — P1
    private(set) var playlists: [OwnPlaylist] = []

    private var numberByID: [String: Int] = [:]
    /// Точное название — чтобы не показывать одну песню дважды
    private var numberByCaption: [String: Int] = [:]
    /// Название и исполнитель с точностью до написания
    private var numbersByKey: [String: [Int]] = [:]

    // MARK: Что есть у пользователя

    /// Снимок медиатеки (собирается на главном потоке)
    struct Source {
        var favorites: [PlayerTrack] = []
        var library: [PlayerTrack] = []
        var playlists: [(id: UUID, name: String, tracks: [PlayerTrack])] = []
        var chat: [AppleSong] = []
    }

    @MainActor static func snapshot(chat: [AssistantPlaylist]) async -> AssistantLibrary {
        let source = Source(
            favorites: tracks(of: PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }).reversed(),
            library: LibraryStore.shared.tracks.sorted { $0.inLibrarySince > $1.inLibrarySince }.map { $0.toPlayerTrack() },
            playlists: PlaylistManager.shared.playlists.filter { $0.id != PlaylistManager.favoritesUUID }
                .map { ($0.id, $0.name, tracks(of: $0)) },
            chat: chat.suffix(10).flatMap { $0.songs }
        )
        var library = await Task.detached(priority: .userInitiated) { AssistantLibrary(source) }.value
        await library.addNotes()
        return library
    }

    private static func tracks(of playlist: Playlist?) -> [PlayerTrack] {
        (playlist?.tracks ?? []).map { $0.toPlayerTrack() }
    }

    init(_ source: Source) {
        let onDevice = Set(source.library.map { $0.id })
        func isSong(_ track: PlayerTrack) -> Bool {
            !LiveRadio.isLive(track) && track.sourceName != "Аудиокниги" && !AppleSongPlayback.isPlaceholder(track.id)
        }
        var hearts = Set<Int>()
        for track in source.favorites where isSong(track) {
            hearts.insert(add(track, isOnDevice: onDevice.contains(track.id), apartFrom: hearts))
        }
        lastFavorite = entries.count
        for track in source.library where isSong(track) {
            add(track, isOnDevice: true)
        }
        lastInLibrary = entries.count
        for playlist in source.playlists {
            var numbers: [Int] = []
            var used = Set<Int>()
            for track in playlist.tracks where isSong(track) {
                let number = add(track, isOnDevice: onDevice.contains(track.id), apartFrom: used)
                if used.insert(number).inserted { numbers.append(number) }
            }
            playlists.append(OwnPlaylist(id: playlist.id, name: playlist.name, numbers: numbers))
        }
        lastOwn = entries.count
        for song in source.chat where numberByID[song.id] == nil {
            if let own = numberByCaption[Self.caption(song.title, song.artist) ?? ""] {
                numberByID[song.id] = own
            } else {
                append(song, isOnDevice: false)
            }
        }
    }

    /// Та же песня другой записью (♥ на ролик и файл на iPhone) получает один номер. Две записи в одном списке
    /// (`apartFrom` — что в нём уже есть) остаются обе: человек видит у себя столько же
    @discardableResult
    private mutating func add(_ track: PlayerTrack, isOnDevice: Bool, apartFrom used: Set<Int> = []) -> Int {
        let shown = NowPlayingAppleInfo.shared.cached(for: track.id).map { TrackText.Display(title: $0.title, artist: $0.artist) }
            ?? track.display
        let song = AppleSongPlayback.ownSong(track, shown: shown)
        if let known = numberByID[song.id] { return known }
        if let caption = Self.caption(song.title, song.artist), let known = numberByCaption[caption], !used.contains(known) {
            numberByID[song.id] = known
            // Из двух записей берём ту, что играет без интернета
            if isOnDevice, !entries[known - 1].isOnDevice { entries[known - 1] = Entry(song: song, isOnDevice: true) }
            return known
        }
        return append(song, isOnDevice: isOnDevice)
    }

    @discardableResult
    private mutating func append(_ song: AppleSong, isOnDevice: Bool) -> Int {
        entries.append(Entry(song: song, isOnDevice: isOnDevice))
        let number = entries.count
        numberByID[song.id] = number
        if let caption = Self.caption(song.title, song.artist), numberByCaption[caption] == nil { numberByCaption[caption] = number }
        for key in Self.keys(title: song.title, artist: song.artist) { numbersByKey[key, default: []].append(number) }
        return number
    }

    /// Жанр и год — только то, что Apple Music уже прислал для этих песен: ждать сотню ответов незачем
    private mutating func addNotes() async {
        let songs = entries.prefix(lastOwn).map { (title: $0.song.title, artist: $0.song.artist) }
        let calendar = Calendar(identifier: .gregorian)
        for (index, info) in await AppleMusicCatalog.shared.known(songs).enumerated() {
            guard let info = info else { continue }
            let year = info.releaseDate.map { String(calendar.component(.year, from: $0)) }
            entries[index].note = [info.genre, year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    // MARK: Одна и та же песня

    private static func isUnknown(_ artist: String) -> Bool {
        TrackText.isPlaceholder(artist: artist) || artist == TrackText.unknownArtist
            || WaveBuilder.placeholderArtists.contains(WaveBuilder.artistKey(artist))
    }

    /// «zivert|ятл». Приглашённых исполнителей в названии не считаем, остальные пометки (ремикс, концерт) — часть названия
    private static func caption(_ title: String, _ artist: String) -> String? {
        guard !isUnknown(artist) else { return nil }
        let guest = "\\s*(?:[(\\[]\\s*(?:feat|ft|featuring|при уч)[^)\\]]*[)\\]]|\\s(?:feat|ft)\\.? .*$)"
        let name = AppleMusicCatalog.normalized(
            title.replacingOccurrences(of: guest, with: "", options: [.regularExpression, .caseInsensitive]))
        return name.isEmpty ? nil : WaveBuilder.artistKey(artist) + "|" + name
    }

    /// Ключи песни — по одному на каждого из исполнителей: «Zivert — ЯТЛ» и «Зиверт — ятл» дают один и тот же
    private static func keys(title: String, artist: String) -> [String] {
        guard !isUnknown(artist) else { return [] }
        let song = titleKey(title)
        guard !song.isEmpty else { return [] }
        var seen = Set<String>()
        return WaveBuilder.artists(in: artist).map(NameMatching.nameKey)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .map { $0 + "|" + song }
    }

    private static func titleKey(_ title: String) -> String {
        guard let main = NameMatching.titleParts(title).first else { return "" }
        let key = NameMatching.nameKey(main)
        guard !key.isEmpty else { return "" }
        // «Часть 1» и «Часть 11» для `nameKey` одно и то же, поэтому цифры — отдельно
        let digits = main.filter { $0.isNumber }
        let rest = title.lowercased().components(separatedBy: main.lowercased()).dropFirst().joined(separator: " ")
        return ([key + "#" + digits] + TrackQuality.recordingMarks(rest).sorted()).joined(separator: "+")
    }

    /// Номер песни, которую назвали словами, если она у пользователя есть (или уже находилась в этом разговоре)
    func number(title: String, artist: String) -> Int? {
        let candidates: [Int]
        if artist.isEmpty {
            // Исполнителя не назвали: своя песня подходит, только если такая одна
            let key = Self.titleKey(title)
            let same = entries.indices.filter { !key.isEmpty && Self.titleKey(entries[$0].song.title) == key }
            candidates = same.count == 1 ? [same[0] + 1] : []
        } else {
            candidates = Self.keys(title: title, artist: artist).flatMap { numbersByKey[$0] ?? [] }.sorted()
        }
        let wanted = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(title))
        return candidates.first {
            AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(entries[$0 - 1].song.title)) == wanted
        } ?? candidates.first
    }

    func number(of songID: String) -> Int? {
        numberByID[songID]
    }

    func isOwn(_ number: Int) -> Bool {
        number <= lastOwn
    }

    // MARK: Текст для модели

    /// Дальше этого строки не пишем: у библиотек в тысячи песен список съел бы весь запрос
    private static let lineLimit = 1500

    var text: String {
        guard lastOwn > 0 else { return "Пока ничего: ни избранного, ни песен в медиатеке, ни плейлистов." }
        var parts: [String] = []
        func section(_ title: String, _ numbers: ClosedRange<Int>?) {
            guard let numbers = numbers else { return }
            let shown = numbers.clamped(to: 1...max(Self.lineLimit, numbers.lowerBound))
            var lines = ["\(title) — \(numbers.count):"]
            if numbers.lowerBound <= Self.lineLimit { lines.append(self.lines(Array(shown))) }
            if numbers.upperBound > Self.lineLimit {
                let hidden = Array(max(numbers.lowerBound, Self.lineLimit + 1)...numbers.upperBound)
                lines.append("Ещё \(hidden.count) не поместились, исполнители: \(artists(of: hidden)). Их называй словами, а не номером.")
            }
            parts.append(lines.joined(separator: "\n"))
        }
        section("♥ Избранное, свежие первыми", lastFavorite > 0 ? 1...lastFavorite : nil)
        section("Остальная медиатека, свежие первыми", lastInLibrary > lastFavorite ? (lastFavorite + 1)...lastInLibrary : nil)
        section("Есть только в плейлистах", lastOwn > lastInLibrary ? (lastInLibrary + 1)...lastOwn : nil)
        if !playlists.isEmpty {
            parts.append("Плейлисты:\n" + playlists.enumerated().map { index, playlist in
                "P\(index + 1) «\(playlist.name)» — \(playlist.numbers.count): "
                    + (playlist.numbers.isEmpty ? "пустой" : Self.compact(playlist.numbers))
            }.joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }

    /// «12. Zivert — ЯТЛ (Поп, 2019) ⬇»
    func line(_ number: Int) -> String {
        let entry = entries[number - 1]
        return "\(number). \(entry.song.artist) — \(entry.song.title)"
            + (entry.note.isEmpty ? "" : " (\(entry.note))") + (entry.isOnDevice ? " ⬇" : "")
    }

    func lines(_ numbers: [Int]) -> String {
        numbers.map(line).joined(separator: "\n")
    }

    private func artists(of numbers: [Int]) -> String {
        var counts: [String: Int] = [:]
        for number in numbers { counts[WaveBuilder.primaryArtist(entries[number - 1].song.artist), default: 0] += 1 }
        return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(80).map { "\($0.key) (\($0.value))" }.joined(separator: ", ")
    }

    /// 1, 2, 3, 7 → «1-3, 7» (порядок сохраняется)
    static func compact(_ numbers: [Int]) -> String {
        var parts: [String] = []
        var index = 0
        while index < numbers.count {
            var end = index
            while end + 1 < numbers.count, numbers[end + 1] == numbers[end] + 1 { end += 1 }
            parts.append(end > index + 1 ? "\(numbers[index])-\(numbers[end])" : numbers[index...end].map(String.init).joined(separator: ", "))
            index = end + 1
        }
        return parts.joined(separator: ", ")
    }

    /// Плейлист из этого разговора: свои песни — номерами, найденные в каталоге — ещё и с названием
    func summary(of songs: [AppleSong]) -> String {
        var parts: [String] = []
        var own: [Int] = []
        func flush() {
            if !own.isEmpty { parts.append(Self.compact(own)) }
            own = []
        }
        var named = 0
        for song in songs {
            // В плейлисте на сотни песен хватит и первых названий: остальные модель возьмёт по номерам
            if let number = numberByID[song.id], isOwn(number) || named >= 80 {
                own.append(number)
            } else {
                flush()
                named += 1
                parts.append((numberByID[song.id].map { "\($0). " } ?? "") + "\(song.artist) — \(song.title)")
            }
        }
        flush()
        return parts.joined(separator: "; ")
    }

    // MARK: Ответ модели

    private enum Item {
        case numbers([Int])
        case named(title: String, artist: String)
        /// Все песни исполнителя или альбом целиком
        case whole(AssistantPlaylist.Request)
    }

    /// Песни из ответа по порядку и без повторов: 12, "40-55", "♥", "P2", {"title", "artist"}. Названное словами,
    /// но уже имеющееся у пользователя тоже становится его песней
    func picks(_ items: [Any], except: [Any] = []) -> [Pick] {
        var result: [Pick] = []
        var used = Set(except.flatMap(decode).flatMap(numbers(of:)))
        var named = Set<String>()
        func take(_ number: Int) {
            guard used.insert(number).inserted else { return }
            let song = entries[number - 1].song
            result.append(Pick(request: .init(title: song.title, artist: song.artist, songID: song.id), song: song))
        }
        for item in items.flatMap(decode) {
            switch item {
            case .numbers(let numbers):
                numbers.forEach(take)
            case .named(let title, let artist):
                if let number = number(title: title, artist: artist) {
                    take(number)
                } else {
                    let request = AssistantPlaylist.Request(title: title, artist: artist)
                    if named.insert(request.key).inserted { result.append(Pick(request: request, song: nil)) }
                }
            case .whole(let request):
                if named.insert(request.key).inserted { result.append(Pick(request: request, song: nil)) }
            }
        }
        return result
    }

    /// Песни пользователя, о которых в ответе уже сказано: взятые в плейлисты и названные лишними
    func numbers(in answer: AssistantAnswer) -> Set<Int> {
        Set(answer.lists.flatMap { $0.songs + $0.except }.flatMap(decode).flatMap(numbers(of:)))
    }

    private func numbers(of item: Item) -> [Int] {
        switch item {
        case .numbers(let numbers): return numbers
        case .named(let title, let artist): return number(title: title, artist: artist).map { [$0] } ?? []
        case .whole: return []
        }
    }

    /// Плейлист, в который просят добавить песни: «♥», «P2» или его название
    func target(_ text: String) -> (id: UUID, name: String)? {
        if Self.isHeart(text) { return (PlaylistManager.favoritesUUID, "Избранные песни") }
        let name = AppleMusicCatalog.normalized(text)
        let playlist = playlistNumber(text).map { playlists[$0 - 1] } ?? playlists.first { AppleMusicCatalog.normalized($0.name) == name }
        return playlist.map { ($0.id, $0.name) }
    }

    /// Список взят целиком («♥» или «P2»): искать в нём пропущенное незачем
    func isWhole(_ items: [Any]) -> Bool {
        items.contains { item in
            guard let text = item as? String else { return false }
            return wholeList(text) != nil
        }
    }

    private func decode(_ item: Any) -> [Item] {
        if let list = item as? [Any] { return list.flatMap(decode) }
        if let song = item as? [String: Any] {
            for key in ["id", "number", "n"] {
                if let value = song[key], let numbers = numbers(in: value) { return [.numbers(numbers)] }
            }
            let title = Self.trimmed(song["title"] ?? song["name"] ?? song["song"]), artist = Self.trimmed(song["artist"])
            if !title.isEmpty { return [.named(title: title, artist: artist)] }
            let everythingOf = Self.trimmed(song["allOf"]), album = Self.trimmed(song["album"])
            if !everythingOf.isEmpty { return [.whole(.init(title: "", artist: everythingOf, whole: .artist))] }
            return album.isEmpty ? [] : [.whole(.init(title: album, artist: artist, whole: .album))]
        }
        if let numbers = numbers(in: item) { return [.numbers(numbers)] }
        // «Исполнитель — Название» строкой
        guard let line = item as? String else { return [] }
        for separator in [" — ", " – ", " - "] {
            guard let range = line.range(of: separator) else { continue }
            let title = Self.trimmed(String(line[range.upperBound...])), artist = Self.trimmed(String(line[..<range.lowerBound]))
            if !title.isEmpty { return [.named(title: title, artist: artist)] }
        }
        return []
    }

    private static func trimmed(_ value: Any?) -> String {
        (value as? String ?? "").trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "«»\"")))
    }

    /// nil — это не номер; номера, которых нет в списке, пропускаются
    private func numbers(in value: Any) -> [Int]? {
        if let number = value as? Int { return entries.indices.contains(number - 1) ? [number] : [] }
        guard let raw = value as? String else { return nil }
        let text = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "№#")))
        if let whole = wholeList(text) { return whole }
        if let number = Int(text) { return entries.indices.contains(number - 1) ? [number] : [] }
        let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count > 1 {
            let lists = parts.map(numbers)
            return lists.contains { $0 == nil } ? nil : lists.compactMap { $0 }.flatMap { $0 }
        }
        // «40-55» и «12. Кино — Перемен»
        if let match = Self.groups("^(\\d{1,6})\\s*(?:-|–|—|\\.{2,3}|…)\\s*(\\d{1,6})$", in: text),
           let first = Int(match[0]), let last = Int(match[1]) {
            let low = max(min(first, last), 1), high = min(max(first, last), entries.count)
            return low <= high ? Array(low...high) : []
        }
        if let match = Self.groups("^(\\d{1,6})[.)]\\s+\\S.* [—–-] .+$", in: text), let number = Int(match[0]) {
            return entries.indices.contains(number - 1) ? [number] : nil
        }
        return nil
    }

    /// «♥» — всё избранное, «P2» — плейлист (и кириллицей: «П2», «Р2»)
    private func wholeList(_ raw: String) -> [Int]? {
        if Self.isHeart(raw) { return Array(1..<(lastFavorite + 1)) }
        return playlistNumber(raw).map { playlists[$0 - 1].numbers }
    }

    /// «♥», «❤» и «❤️» — одно и то же
    private static func isHeart(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count == 1 && [0x2665, 0x2764].contains(text.unicodeScalars.first?.value ?? 0)
    }

    /// Номер плейлиста из «P2»; nil — это не плейлист пользователя
    func playlistNumber(_ text: String) -> Int? {
        guard let match = Self.groups("^\\s*[PpРрПп]\\s?(\\d{1,4})\\s*$", in: text),
              let number = Int(match[0]), playlists.indices.contains(number - 1) else { return nil }
        return number
    }

    private static func groups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
}
