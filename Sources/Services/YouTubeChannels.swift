import Foundation

/// Обычный YouTube (клиент WEB): поиск каналов, страницы каналов (видео и плейлисты) и плейлисты как запасной
/// вариант. Нужен для лейблов и официальных каналов, которых может не быть в каталоге YouTube Music.
/// Как и `YouTubeMusicAPI`, разбирает ответ обходом всего дерева: Google меняет вложенность, а
/// «рендереры» и модели (`videoRenderer`, `lockupViewModel`…) остаются узнаваемыми.
enum YouTubeChannelAPI {
    static let clientVersion = "2.20251110.01.00"

    private static let videosTabParams = "EgZ2aWRlb3PyBgQKAjoA"
    private static let playlistsTabParams = "EglwbGF5bGlzdHPyBgQKAkIA"
    /// Вкладка «Релизы» (альбомы и синглы) — есть у каналов исполнителей и автоматических каналов-«тем»
    static let releasesTabParams = "EghyZWxlYXNlc_IGBQoDsgEA"
    private static let channelsFilterParams = "EgIQAg=="
    private static let videosFilterParams = "EgIQAQ=="
    private static let playlistsFilterParams = "EgIQAw=="

    struct Info {
        var id: String
        var title: String
        var description: String
        var avatarURL: URL?
        var subscribers: String
    }

    struct VideoPage {
        var info: Info?
        var videos: [YouTubeTrack]
        var nextToken: String?
    }

    struct PlaylistsPage {
        var items: [MusicItem]
        var nextToken: String?
    }

    // MARK: Поиск каналов

    static func searchChannels(query: String, continuation: String? = nil) async -> YouTubeMusicAPI.SearchResult? {
        var payload: [String: Any]
        if let token = continuation {
            payload = ["continuation": token]
        } else {
            payload = ["query": query, "params": channelsFilterParams]
        }
        guard let root = await post(path: "search", payload: payload) else { return nil }

        var items: [MusicItem] = []
        var seen = Set<String>()
        var tokens: [String] = []
        walk(withoutHeader(root)) { dict in
            if let token = continuationToken(in: dict) {
                tokens.append(token)
            }
            if let channel = dict["channelRenderer"] as? [String: Any] {
                if let item = channelItem(from: channel), seen.insert(item.id).inserted {
                    items.append(item)
                }
                return true
            }
            if let item = channelItem(fromLockup: dict) {
                if seen.insert(item.id).inserted {
                    items.append(item)
                }
                return true
            }
            return false
        }
        return YouTubeMusicAPI.SearchResult(items: items, nextToken: tokens.first)
    }

    // MARK: Поиск видео

    /// Обычный поиск YouTube (только видео) — запасной путь для песен, которых нет в YouTube Music
    static func searchVideos(query: String) async -> [YouTubeTrack]? {
        guard let root = await post(path: "search", payload: ["query": query, "params": videosFilterParams]) else { return nil }
        return collect(root: root, fallbackUploader: "").videos
    }

    // MARK: Поиск плейлистов

    /// Обычный поиск YouTube (только плейлисты) — из них радио берёт песни станции
    static func searchPlaylists(query: String) async -> [MusicItem]? {
        guard let root = await post(path: "search", payload: ["query": query, "params": playlistsFilterParams]) else { return nil }
        var items: [MusicItem] = []
        var seen = Set<String>()
        walk(withoutHeader(root)) { dict in
            if let renderer = dict["playlistRenderer"] as? [String: Any] {
                if let item = playlistItem(from: renderer), seen.insert(item.id).inserted {
                    items.append(item)
                }
                return true
            }
            if let item = playlistItem(fromLockup: dict) {
                if seen.insert(item.id).inserted {
                    items.append(item)
                }
                return true
            }
            return false
        }
        return items
    }

    // MARK: Похожее на песню

