import Foundation

// MARK: - Модели каталога YouTube Music

enum MusicItemKind: String, Codable {
    case song
    case video
    case album
    case artist
    case playlist
    /// Канал обычного YouTube (лейблы, официальные каналы)
    case channel
}

/// Один элемент выдачи или карусели: песня, видео, альбом, исполнитель или плейлист
struct MusicItem: Identifiable, Hashable {
    let kind: MusicItemKind
    /// videoId для песен и видео, browseId для альбомов, исполнителей и плейлистов
    let id: String
    let title: String
    let subtitle: String
    let artist: String
    let thumbnailURL: URL?
    let duration: Int
}

/// Группа элементов на странице («Альбомы», «Синглы», «Похожие исполнители»…)
struct MusicSection: Identifiable {
    let id: String
    let title: String
    let items: [MusicItem]
}

/// Страница альбома, плейлиста или исполнителя
struct MusicPage {
    var browseId: String
    var kind: MusicItemKind
    var title: String
    var artist: String
    var artistBrowseId: String?
    /// «Альбом • 2021»
    var subtitle: String
    /// «12 треков • 45 минут»
    var detail: String
    var description: String
    var coverURL: URL?
    var tracks: [YouTubeTrack]
    var sections: [MusicSection]
}

/// Что искать в каталоге
enum MusicSearchScope: String, CaseIterable, Identifiable {
    case all
    case songs
    case albums
    case artists
    case channels
    case playlists
    case videos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .songs: return "Песни"
        case .albums: return "Альбомы"
        case .artists: return "Исполнители"
        case .channels: return "Каналы"
        case .playlists: return "Плейлисты"
        case .videos: return "Видео"
        }
    }

    /// Параметр фильтра поиска YouTube Music
    var params: String? {
        switch self {
        case .all: return nil
        case .songs: return "EgWKAQIIAWoKEAoQAxAEEAkQBQ=="
        case .videos: return "EgWKAQIQAWoMEA4QChADEAQQCRAF"
        case .albums: return "EgWKAQIYAWoMEA4QChADEAQQCRAF"
        case .artists: return "EgWKAQIgAWoMEA4QChADEAQQCRAF"
        case .playlists: return "Eg-KAQwIABAAGAAgACgBMABqChAEEAMQCRAFEAo="
        // Каналы ищутся в обычном YouTube (YouTubeChannelAPI), а не в каталоге YouTube Music
        case .channels: return nil
        }
    }

    var itemKind: MusicItemKind? {
        switch self {
        case .all: return nil
        case .songs: return .song
        case .videos: return .video
        case .albums: return .album
        case .artists: return .artist
        case .channels: return .channel
        case .playlists: return .playlist
        }
    }
}

// MARK: - Клиент

/// Запросы к каталогу YouTube Music (InnerTube, клиент WEB_REMIX): поиск по альбомам, исполнителям и
/// плейлистам, страницы альбомов, плейлистов и исполнителей. Ответы разбираются обходом всего дерева —
/// Google часто меняет вложенность, а сами «рендереры» стабильны.
enum YouTubeMusicAPI {
    static let clientVersion = "1.20251110.01.00"

    struct SearchResult {
        var items: [MusicItem]
        var nextToken: String?
        /// «Лучший результат» общей выдачи — обычно официальная страница исполнителя
        var topResult: MusicItem? = nil
    }

    // MARK: Поиск

    /// Поиск по каталогу. Для фильтра сначала используется серверный параметр, а если он ничего не вернул —
    /// обычная выдача, отфильтрованная на устройстве.
    static func search(query: String, scope: MusicSearchScope, continuation: String? = nil) async -> SearchResult? {
        guard var result = await searchRequest(query: query, params: scope.params, continuation: continuation) else {
            return nil
        }
        guard let wanted = scope.itemKind else { return result }

        result.items = result.items.filter { $0.kind == wanted }
        if result.items.isEmpty && continuation == nil && scope.params != nil {
            if let fallback = await searchRequest(query: query, params: nil, continuation: nil) {
                var items = fallback.items.filter { $0.kind == wanted }
                // Исполнитель в общей выдаче часто есть только в карточке «Лучший результат»
                if let top = fallback.topResult, top.kind == wanted, !items.contains(where: { $0.id == top.id }) {
                    items.insert(top, at: 0)
                }
                result = SearchResult(items: items, nextToken: nil, topResult: fallback.topResult)
            }
        }
        return result
    }

