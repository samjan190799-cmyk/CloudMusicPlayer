import Foundation

/// Поиск по названию и исполнителю — для ассистента, волны и списков из Яндекс Музыки: в Apple Music, а без доступа к нему
/// (или когда он молчит) — в открытых каталогах.
/// Другую песню с похожим названием не берём: честное «не нашлась» лучше, чем не та песня
enum AppleSongSearch {
    enum Outcome {
        case found(AppleSong)
        /// Каталог ответил, но такой песни в нём нет
        case notFound
        /// Каталог не ответил: нет сети или сбой
        case noAnswer
    }

    /// `isThorough` — нужна именно эта песня: пробуем и другие написания, а после сбоя спрашиваем ещё раз
    static func find(title: String, artist: String, isThorough: Bool) async -> Outcome {
        guard AppleAnswers.isOpen else { return await OpenCatalog.shared.find(title: title, artist: artist) }
        let started = Date()
        var asked = Set<String>()
        // Похожая, но не точно та: остаётся, если по другим написаниям точной не найдётся
        var similar: AppleSong? = nil
        for term in terms(title: title, artist: artist, isThorough: isThorough) {
            guard asked.insert(term.lowercased()).inserted, !Task.isCancelled else { continue }
            var answer = await search(term)
            if answer == nil, isThorough {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                answer = await search(term)
            }
            AppleAnswers.note(isAnswered: answer != nil, askedAt: started)
            guard let songs = answer?.songs else {
                if let similar = similar { return .found(similar) }
                return await OpenCatalog.shared.find(title: title, artist: artist)
            }
            guard let (song, isExact) = best(in: songs, title: title, artist: artist) else { continue }
            if isExact || !isThorough { return .found(song) }
            similar = similar ?? song
        }
        return similar.map(Outcome.found) ?? .notFound
    }

    private static func search(_ term: String) async -> AppleSearchResults? {
        await withDeadline(8) { try? await AppleCatalog.search(term, limit: 8) }
    }

    private static func terms(title: String, artist: String, isThorough: Bool) -> [String] {
        var terms = ["\(artist) \(title)"]
        if isThorough {
            let clean = AppleSongPlayback.cleanTitle(title)
            let primary = AppleSongPlayback.primaryArtist(artist)
            terms.append("\(primary) \(clean)")
            // В каталоге имя бывает латиницей («Сирушо» → «Sirusho»), название — тоже
            if let latin = NameMatching.latinName(primary) {
                terms.append("\(latin) \(clean)")
                if let latinTitle = NameMatching.latinName(clean) { terms.append("\(latin) \(latinTitle)") }
            }
            // Исполнитель записан совсем иначе — ищем по одному названию, исполнителя сверяем сами
            terms.append(clean)
        }
        return terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Песня, у которой совпали и название, и исполнитель. `isExact` — то самое название и обычная запись,
    /// а не похожее название, ремикс или концерт
    static func best(in songs: [AppleSong], title: String, artist: String) -> (song: AppleSong, isExact: Bool)? {
        let primary = AppleSongPlayback.primaryArtist(artist)
        let wantedArtist = AppleMusicCatalog.normalized(primary)
        var best: (song: AppleSong, distance: Int)? = nil
        for song in songs {
            let songArtist = AppleMusicCatalog.normalized(song.artist)
            guard wantedArtist.isEmpty || songArtist.contains(wantedArtist)
                    || (!songArtist.isEmpty && wantedArtist.contains(songArtist))
                    || NameMatching.contains(song.artist, primary),
                  var distance = distance(song.title, title) else { continue }
            if TrackQuality.recordingMarks(song.title) != TrackQuality.recordingMarks(title) { distance += 3 }
            if distance < best?.distance ?? .max { best = (song, distance) }
        }
        return best.map { ($0.song, $0.distance < 2) }
    }

    /// 0 — название то же, 1 — с пометкой («Bohemian Rhapsody - Remastered 2011»), 2 — похоже, nil — другая песня:
    /// «Love» и «Love Story» начинаются одинаково, но это не одно и то же
    private static func distance(_ candidate: String, _ wanted: String) -> Int? {
        let a = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(candidate))
        let b = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(wanted))
        guard !a.isEmpty, !b.isEmpty else { return nil }
        if a == b { return 0 }
        func main(_ title: String) -> String { AppleMusicCatalog.normalized(NameMatching.titleParts(title).first ?? title) }
        if main(candidate) == main(wanted) { return 1 }
        // «Часть 1» и «Часть 11» тоже похожи только на вид
        guard a.filter({ $0.isNumber }) == b.filter({ $0.isNumber }) else { return nil }
        let isBeginning = (a.hasPrefix(b) || b.hasPrefix(a)) && min(a.count, b.count) * 5 >= max(a.count, b.count) * 3
        return isBeginning || NameMatching.titlesAlike(candidate, wanted) ? 2 : nil
    }

    // MARK: Всё у исполнителя и альбом целиком

    /// Все песни исполнителя. nil — каталог не ответил, пусто — исполнителя с таким именем в нём нет
    static func everything(by artist: String) async -> [AppleSong]? {
        guard let found = try? await AppleCatalog.search(artist, limit: 15).artists else { return nil }
        let key = NameMatching.nameKey(artist)
        guard let item = found.first(where: { NameMatching.nameKey($0.name) == key })
                ?? found.first(where: { NameMatching.contains($0.name, artist) }) else { return [] }
        guard let detail = try? await AppleCatalog.artist(id: item.id) else { return nil }
        return withoutCopies(await AppleCatalog.allSongs(of: detail).songs)
    }

    /// Альбом по порядку. nil — каталог не ответил, пусто — такого альбома нет
    static func album(_ title: String, artist: String) async -> [AppleSong]? {
        let term = "\(artist) \(title)".trimmingCharacters(in: .whitespaces)
        guard let found = try? await AppleCatalog.search(term, limit: 15).albums else { return nil }
        let key = NameMatching.nameKey(artist), name = AppleMusicCatalog.normalized(title)
        let albums = found.filter { artist.isEmpty || NameMatching.nameKey($0.artist) == key || NameMatching.contains($0.artist, artist) }
        guard let album = albums.first(where: { AppleMusicCatalog.normalized($0.title) == name })
                ?? albums.first(where: { NameMatching.titlesAlike($0.title, title) }) else { return [] }
        return try? await AppleCatalog.album(id: album.id)?.songs
    }

    /// Концертная запись, минусовка или ускоренная версия не нужны, если есть обычная. Ремиксы остаются
    static func withoutCopies(_ songs: [AppleSong]) -> [AppleSong] {
        func name(_ song: AppleSong) -> String { AppleMusicCatalog.normalized(NameMatching.titleParts(song.title).first ?? song.title) }
        func isCopy(_ song: AppleSong) -> Bool {
            !TrackQuality.recordingMarks(song.title).subtracting(["mix", "remix", "ремикс"]).isEmpty
        }
        let plain = Set(songs.filter { !isCopy($0) }.map(name))
        return songs.filter { !isCopy($0) || !plain.contains(name($0)) }
    }
}
