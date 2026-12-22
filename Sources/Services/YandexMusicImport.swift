import Foundation

/// Перенос из Яндекс Музыки по ссылке (плейлист, «Мне нравится», альбом, песня, исполнитель).
/// Берём только список «исполнитель — название» из открытого API Яндекс Музыки; сами песни потом ищутся
/// в Apple Music и играют через YouTube, как всё остальное. Закрытые плейлисты без входа в Яндекс не отдаются
enum YandexMusicImport {
    struct Imported {
        let name: String
        let requests: [AssistantPlaylist.Request]
    }

    enum Failure: Error {
        /// Ссылка Яндекс Музыки, но не на плейлист / альбом / песню / исполнителя
        case unsupportedLink
        /// Не найден или закрыт
        case notFound
        case network
        case empty
    }

    private enum Target {
        case userPlaylist(owner: String, kind: String)
        case playlist(uuid: String)
        case album(id: String)
        case track(id: String)
        case artist(id: String)
    }

    /// Больше не переносим за раз (у «Мне нравится» бывают тысячи песен)
    static let limit = 1000

    private static let base = "https://api.music.yandex.net"

    /// Ссылка на Яндекс Музыку в тексте (с https:// или без)
    static func link(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, options: [], range: range) {
            if let url = match.url, let host = url.host?.lowercased(), host.contains("music.yandex.") {
                return url
            }
        }
        return nil
    }

    static func load(_ url: URL) async -> Result<Imported, Failure> {
        guard let target = target(of: url) else { return .failure(.unsupportedLink) }
        switch target {
        case .userPlaylist(let owner, let kind):
            return await playlist(paths: ["/users/\(owner)/playlists/\(kind)?rich-tracks=true"])
        case .playlist(let uuid):
            return await playlist(paths: ["/playlist/\(uuid)?richTracks=true", "/playlists/\(uuid)?rich-tracks=true"])
        case .album(let id):
            return await album(id)
        case .track(let id):
            switch await get("/tracks/\(id)") {
            case .failure(let failure): return .failure(failure)
            case .success(let json):
                let tracks = json["result"] as? [[String: Any]] ?? []
                let requests = tracks.compactMap(request(from:))
                guard let first = requests.first else { return .failure(.empty) }
                return .success(Imported(name: first.title, requests: requests))
            }
        case .artist(let id):
            switch await get("/artists/\(id)/tracks?page-size=100") {
            case .failure(let failure): return .failure(failure)
            case .success(let json):
                let result = json["result"] as? [String: Any]
                let tracks = result?["tracks"] as? [[String: Any]] ?? []
                let requests = tracks.compactMap(request(from:))
                guard !requests.isEmpty else { return .failure(.empty) }
                let artist = ((tracks.first?["artists"] as? [[String: Any]])?.first?["name"] as? String) ?? "Исполнитель"
                return .success(Imported(name: artist, requests: requests))
            }
        }
    }

    // MARK: Ссылка

    /// music.yandex.ru/users/<логин>/playlists/<номер>, /playlists/<uuid>, /album/<id>[/track/<id>], /track/<id>, /artist/<id>
    private static func target(of url: URL) -> Target? {
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        func value(after key: String) -> String? {
            guard let index = parts.firstIndex(of: key), index + 1 < parts.count else { return nil }
            return parts[index + 1]
        }
        if let owner = value(after: "users"), let kind = value(after: "playlists") {
            return .userPlaylist(owner: owner, kind: kind)
        }
        if let track = value(after: "track") { return .track(id: track) }
        if let album = value(after: "album") { return .album(id: album) }
        if let artist = value(after: "artist") { return .artist(id: artist) }
        if let uuid = value(after: "playlists") { return .playlist(uuid: uuid) }
        return nil
    }

    // MARK: Плейлист и альбом

    private static func playlist(paths: [String]) async -> Result<Imported, Failure> {
        var lastFailure: Failure = .notFound
        for path in paths {
            switch await get(path) {
            case .failure(let failure):
                lastFailure = failure
                continue
            case .success(let json):
                // Обычно { result: плейлист }, иногда плейлист сразу
                let playlist = (json["result"] as? [String: Any]) ?? json
                let items = playlist["tracks"] as? [[String: Any]] ?? []
                let name = (playlist["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Из Яндекс Музыки"
                var requests: [AssistantPlaylist.Request] = []
                var missingIDs: [String] = []
                for item in items.prefix(limit) {
                    // Элемент — песня целиком или обёртка { id, albumId, track }
                    if let track = item["track"] as? [String: Any] ?? (item["title"] != nil ? item : nil),
                       let parsed = request(from: track) {
                        requests.append(parsed)
                    } else if let id = identifier(item["id"]) {
                        let album = identifier(item["albumId"])
                        missingIDs.append(album.map { "\(id):\($0)" } ?? id)
                    }
                }
                if !missingIDs.isEmpty {
                    requests += await tracks(ids: missingIDs)
                }
                guard !requests.isEmpty else {
                    lastFailure = items.isEmpty && (playlist["trackCount"] as? Int ?? 0) > 0 ? .notFound : .empty
                    continue
                }
                return .success(Imported(name: name, requests: requests))
            }
        }
        return .failure(lastFailure)
    }

    private static func album(_ id: String) async -> Result<Imported, Failure> {
        switch await get("/albums/\(id)/with-tracks") {
        case .failure(let failure):
            return .failure(failure)
        case .success(let json):
            let album = json["result"] as? [String: Any] ?? [:]
            let volumes = album["volumes"] as? [[[String: Any]]] ?? []
            let requests = Array(volumes.joined().compactMap(request(from:)).prefix(limit))
            guard !requests.isEmpty else { return .failure(.empty) }
            return .success(Imported(name: album["title"] as? String ?? "Альбом", requests: requests))
        }
    }

    /// Песни, которые пришли без подробностей, — по id пачками
    private static func tracks(ids: [String]) async -> [AssistantPlaylist.Request] {
        var requests: [AssistantPlaylist.Request] = []
        var start = 0
        while start < ids.count {
            let batch = ids[start..<min(start + 100, ids.count)].joined(separator: ",")
            start += 100
            guard var urlRequest = URLRequest.yandex(base + "/tracks") else { continue }
            urlRequest.httpMethod = "POST"
            urlRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let body = "track-ids=" + (batch.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? batch)
            urlRequest.httpBody = body.data(using: .utf8)
            guard let answer = try? await URLSession.shared.data(for: urlRequest),
                  let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any],
                  let found = json["result"] as? [[String: Any]] else { continue }
            requests += found.compactMap { request(from: $0) }
        }
        return requests
    }

    // MARK: Разбор

    /// «Исполнитель, Исполнитель — Название (версия)»
    private static func request(from track: [String: Any]) -> AssistantPlaylist.Request? {
        guard var title = track["title"] as? String, !title.isEmpty else { return nil }
        if let version = track["version"] as? String, !version.isEmpty,
           !title.localizedCaseInsensitiveContains(version) {
            title += " (\(version))"
        }
        let artists = (track["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return AssistantPlaylist.Request(title: title, artist: artists.joined(separator: ", "))
    }

    private static func identifier(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? Int { return String(number) }
        return nil
    }

    private static func get(_ path: String) async -> Result<[String: Any], Failure> {
        guard let urlRequest = URLRequest.yandex(base + path) else { return .failure(.unsupportedLink) }
        guard let answer = try? await URLSession.shared.data(for: urlRequest) else { return .failure(.network) }
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any],
              json["error"] == nil else { return .failure(.notFound) }
        return .success(json)
    }
}

private extension URLRequest {
    static func yandex(_ link: String) -> URLRequest? {
        guard let url = URL(string: link) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("ru", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}