    /// Чем сам YouTube продолжил бы эту песню: его «микс» (около 25 роликов, первым — она), а если «миксы» закрыты —
    /// то, что он показывает рядом с роликом. В части стран «микс» приходит пустым, а бывает, что отвечает отказом
    static func mix(videoID: String) async -> [YouTubeTrack]? {
        if Date() >= mixLock.withLock({ mixOpensAt }) {
            let (status, root) = await answer(path: "next", payload: ["videoId": videoID, "playlistId": "RD" + videoID])
            if let root = root {
                var videos: [YouTubeTrack] = []
                walk(root) { dict in
                    guard let renderer = dict["playlistPanelVideoRenderer"] as? [String: Any] else { return false }
                    if let track = video(from: renderer, fallbackUploader: "") { videos.append(track) }
                    return true
                }
                return videos.isEmpty ? beside(root) : videos
            }
            // Ответа не было совсем — второй вопрос не поможет
            guard status != 0 else { return nil }
            // Отказ приходит не сразу, поэтому три минуты «миксы» не спрашиваем
            mixLock.withLock { mixOpensAt = Date().addingTimeInterval(180) }
        }
        return await post(path: "next", payload: ["videoId": videoID]).map(beside)
    }

    private static let mixLock = NSLock()
    private static var mixOpensAt = Date.distantPast

    /// Ролики, которые YouTube показывает рядом с этим
    private static func beside(_ root: [String: Any]) -> [YouTubeTrack] {
        let columns = (root["contents"] as? [String: Any])?["twoColumnWatchNextResults"] as? [String: Any]
        return collect(root: columns?["secondaryResults"] as? [String: Any] ?? [:], fallbackUploader: "").videos
    }

    // MARK: По вставленной ссылке

    enum LinkedVideo {
        case song(YouTubeTrack)
        /// Эфир идёт, ещё не начался или только что закончился — записи, которую можно включить, нет
        case live
        /// Удалено, закрыто автором, или такого видео нет
        case missing
    }

    /// Название, автор и длительность видео по номеру; nil — YouTube не ответил.
    /// Короткий ответ `player` бывает пустым («подтвердите, что вы не бот»). Обходить это не нужно: название и автора
    /// видит на странице видео любой посетитель, нет там только длительности (она придёт вместе со ссылкой на звук)
    static func video(id: String) async -> LinkedVideo? {
        if let details = await post(path: "player", payload: ["videoId": id])?["videoDetails"] as? [String: Any],
           let title = details["title"] as? String, !title.isEmpty {
            if ["isLive", "isUpcoming", "isPostLiveDvr"].contains(where: { details[$0] as? Bool == true }) { return .live }
            let seconds = Int(details["lengthSeconds"] as? String ?? "") ?? 0
            return .song(makeTrack(id: id, title: title, uploader: details["author"] as? String ?? "", duration: seconds))
        }

        guard let page = await post(path: "next", payload: ["videoId": id]) else { return nil }
        var title = "", author = "", isLive = false
        walk(page) { dict in
            if title.isEmpty, let main = dict["videoPrimaryInfoRenderer"] as? [String: Any] {
                title = text(main["title"])
                let views = (main["viewCount"] as? [String: Any])?["videoViewCountRenderer"] as? [String: Any]
                isLive = views?["isLive"] as? Bool == true
                return true
            }
            if author.isEmpty, let owner = dict["videoOwnerRenderer"] as? [String: Any] {
                author = text(owner["title"])
                return true
            }
            return false
        }
        if title.isEmpty { return .missing }
        return isLive ? .live : .song(makeTrack(id: id, title: title, uploader: author.isEmpty ? "YouTube" : author, duration: 0))
    }

    /// Куда ведёт адрес с именем: «@имя», «/c/…», клип. `answered: false` — YouTube не ответил
    static func resolve(_ address: URL) async -> (link: PastedLink?, answered: Bool) {
        let (status, root) = await answer(path: "navigation/resolve_url", payload: ["url": address.absoluteString])
        let link = (root?["endpoint"] as? [String: Any]).flatMap { PastedLink.destination(of: $0) }
        // Такого имени нет — YouTube отвечает 404, это тоже ответ
        return (link, status == 200 || status == 404)
    }

    // MARK: Страница канала