    private static func searchRequest(query: String, params: String?, continuation: String?) async -> SearchResult? {
        var payload: [String: Any] = ["query": query]
        if let params = params {
            payload["params"] = params
        }
        guard let root = await post(path: "search", payload: payload, continuation: continuation) else {
            return nil
        }
        return parseSearch(root: root)
    }

    static func parseSearch(root: [String: Any]) -> SearchResult {
        var rows: [[String: Any]] = []
        var tokens: [String] = []
        var cards: [[String: Any]] = []
        for key in ["contents", "continuationContents", "onResponseReceivedCommands", "onResponseReceivedActions"] {
            if let node = root[key] {
                collectRows(node, rows: &rows, tokens: &tokens, cards: &cards)
            }
        }
        let topResult = cards.lazy.compactMap { parseTopCard($0) }.first

        var seen = Set<String>()
        var items: [MusicItem] = []
        for row in rows {
            guard let item = parseSearchRow(row) else { continue }
            let key = item.kind.rawValue + ":" + item.id
            if seen.insert(key).inserted {
                items.append(item)
            }
        }
        return SearchResult(items: items, nextToken: tokens.first, topResult: topResult)
    }

    /// Карточка «Лучший результат» (`musicCardShelfRenderer`): исполнитель, альбом, песня или видео
    private static func parseTopCard(_ card: [String: Any]) -> MusicItem? {
        guard let titleNode = card["title"] as? [String: Any],
              let firstRun = (titleNode["runs"] as? [[String: Any]])?.first else { return nil }
        let title = (firstRun["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let subtitleRuns = runs(of: card["subtitle"])
        var parts = splitParts(subtitleRuns.map(\.text).joined())
        let linkedArtists = subtitleRuns
            .filter { ($0.browseId ?? "").hasPrefix("UC") }
            .map(\.text)
        let thumbnail = thumbnailURL(in: card["thumbnail"], size: 544)
        let endpoint = (firstRun["navigationEndpoint"] as? [String: Any]) ?? (card["onTap"] as? [String: Any])

        if let endpoint = endpoint,
           let browse = endpoint["browseEndpoint"] as? [String: Any],
           let browseId = browse["browseId"] as? String,
           let kind = kindForBrowse(id: browseId, pageType: pageType(of: endpoint)) {
            if let first = parts.first, dropLabels.contains(first.lowercased()) {
                parts.removeFirst()
            }
            let artist = kind == .artist ? title : (linkedArtists.first ?? parts.dropFirst().first ?? "")
            return MusicItem(
                kind: kind,
                id: browseId,
                title: title,
                subtitle: parts.joined(separator: " • "),
                artist: artist,
                thumbnailURL: thumbnail,
                duration: 0
            )
        }

        if let watch = endpoint?["watchEndpoint"] as? [String: Any],
           let videoId = watch["videoId"] as? String, !videoId.isEmpty {
            var duration = 0
            if let last = parts.last, looksLikeDuration(last) {
                duration = parseDuration(last)
                parts.removeLast()
            }
            var kind: MusicItemKind = .song
            if let first = parts.first {
                let lowered = first.lowercased()
                if videoLabels.contains(lowered) { kind = .video }
                if dropLabels.contains(lowered) { parts.removeFirst() }
            }
            return MusicItem(
                kind: kind,
                id: videoId,
                title: title,
                subtitle: parts.joined(separator: " • "),
                artist: linkedArtists.first ?? parts.first ?? "YouTube Music",
                thumbnailURL: thumbnail ?? URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"),
                duration: duration
            )
        }
        return nil
    }

    // MARK: Страницы

    /// Страница альбома (`MPREb_…`), плейлиста (`VL…`) или исполнителя (`UC…`)
    static func browse(id: String) async -> MusicPage? {
        guard let root = await post(path: "browse", payload: ["browseId": id]) else {
            return nil
        }
        return parsePage(root: root, browseId: id)
    }

    /// Подборки главной страницы YouTube Music («Новые релизы» и т.п.)
    static func browseSections(id: String) async -> [MusicSection]? {
        guard let root = await post(path: "browse", payload: ["browseId": id]) else {
            return nil
        }
        return parsePage(root: root, browseId: id).sections
    }

    static func parsePage(root: [String: Any], browseId: String) -> MusicPage {
        var kind: MusicItemKind = .album
        if browseId.hasPrefix("UC") {
            kind = .artist
        } else if browseId.hasPrefix("VL") || browseId.hasPrefix("PL") {
            kind = .playlist
        }

        var page = MusicPage(
            browseId: browseId,
            kind: kind,
            title: "",
            artist: "",
            artistBrowseId: nil,
            subtitle: "",
            detail: "",
            description: "",
            coverURL: nil,
            tracks: [],
            sections: []
        )

        if let header = findHeader(in: root) {
            page.title = plainText(header["title"])
            let subtitleRuns = runs(of: header["subtitle"])
            page.subtitle = subtitleRuns.map(\.text).joined()
            // Исполнитель альбома: отдельная строка над названием или ссылки в подзаголовке
            let strapline = runs(of: header["straplineTextOne"])
            let artistRuns = (strapline + subtitleRuns).filter { run in
                (run.browseId ?? "").hasPrefix("UC")
            }
            if let first = artistRuns.first {
                page.artistBrowseId = first.browseId
            }
            var artistNames: [String] = []
            for run in artistRuns where !artistNames.contains(run.text) {
                artistNames.append(run.text)
            }
            page.artist = artistNames.joined(separator: ", ")
            if page.artist.isEmpty, kind == .playlist {
                page.artist = strapline.map(\.text).joined()
            }
            page.detail = plainText(header["secondSubtitle"])
            page.description = descriptionText(in: header)
            let coverNode: Any = header["thumbnail"] ?? header["foregroundThumbnail"] ?? header
            page.coverURL = thumbnailURL(in: coverNode, size: 800)
            if kind == .artist, page.subtitle.isEmpty {
                page.subtitle = plainText(findValue(forKey: "subscriberCountText", in: header))
            }
            // У страницы исполнителя «автор» треков — он сам
            if kind == .artist, page.artist.isEmpty {
                page.artist = page.title
            }
        }

        var tracks: [YouTubeTrack] = []
        var sections: [MusicSection] = []
        var seenTracks = Set<String>()
        let coverString = page.coverURL?.absoluteString
        collectPage(
            root,
            kind: kind,
            fallbackArtist: page.artist,
            coverString: kind == .album ? coverString : nil,
            tracks: &tracks,
            seenTracks: &seenTracks,
            sections: &sections
        )
        page.tracks = tracks
        page.sections = sections

        if page.coverURL == nil {
            let backgroundNode: Any = root["background"] ?? root
            page.coverURL = thumbnailURL(in: backgroundNode, size: 800)
        }
        return page
    }

    // MARK: Сеть

    static func post(path: String, payload extra: [String: Any], continuation: String? = nil) async -> [String: Any]? {
        var urlString = "https://music.youtube.com/youtubei/v1/\(path)?prettyPrint=false"
        if let token = continuation {
            let encoded = encodeQueryValue(token)
            urlString += "&ctoken=\(encoded)&continuation=\(encoded)&type=next"
        }
        guard let url = URL(string: urlString) else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        if let visitorData = UserDefaults.standard.string(forKey: "com.samvel.cloudmusicplayer.visitorData") {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        var payload = extra
        payload["context"] = [
            "client": [
                "clientName": "WEB_REMIX",
                "clientVersion": clientVersion,
                "hl": "ru",
                "gl": "RU"
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                print("YouTubeMusicAPI: \(path) HTTP \(status)")
                return nil
            }
            return root
        } catch {
            print("YouTubeMusicAPI: \(path) ошибка: \(error.localizedDescription)")
            return nil
        }
    }

    private static func encodeQueryValue(_ value: String) -> String {
        if value.contains("%") { return value }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: Разбор — общие куски

    private struct Run {
        let text: String
        let browseId: String?
    }

    private static func runs(of node: Any?) -> [Run] {
        guard let dict = node as? [String: Any], let list = dict["runs"] as? [[String: Any]] else { return [] }
        return list.map { run in
            let text = run["text"] as? String ?? ""
            let endpoint = run["navigationEndpoint"] as? [String: Any]
            let browse = endpoint?["browseEndpoint"] as? [String: Any]
            return Run(text: text, browseId: browse?["browseId"] as? String)
        }
    }

    private static func plainText(_ node: Any?) -> String {
        guard let dict = node as? [String: Any] else { return "" }
        if dict["runs"] != nil {
            return runs(of: dict).map(\.text).joined()
        }
        return dict["simpleText"] as? String ?? ""
    }

    private static func findValue(forKey key: String, in node: Any) -> Any? {
        if let dict = node as? [String: Any] {
            if let value = dict[key] { return value }
            for childKey in dict.keys.sorted() {
                if let child = dict[childKey], child is [String: Any] || child is [Any],
                   let found = findValue(forKey: key, in: child) {
                    return found
                }
            }
        } else if let array = node as? [Any] {
            for child in array {
                if let found = findValue(forKey: key, in: child) { return found }
            }
        }
        return nil
    }

    private static let headerKeys = [
        "musicResponsiveHeaderRenderer",
        "musicDetailHeaderRenderer",
        "musicImmersiveHeaderRenderer",
        "musicVisualHeaderRenderer"
    ]

    private static func findHeader(in node: Any) -> [String: Any]? {
        if let dict = node as? [String: Any] {
            for key in headerKeys {
                if let header = dict[key] as? [String: Any] { return header }
            }
            for key in dict.keys.sorted() {
                if let child = dict[key], child is [String: Any] || child is [Any],
                   let found = findHeader(in: child) {
                    return found
                }
            }
        } else if let array = node as? [Any] {
            for child in array {
                if let found = findHeader(in: child) { return found }
            }
        }
        return nil
    }

    private static func descriptionText(in header: [String: Any]) -> String {
        // Описание лежит либо сразу в `description.runs`, либо глубже — в `musicDescriptionShelfRenderer`
        var node: Any? = findValue(forKey: "description", in: header)
        for _ in 0..<3 {
            guard let current = node else { break }
            let text = plainText(current)
            if !text.isEmpty { return text }
            node = findValue(forKey: "description", in: current)
        }
        return ""
    }

    /// Самая крупная картинка из первого найденного списка `thumbnails`
    private static func thumbnailURL(in node: Any?, size: Int) -> URL? {
        guard let node = node, let list = findValue(forKey: "thumbnails", in: node) as? [[String: Any]] else {
            return nil
        }
        var best: (width: Int, url: String)?
        for entry in list {
            guard let url = entry["url"] as? String else { continue }
            let width = (entry["width"] as? Int) ?? 0
            if best == nil || width >= best!.width {
                best = (width, url)
            }
        }
        guard let url = best?.url else { return nil }
        return resizedThumbnail(url, size: size)
    }

    /// Картинки googleusercontent принимают размер в хвосте ссылки (`=w544-h544-l90-rj`)
    static func resizedThumbnail(_ string: String, size: Int) -> URL? {
        var value = string
        if value.hasPrefix("//") {
            value = "https:" + value
        }
        if value.contains("googleusercontent.com") || value.contains("ggpht.com") {
            if let equals = value.lastIndex(of: "="),
               let slash = value.lastIndex(of: "/"),
               equals > slash {
                value = String(value[..<equals]) + "=w\(size)-h\(size)-l90-rj"
            }
        }
        return URL(string: value)
    }

    private static func parseDuration(_ string: String) -> Int {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
        let numbers = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == parts.count, numbers.count > 1 else { return 0 }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    private static func looksLikeDuration(_ string: String) -> Bool {
        parseDuration(string) > 0
    }

    // MARK: Разбор — выдача поиска

    private static func collectRows(
        _ node: Any,
        rows: inout [[String: Any]],
        tokens: inout [String],
        cards: inout [[String: Any]]
    ) {
        if let dict = node as? [String: Any] {
            if let row = dict["musicResponsiveListItemRenderer"] as? [String: Any] {
                rows.append(row)
                return
            }
            // Карточку запоминаем, но внутрь тоже заходим: в ней бывают строки песен
            if let card = dict["musicCardShelfRenderer"] as? [String: Any] {
                cards.append(card)
            }
            if let next = dict["nextContinuationData"] as? [String: Any],
               let token = next["continuation"] as? String {
                tokens.append(token)
            }
            if let command = dict["continuationCommand"] as? [String: Any],
               let token = command["token"] as? String {
                tokens.append(token)
            }
            for key in dict.keys.sorted() {
                if let value = dict[key], value is [String: Any] || value is [Any] {
                    collectRows(value, rows: &rows, tokens: &tokens, cards: &cards)
                }
            }
        } else if let array = node as? [Any] {
            for value in array {
                collectRows(value, rows: &rows, tokens: &tokens, cards: &cards)
            }
        }
    }

    private static func flexRuns(_ row: [String: Any], column: Int) -> [Run] {
        guard let columns = row["flexColumns"] as? [[String: Any]], columns.indices.contains(column),
              let renderer = columns[column]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] else {
            return []
        }
        return runs(of: renderer["text"])
    }

    private static func fixedColumnText(_ row: [String: Any]) -> String {
        guard let fixed = (row["fixedColumns"] as? [[String: Any]])?.first,
              let renderer = fixed["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any] else {
            return ""
        }
        return plainText(renderer["text"])
    }

    private static func splitParts(_ text: String) -> [String] {
        text.components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func videoId(in node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let data = dict["playlistItemData"] as? [String: Any],
               let id = data["videoId"] as? String, !id.isEmpty {
                return id
            }
            if let watch = dict["watchEndpoint"] as? [String: Any],
               let id = watch["videoId"] as? String, !id.isEmpty {
                return id
            }
            for key in dict.keys.sorted() {
                if let value = dict[key], value is [String: Any] || value is [Any],
                   let id = videoId(in: value) {
                    return id
                }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let id = videoId(in: value) { return id }
            }
        }
        return nil
    }

    private static func kindForBrowse(id: String, pageType: String?) -> MusicItemKind? {
        if let type = pageType?.uppercased() {
            if type.contains("ALBUM") || type.contains("AUDIOBOOK") { return .album }
            if type.contains("ARTIST") || type.contains("USER_CHANNEL") { return .artist }
            if type.contains("PLAYLIST") { return .playlist }
            if type.contains("PODCAST") || type.contains("EPISODE") { return nil }
        }
        if id.hasPrefix("MPREb_") { return .album }
        if id.hasPrefix("UC") { return .artist }
        if id.hasPrefix("VL") || id.hasPrefix("PL") || id.hasPrefix("RDCLAK") || id.hasPrefix("OLAK") { return .playlist }
        return nil
    }

    private static func pageType(of endpoint: [String: Any]) -> String? {
        guard let browse = endpoint["browseEndpoint"] as? [String: Any],
              let configs = browse["browseEndpointContextSupportedConfigs"] as? [String: Any],
              let music = configs["browseEndpointContextMusicConfig"] as? [String: Any] else {
            return nil
        }
        return music["pageType"] as? String
    }

    private static let videoLabels: Set<String> = ["видео", "video", "клип"]
    private static let dropLabels: Set<String> = [
        "песня", "song", "видео", "video", "клип", "исполнитель", "artist", "плейлист", "playlist"
    ]

    private static func parseSearchRow(_ row: [String: Any]) -> MusicItem? {
        let title = flexRuns(row, column: 0).map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let subtitleRuns = flexRuns(row, column: 1)
        var parts = splitParts(subtitleRuns.map(\.text).joined())
        let linkedArtists = subtitleRuns
            .filter { ($0.browseId ?? "").hasPrefix("UC") }
            .map(\.text)
        let thumbnail = thumbnailURL(in: row["thumbnail"], size: 544)

        // Альбом, исполнитель или плейлист — по ссылке всей строки
        if let endpoint = row["navigationEndpoint"] as? [String: Any],
           let browse = endpoint["browseEndpoint"] as? [String: Any],
           let browseId = browse["browseId"] as? String,
           let kind = kindForBrowse(id: browseId, pageType: pageType(of: endpoint)) {
            if let first = parts.first, dropLabels.contains(first.lowercased()) {
                parts.removeFirst()
            }
            var artist = linkedArtists.joined(separator: ", ")
            if artist.isEmpty {
                let skip = kind == .album ? 1 : 0
                artist = parts.dropFirst(skip).first ?? ""
                if kind == .artist { artist = title }
            }
            return MusicItem(
                kind: kind,
                id: browseId,
                title: title,
                subtitle: parts.joined(separator: " • "),
                artist: artist,
                thumbnailURL: thumbnail,
                duration: 0
            )
        }

        // Песня или видео
        guard let videoId = videoId(in: row) else { return nil }
        var duration = 0
        if let last = parts.last, looksLikeDuration(last) {
            duration = parseDuration(last)
            parts.removeLast()
        }
        if duration == 0 {
            duration = parseDuration(fixedColumnText(row))
        }
        var kind: MusicItemKind = .song
        if let first = parts.first {
            let lowered = first.lowercased()
            if videoLabels.contains(lowered) {
                kind = .video
            }
            if dropLabels.contains(lowered) {
                parts.removeFirst()
            }
        }
        let artist = linkedArtists.first ?? parts.first ?? "YouTube Music"
        return MusicItem(
            kind: kind,
            id: videoId,
            title: title,
            subtitle: parts.joined(separator: " • "),
            artist: artist,
            thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"),
            duration: duration
        )
    }

    // MARK: Разбор — страницы

    /// Обходит страницу: списки треков (`musicShelf`) превращает в треки, карусели и сетки — в секции
    private static func collectPage(
        _ node: Any,
        kind: MusicItemKind,
        fallbackArtist: String,
        coverString: String?,
        tracks: inout [YouTubeTrack],
        seenTracks: inout Set<String>,
        sections: inout [MusicSection]
    ) {
        if let dict = node as? [String: Any] {
            for key in ["musicShelfRenderer", "musicPlaylistShelfRenderer"] {
                if let shelf = dict[key] as? [String: Any] {
                    let rows = (shelf["contents"] as? [[String: Any]] ?? [])
                        .compactMap { $0["musicResponsiveListItemRenderer"] as? [String: Any] }
                    for row in rows {
                        if let track = parseTrackRow(
                            row,
                            kind: kind,
                            fallbackArtist: fallbackArtist,
                            coverString: coverString
                        ), seenTracks.insert(track.id).inserted {
                            tracks.append(track)
                        }
                    }
                }
            }
            if let carousel = dict["musicCarouselShelfRenderer"] as? [String: Any] {
                let headerNode: Any = carousel["header"] ?? [String: Any]()
                let title = plainText(findValue(forKey: "title", in: headerNode))
                let items = (carousel["contents"] as? [[String: Any]] ?? [])
                    .compactMap { $0["musicTwoRowItemRenderer"] as? [String: Any] }
                    .compactMap(parseTwoRowItem)
                appendSection(title: title, items: items, to: &sections)
            }
            if let grid = dict["gridRenderer"] as? [String: Any] {
                let headerNode: Any = grid["header"] ?? [String: Any]()
                let title = plainText(findValue(forKey: "title", in: headerNode))
                let items = (grid["items"] as? [[String: Any]] ?? [])
                    .compactMap { $0["musicTwoRowItemRenderer"] as? [String: Any] }
                    .compactMap(parseTwoRowItem)
                appendSection(title: title, items: items, to: &sections)
            }
            for key in dict.keys.sorted() {
                // Содержимое уже разобрано выше
                if ["musicShelfRenderer", "musicPlaylistShelfRenderer", "musicCarouselShelfRenderer", "gridRenderer"].contains(key) {
                    continue
                }
                if let child = dict[key], child is [String: Any] || child is [Any] {
                    collectPage(
                        child,
                        kind: kind,
                        fallbackArtist: fallbackArtist,
                        coverString: coverString,
                        tracks: &tracks,
                        seenTracks: &seenTracks,
                        sections: &sections
                    )
                }
            }
        } else if let array = node as? [Any] {
            for child in array {
                collectPage(
                    child,
                    kind: kind,
                    fallbackArtist: fallbackArtist,
                    coverString: coverString,
                    tracks: &tracks,
                    seenTracks: &seenTracks,
                    sections: &sections
                )
            }
        }
    }

    private static func appendSection(title: String, items rawItems: [MusicItem], to sections: inout [MusicSection]) {
        var seenIDs = Set<String>()
        let items = rawItems.filter { seenIDs.insert($0.id).inserted }
        guard !items.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        sections.append(
            MusicSection(
                id: "\(sections.count)-\(cleanTitle)",
                title: cleanTitle.isEmpty ? "Ещё" : cleanTitle,
                items: items
            )
        )
    }

    /// Строка списка треков на странице альбома, плейлиста или исполнителя
    private static func parseTrackRow(
        _ row: [String: Any],
        kind: MusicItemKind,
        fallbackArtist: String,
        coverString: String?
    ) -> YouTubeTrack? {
        guard let videoId = videoId(in: row) else { return nil }
        let title = flexRuns(row, column: 0).map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artistRuns = flexRuns(row, column: 1)
        var artist = artistRuns
            .filter { ($0.browseId ?? "").hasPrefix("UC") }
            .map(\.text)
            .joined(separator: ", ")
        if artist.isEmpty {
            if kind == .album || (kind == .artist && !fallbackArtist.isEmpty) {
                artist = fallbackArtist
            } else if let first = splitParts(artistRuns.map(\.text).joined()).first, !looksLikeDuration(first) {
                artist = first
            }
        }
        if artist.isEmpty { artist = fallbackArtist }
        if artist.isEmpty { artist = "YouTube Music" }

        var duration = parseDuration(fixedColumnText(row))
        if duration == 0 {
            for column in 1..<4 {
                let parts = splitParts(flexRuns(row, column: column).map(\.text).joined())
                if let last = parts.last, looksLikeDuration(last) {
                    duration = parseDuration(last)
                    break
                }
            }
        }

        return YouTubeTrack(
            id: videoId,
            title: title,
            uploader: artist,
            duration: duration,
            thumbnailUrl: coverString ?? "https://img.youtube.com/vi/\(videoId)/hqdefault.jpg"
        )
    }

    /// Карточка карусели: альбом, сингл, исполнитель, плейлист или видео
    private static func parseTwoRowItem(_ item: [String: Any]) -> MusicItem? {
        let titleRuns = runs(of: item["title"])
        let title = titleRuns.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let subtitleRuns = runs(of: item["subtitle"])
        var parts = splitParts(subtitleRuns.map(\.text).joined())
        let linkedArtists = subtitleRuns
            .filter { ($0.browseId ?? "").hasPrefix("UC") }
            .map(\.text)
        let thumbnail = thumbnailURL(in: item["thumbnailRenderer"], size: 544)

        if let endpoint = item["navigationEndpoint"] as? [String: Any] {
            if let browse = endpoint["browseEndpoint"] as? [String: Any],
               let browseId = browse["browseId"] as? String,
               let kind = kindForBrowse(id: browseId, pageType: pageType(of: endpoint)) {
                var artist = linkedArtists.joined(separator: ", ")
                if kind == .artist {
                    artist = title
                } else if artist.isEmpty, parts.count > 1 {
                    artist = parts[1]
                }
                if kind == .artist || kind == .playlist, let first = parts.first, dropLabels.contains(first.lowercased()) {
                    parts.removeFirst()
                }
                return MusicItem(
                    kind: kind,
                    id: browseId,
                    title: title,
                    subtitle: parts.joined(separator: " • "),
                    artist: artist,
                    thumbnailURL: thumbnail,
                    duration: 0
                )
            }
            if let watch = endpoint["watchEndpoint"] as? [String: Any],
               let videoId = watch["videoId"] as? String, !videoId.isEmpty {
                return MusicItem(
                    kind: .video,
                    id: videoId,
                    title: title,
                    subtitle: parts.joined(separator: " • "),
                    artist: linkedArtists.first ?? parts.first ?? "YouTube Music",
                    thumbnailURL: thumbnail ?? URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"),
                    duration: 0
                )
            }
        }
        return nil
    }
}

extension MusicItemKind {
    /// Подпись типа: «Исполнитель», «Альбом»…
    var title: String {
        switch self {
        case .song: return "Песня"
        case .video: return "Видео"
        case .album: return "Альбом"
        case .artist: return "Исполнитель"
        case .playlist: return "Плейлист"
        case .channel: return "Канал"
        }
    }
}

extension MusicItem {
    /// Песня или видео из каталога в виде трека приложения
    var youTubeTrack: YouTubeTrack {
        YouTubeTrack(
            id: id,
            title: title,
            uploader: artist,
            duration: duration,
            thumbnailUrl: "https://img.youtube.com/vi/\(id)/hqdefault.jpg"
        )
    }
}
