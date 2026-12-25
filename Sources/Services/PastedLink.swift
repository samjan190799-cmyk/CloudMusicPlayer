import Foundation

/// Ссылка, скопированная в приложении YouTube или YouTube Music («Поделиться» → «Копировать ссылку»).
/// Здесь только разбор адреса; что по нему показать, решает `PastedLinkModel`.
enum PastedLink: Equatable {
    /// Видео, Shorts или запись эфира. `playlist` — страница «VL…», если ссылку скопировали внутри плейлиста
    case video(id: String, playlist: String?)
    /// Плейлист; альбомами YouTube Music тоже делятся как плейлистом. Номер страницы — «VL…»
    case playlist(String)
    /// Страница альбома YouTube Music «MPREb_…»
    case album(String)
    /// Канал YouTube или исполнитель YouTube Music: номер «UC…» у них общий
    case channel(String)
    /// «@имя», «/c/…», «/user/…», клип: куда ведёт такой адрес, знает только сам YouTube (`YouTubeChannelAPI.resolve`)
    case page(URL)
    /// «Понравившиеся», «Смотреть позже», история: их YouTube показывает только владельцу
    case personal

    // MARK: Поиск в тексте

    /// Первая ссылка YouTube в тексте. В буфере обмена бывает и голый адрес, и фраза с ним
    static func find(in text: String) -> PastedLink? {
        for address in addresses(in: text) {
            if let link = parse(address) { return link }
        }
        return nil
    }

    /// В тексте есть адрес YouTube — даже если открывать по нему нечего (главная, лента, запись в сообществе)
    static func mentionsYouTube(_ text: String) -> Bool {
        !addresses(in: text).isEmpty
    }

    /// Адрес для поля: без «https://» и меток YouTube (кто поделился, откуда перешли)
    static func caption(of text: String) -> String? {
        let found = addresses(in: text)
        guard let address = found.first(where: { parse($0) != nil }) ?? found.first else { return nil }
        let host = (address.host ?? "").replacingOccurrences(of: "www.", with: "")
        let query = (address.queryItems ?? [])
            .filter { $0.name == "v" || $0.name == "list" }
            .map { "\($0.name)=\($0.value ?? "")" }
            .joined(separator: "&")
        return host + address.path + (query.isEmpty ? "" : "?" + query)
    }

    /// Адрес на YouTube: со схемой или без неё, но не часть чужого имени («notyoutube.com», «youtube.com.ru»)
    private static let addressRegex = try? NSRegularExpression(
        pattern: "(?<![\\w.@-])(?:https?://)?(?:[a-z0-9-]+\\.)*(?:youtube(?:-nocookie)?\\.com|youtu\\.be)(?=[/?#\\s]|$)[^\\s<>\"«»]*",
        options: [.caseInsensitive]
    )

    private static func addresses(in text: String) -> [URLComponents] {
        guard let regex = addressRegex else { return [] }
        return regex.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            var address = String(text[range])
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!)]}'"))
                .replacingOccurrences(of: "&amp;", with: "&")
            if !address.lowercased().hasPrefix("http") {
                address = "https://" + address
            }
            // Имена каналов бывают и кириллицей: на iOS 16 адрес с ними без кодирования не разбирается
            var allowed = CharacterSet.urlQueryAllowed
            allowed.insert(charactersIn: "#%")
            return address.addingPercentEncoding(withAllowedCharacters: allowed).flatMap { URLComponents(string: $0) }
        }
    }

    // MARK: Разбор адреса

    private static func parse(_ address: URLComponents) -> PastedLink? {
        let host = (address.host ?? "").lowercased()
        let path = address.path.split(separator: "/").map(String.init)
        func query(_ name: String) -> String? {
            address.queryItems?.first { $0.name == name }?.value
        }
        let list = identifier(query("list"))

        if host.hasSuffix("youtu.be") {
            return videoID(path.first).map { .video(id: $0, playlist: playlistPage(list)) }
        }

        let second = path.count > 1 ? path[1] : nil
        switch path.first?.lowercased() {
        case nil, "watch", "playlist":
            if let id = videoID(query("v") ?? second) {
                return .video(id: id, playlist: playlistPage(list))
            }
            return linkToPlaylist(list)
        case "shorts", "live", "embed", "v", "e", "source", "podcast":
            if let id = videoID(second) {
                return .video(id: id, playlist: playlistPage(list))
            }
            return linkToPlaylist(list)
        case "browse", "channel":
            return second.flatMap { linkToPage($0) }
        case "attribution_link":
            return query("u").flatMap { find(in: "https://www.youtube.com" + $0) }
        case "feed", "results", "hashtag", "post", "gaming", "premium", "account", "redirect", "about", "t":
            return nil
        default:
            // Метку «кто поделился» и прочие параметры YouTube не отправляем — хватает пути
            var page = URLComponents()
            page.scheme = "https"
            page.host = "www.youtube.com"
            page.percentEncodedPath = address.percentEncodedPath
            return page.url.map { .page($0) }
        }
    }

    /// Куда ведёт адрес с именем — по `endpoint` из ответа YouTube
    static func destination(of endpoint: [String: Any]) -> PastedLink? {
        func value(_ kind: String, _ name: String) -> String? {
            (endpoint[kind] as? [String: Any])?[name] as? String
        }
        if let id = videoID(value("watchEndpoint", "videoId")) {
            return .video(id: id, playlist: nil)
        }
        if let id = value("browseEndpoint", "browseId") {
            return linkToPage(id)
        }
        guard let address = value("urlEndpoint", "url"),
              let link = find(in: address.hasPrefix("/") ? "https://www.youtube.com" + address : address) else { return nil }
        if case .page = link { return nil }
        return link
    }

    private static func linkToPage(_ browseID: String) -> PastedLink? {
        guard let id = identifier(browseID) else { return nil }
        if id.hasPrefix("MPREb_") { return .album(id) }
        if id.hasPrefix("UC") { return .channel(id) }
        if id.hasPrefix("VL") { return linkToPlaylist(String(id.dropFirst(2))) }
        // Подкаст YouTube Music — плейлист с приставкой
        if id.hasPrefix("MPSP") { return linkToPlaylist(String(id.dropFirst(4))) }
        return nil
    }

    private static func linkToPlaylist(_ list: String?) -> PastedLink? {
        guard let list = list, !list.isEmpty else { return nil }
        if ownerOnly.contains(list) { return .personal }
        if let page = playlistPage(list) { return .playlist(page) }
        // «Микс» начинается с песни, чей номер стоит в конце, — её и открываем
        return videoID(String(list.suffix(11))).map { .video(id: $0, playlist: nil) }
    }

    /// Страница плейлиста — если она есть. «Миксы» (RD…) YouTube собирает на ходу, а личные списки видит только владелец
    private static func playlistPage(_ list: String?) -> String? {
        guard let list = list, !list.isEmpty, !ownerOnly.contains(list) else { return nil }
        if list.hasPrefix("RD") && !list.hasPrefix("RDCLAK") { return nil }
        return "VL" + list
    }

    private static let ownerOnly: Set<String> = ["LL", "LM", "WL", "HL"]

    /// Номер видео — ровно 11 знаков
    private static func videoID(_ value: String?) -> String? {
        identifier(value).flatMap { $0.count == 11 ? $0 : nil }
    }

    /// Номера YouTube — латиница, цифры, «-» и «_»; то, что приклеилось следом («…&t=10»), отбрасываем
    private static func identifier(_ value: String?) -> String? {
        guard let value = value else { return nil }
        let id = value.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return id.isEmpty ? nil : String(id)
    }
}