    /// Вкладка «Видео»: первая страница вместе со сведениями о канале либо следующая по токену
    static func channelVideos(id: String, uploader: String = "", continuation: String? = nil) async -> VideoPage? {
        var payload: [String: Any]
        if let token = continuation {
            payload = ["continuation": token]
        } else {
            payload = ["browseId": id, "params": videosTabParams]
        }
        guard let root = await post(path: "browse", payload: payload) else { return nil }

        let info = continuation == nil ? parseInfo(root: root, id: id) : nil
        var name = uploader
        if let title = info?.title, !title.isEmpty {
            name = title
        }
        let collected = collect(root: root, fallbackUploader: name)
        return VideoPage(info: info, videos: collected.videos, nextToken: collected.token)
    }

    /// Название исполнителя для автоматического канала-«темы» («Eminem - Topic», «Eminem – тема»), иначе nil
    static func topicArtistName(_ title: String) -> String? {
        let suffixes = [" - Topic", " – Topic", " — Topic", " - тема", " – тема", " — тема"]
        for suffix in suffixes where title.hasSuffix(suffix) {
            let name = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// Вкладка «Плейлисты»
    static func channelPlaylists(id: String, continuation: String? = nil) async -> PlaylistsPage? {
        await playlistTab(id: id, params: playlistsTabParams, continuation: continuation)
    }

    /// Вкладка «Релизы»: альбомы и синглы исполнителя (плейлисты-альбомы OLAK…)
    static func channelReleases(id: String, continuation: String? = nil) async -> PlaylistsPage? {
        await playlistTab(id: id, params: releasesTabParams, continuation: continuation)
    }

    private static func playlistTab(id: String, params: String, continuation: String?) async -> PlaylistsPage? {
        var payload: [String: Any]
        if let token = continuation {
            payload = ["continuation": token]
        } else {
            payload = ["browseId": id, "params": params]
        }
        guard let root = await post(path: "browse", payload: payload) else { return nil }

        var items: [MusicItem] = []
        var seen = Set<String>()
        var tokens: [String] = []
        walk(withoutHeader(root)) { dict in
            if let token = continuationToken(in: dict) {
                tokens.append(token)
            }
            if let grid = dict["gridPlaylistRenderer"] as? [String: Any] {
                if let item = playlistItem(from: grid), seen.insert(item.id).inserted {
                    items.append(item)
                }
                return true
            }
            if let item = playlistItem(fromLockup: dict) {
                if seen.insert(item.id).inserted {
                    items.append(item)
                }
                return true
            }
            return false
        }
        return PlaylistsPage(items: items, nextToken: tokens.first)
    }

    /// Плейлист обычного YouTube в виде страницы — запасной вариант, если YouTube Music его не открыл
    static func playlistPage(id: String) async -> MusicPage? {
        await playlist(id: id).page
    }

    /// `isClosed` — YouTube ответил, что показать нечего: плейлист удалён или открыт только владельцу
    static func playlist(id: String) async -> (page: MusicPage?, isClosed: Bool) {
        guard let root = await post(path: "browse", payload: ["browseId": id]) else { return (nil, false) }
        let collected = collect(root: root, fallbackUploader: "")
        guard !collected.videos.isEmpty else {
            let alerts = root["alerts"] as? [[String: Any]] ?? []
            return (nil, alerts.contains { ($0["alertRenderer"] as? [String: Any])?["type"] as? String == "ERROR" })
        }

        var title = ""
        if let meta = (root["metadata"] as? [String: Any])?["playlistMetadataRenderer"] as? [String: Any] {
            title = meta["title"] as? String ?? ""
        }
        var owner = ""
        walk(root) { dict in
            if let header = dict["playlistHeaderRenderer"] as? [String: Any] {
                if title.isEmpty { title = text(header["title"]) }
                owner = text(header["ownerText"])
                return true
            }
            return false
        }
        let first = collected.videos[0]
        let page = MusicPage(
            browseId: id,
            kind: .playlist,
            title: title.isEmpty ? "Плейлист" : title,
            artist: owner,
            artistBrowseId: nil,
            subtitle: "Плейлист",
            detail: "",
            description: "",
            coverURL: URL(string: first.thumbnailUrl),
            tracks: collected.videos,
            sections: []
        )
        return (page, false)
    }

    // MARK: Сеть

    static func post(path: String, payload: [String: Any]) async -> [String: Any]? {
        await answer(path: path, payload: payload).root
    }

    /// Ответ вместе с кодом HTTP; 0 — ответа не было
    private static func answer(path: String, payload extra: [String: Any]) async -> (status: Int, root: [String: Any]?) {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/\(path)?prettyPrint=false") else { return (0, nil) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        if let visitorData = UserDefaults.standard.string(forKey: "com.samvel.cloudmusicplayer.visitorData") {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        var payload = extra
        payload["context"] = [
            "client": [
                "clientName": "WEB",
                "clientVersion": clientVersion,
                "hl": "ru",
                "gl": "RU"
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return (0, nil) }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                print("YouTubeChannelAPI: \(path) HTTP \(status)")
                return (status, nil)
            }
            return (status, root)
        } catch {
            print("YouTubeChannelAPI: \(path) ошибка: \(error.localizedDescription)")
            return (0, nil)
        }
    }

    // MARK: Разбор — общие куски

    /// Обход дерева в стабильном порядке. Если `visit` вернул true, внутрь этого узла не заходим.
    private static func walk(_ node: Any, _ visit: ([String: Any]) -> Bool) {
        if let dict = node as? [String: Any] {
            if visit(dict) { return }
            for key in dict.keys.sorted() {
                if let child = dict[key], child is [String: Any] || child is [Any] {
                    walk(child, visit)
                }
            }
        } else if let array = node as? [Any] {
            for child in array {
                walk(child, visit)
            }
        }
    }

    private static func text(_ node: Any?) -> String {
        if let string = node as? String { return string }
        guard let dict = node as? [String: Any] else { return "" }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        if let simple = dict["simpleText"] as? String { return simple }
        if let content = dict["content"] as? String { return content }
        return ""
    }

    /// Ответ без шапки: в ней свои токены (например, «О канале»), не относящиеся к списку
    private static func withoutHeader(_ root: [String: Any]) -> [String: Any] {
        var body = root
        body["header"] = nil
        return body
    }

    /// Токен подгрузки списка — только из `continuationItemRenderer`. Остальные `continuationCommand`
    /// (например, на чипах сортировки «Новые / Популярные / Старые») относятся к другим запросам.
    private static func continuationToken(in dict: [String: Any]) -> String? {
        guard let item = dict["continuationItemRenderer"] as? [String: Any] else { return nil }
        var found: String?
        walk(item) { node in
            if found == nil,
               let command = node["continuationCommand"] as? [String: Any],
               let token = command["token"] as? String, !token.isEmpty {
                found = token
            }
            return found != nil
        }
        return found
    }

    private static func parseDuration(_ string: String) -> Int {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
        let numbers = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == parts.count, numbers.count > 1 else { return 0 }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    private static func normalizedURL(_ string: String) -> String {
        string.hasPrefix("//") ? "https:" + string : string
    }

    /// Квадратная аватарка канала нужного размера
    static func avatarURL(_ string: String, size: Int = 400) -> URL? {
        var value = normalizedURL(string)
        if value.contains("ggpht.com") || value.contains("googleusercontent.com") {
            if let equals = value.lastIndex(of: "="),
               let slash = value.lastIndex(of: "/"),
               equals > slash {
                value = String(value[..<equals]) + "=s\(size)-c-k-c0x00ffffff-no-rj"
            }
        }
        return URL(string: value)
    }

    /// Последняя (самая крупная) ссылка из списка `thumbnails`
    private static func lastThumbnail(_ node: Any?) -> String? {
        guard let dict = node as? [String: Any],
              let list = dict["thumbnails"] as? [[String: Any]] else { return nil }
        return list.last?["url"] as? String
    }

    /// Первая найденная картинка из списка `sources` (новые модели `lockupViewModel`)
    private static func sourceURL(in node: Any?) -> String? {
        guard let node = node else { return nil }
        var found: String?
        walk(node) { dict in
            if found == nil,
               let sources = dict["sources"] as? [[String: Any]],
               let url = sources.last?["url"] as? String {
                found = url
            }
            return found != nil
        }
        return found
    }

    // MARK: Разбор — каналы

    private static func channelItem(from channel: [String: Any]) -> MusicItem? {
        guard let id = channel["channelId"] as? String, id.hasPrefix("UC") else { return nil }
        let title = text(channel["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        // В новой выдаче «@имя» лежит в subscriberCountText, а число подписчиков — в videoCountText
        let parts = [text(channel["subscriberCountText"]), text(channel["videoCountText"])]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let avatar = lastThumbnail(channel["thumbnail"]).flatMap { avatarURL($0) }
        return MusicItem(
            kind: .channel,
            id: id,
            title: title,
            subtitle: parts.joined(separator: " • "),
            artist: title,
            thumbnailURL: avatar,
            duration: 0
        )
    }

    private static func channelItem(fromLockup dict: [String: Any]) -> MusicItem? {
        guard let type = dict["contentType"] as? String, type.contains("CHANNEL"),
              let id = dict["contentId"] as? String, id.hasPrefix("UC") else { return nil }
        let metadata = (dict["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title = text(metadata?["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let avatar = sourceURL(in: dict["contentImage"]).flatMap { avatarURL($0) }
        return MusicItem(kind: .channel, id: id, title: title, subtitle: "Канал", artist: title, thumbnailURL: avatar, duration: 0)
    }

    private static func parseInfo(root: [String: Any], id: String) -> Info {
        var info = Info(id: id, title: "", description: "", avatarURL: nil, subscribers: "")
        if let meta = (root["metadata"] as? [String: Any])?["channelMetadataRenderer"] as? [String: Any] {
            info.title = meta["title"] as? String ?? ""
            info.description = meta["description"] as? String ?? ""
            if let url = lastThumbnail(meta["avatar"]) {
                info.avatarURL = avatarURL(url)
            }
        }
        if let header = root["header"] {
            // Число подписчиков — строка со словом «подписчиков» где-то в шапке
            walk(header) { dict in
                if info.subscribers.isEmpty {
                    for key in dict.keys.sorted() {
                        if let value = dict[key] as? String {
                            let lowered = value.lowercased()
                            if lowered.contains("подписчик") || lowered.contains("subscriber") {
                                info.subscribers = value
                                break
                            }
                        }
                    }
                }
                return !info.subscribers.isEmpty
            }
        }
        return info
    }

    // MARK: Разбор — видео и плейлисты

    private static let videoRendererKeys = ["videoRenderer", "gridVideoRenderer", "compactVideoRenderer", "playlistVideoRenderer"]

    private static func collect(root: [String: Any], fallbackUploader: String) -> (videos: [YouTubeTrack], token: String?) {
        var videos: [YouTubeTrack] = []
        var seen = Set<String>()
        var tokens: [String] = []
        walk(withoutHeader(root)) { dict in
            if let token = continuationToken(in: dict) {
                tokens.append(token)
            }
            for key in videoRendererKeys {
                if let renderer = dict[key] as? [String: Any] {
                    if let track = video(from: renderer, fallbackUploader: fallbackUploader), seen.insert(track.id).inserted {
                        videos.append(track)
                    }
                    return true
                }
            }
            if let track = video(fromLockup: dict, fallbackUploader: fallbackUploader) {
                if seen.insert(track.id).inserted {
                    videos.append(track)
                }
                return true
            }
            return false
        }
        return (videos, tokens.first)
    }

    private static func video(from renderer: [String: Any], fallbackUploader: String) -> YouTubeTrack? {
        guard let id = renderer["videoId"] as? String, !id.isEmpty else { return nil }
        let title = text(renderer["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        var duration = parseDuration(text(renderer["lengthText"]))
        if duration == 0, let overlays = renderer["thumbnailOverlays"] {
            walk(overlays) { dict in
                if let status = dict["thumbnailOverlayTimeStatusRenderer"] as? [String: Any] {
                    duration = parseDuration(text(status["text"]))
                    return true
                }
                return duration > 0
            }
        }
        // Без длительности это трансляция или анонс — слушать нечего
        guard duration > 0 else { return nil }

        var uploader = text(renderer["shortBylineText"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if uploader.isEmpty {
            uploader = text(renderer["ownerText"]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if uploader.isEmpty { uploader = fallbackUploader }
        if uploader.isEmpty { uploader = "YouTube" }
        return makeTrack(id: id, title: title, uploader: uploader, duration: duration)
    }

    private static func video(fromLockup dict: [String: Any], fallbackUploader: String) -> YouTubeTrack? {
        guard let type = dict["contentType"] as? String, type.contains("VIDEO"),
              let id = dict["contentId"] as? String, !id.isEmpty else { return nil }
        let metadata = (dict["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title = text(metadata?["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        var duration = 0
        if let image = dict["contentImage"] {
            walk(image) { node in
                if let badge = node["thumbnailBadgeViewModel"] as? [String: Any] {
                    let value = parseDuration(text(badge["text"]))
                    if value > 0 { duration = value }
                }
                return duration > 0
            }
        }
        guard duration > 0 else { return nil }

        var uploader = fallbackUploader
        if uploader.isEmpty {
            let details = (metadata?["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any]
            let row = (details?["metadataRows"] as? [[String: Any]])?.first
            let channel = text((row?["metadataParts"] as? [[String: Any]])?.first?["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Исполнителя подскажет канал, когда его нет в названии («Исполнитель - Песня») или когда он там стоит
            // вторым: «Numb – Linkin Park». Иначе канал не нужен: им бывает лейбл или подборка
            let dash = [" - ", " – ", " — ", " -- "].compactMap { title.range(of: $0) }.min { $0.lowerBound < $1.lowerBound }
            let isArtistLast = dash.map { NameMatching.normalized(String(title[$0.upperBound...])) == NameMatching.normalized(channel) }
            if isArtistLast ?? true { uploader = channel }
        }
        return makeTrack(id: id, title: title, uploader: uploader.isEmpty ? "YouTube" : uploader, duration: duration)
    }

    private static func makeTrack(id: String, title: String, uploader: String, duration: Int) -> YouTubeTrack {
        YouTubeTrack(
            id: id,
            title: title,
            uploader: uploader,
            duration: duration,
            thumbnailUrl: "https://img.youtube.com/vi/\(id)/hqdefault.jpg"
        )
    }

    private static func playlistItem(from grid: [String: Any]) -> MusicItem? {
        guard let playlistId = grid["playlistId"] as? String, !playlistId.isEmpty else { return nil }
        let title = text(grid["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        var thumb: String? = nil
        if let list = grid["thumbnails"] as? [[String: Any]], let first = list.first {
            thumb = lastThumbnail(first)
        }
        if thumb == nil {
            thumb = lastThumbnail(grid["thumbnail"])
        }
        var subtitle = text(grid["videoCountText"])
        if subtitle.isEmpty { subtitle = text(grid["videoCountShortText"]) }
        return MusicItem(
            kind: .playlist,
            id: "VL" + playlistId,
            title: title,
            subtitle: subtitle,
            artist: "",
            thumbnailURL: thumb.flatMap { URL(string: normalizedURL($0)) },
            duration: 0
        )
    }

    private static func playlistItem(fromLockup dict: [String: Any]) -> MusicItem? {
        guard let type = dict["contentType"] as? String, type.contains("PLAYLIST"),
              let playlistId = dict["contentId"] as? String, !playlistId.isEmpty else { return nil }
        let metadata = (dict["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title = text(metadata?["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return MusicItem(
            kind: .playlist,
            id: "VL" + playlistId,
            title: title,
            subtitle: "Плейлист",
            artist: "",
            thumbnailURL: sourceURL(in: dict["contentImage"]).flatMap { URL(string: normalizedURL($0)) },
            duration: 0
        )
    }
}
