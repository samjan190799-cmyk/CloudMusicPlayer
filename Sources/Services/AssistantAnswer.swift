import Foundation

/// Ответ модели ассистенту: что сказать, какие плейлисты собрать, что запомнить и забыть
struct AssistantAnswer {
    struct List {
        /// Пустое — модель плейлист не назвала
        var name: String
        var description = ""
        var pick = AssistantPlaylist.Pick.any
        /// Сколько песен просил человек
        var count: Int? = nil
        var actions: [AssistantPlaylist.Action] = []
        /// Куда добавить песни вместо нового плейлиста: «P2» или «♥»
        var addTo: String? = nil
        /// Номера, «12-40», «♥», «P2» и новые песни — разбирает `AssistantLibrary.picks`
        var songs: [Any] = []
        var except: [Any] = []
    }

    var reply = ""
    var lists: [List] = []
    /// Название плейлиста для песен, которые никуда не подошли («разложи избранное по плейлистам»)
    var rest: String? = nil
    var remember: [MusicMemory.Fact] = []
    /// Номера записей памяти с единицы
    var forget: [Int] = []
    /// Ответ оборвался: длинный список не поместился целиком
    var isCut = false
    /// Пришёл обломок, который не прочитать, — показывать его человеку незачем
    var isBroken = false

    init(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let (json, isCut) = Self.object(in: text) else {
            // Модель ответила обычным текстом — показываем как есть
            isBroken = text.isEmpty || text.hasPrefix("{") || text.hasPrefix("[") || text.hasPrefix("```") || text.contains("\"reply\"")
            reply = isBroken ? "" : text
            return
        }
        self.isCut = isCut
        reply = Self.text(json["reply"])
        let lists = json["playlists"] ?? json["playlist"]
        self.lists = (lists as? [Any] ?? [lists as Any]).compactMap { ($0 as? [String: Any]).flatMap(List.init) }
        // На просьбу дописать список модель иногда присылает одни песни
        if self.lists.isEmpty, let list = List(json) { self.lists = [list] }
        rest = Self.text(json["rest"]).nonEmpty
        remember = (json["remember"] as? [Any] ?? []).compactMap(Self.fact)
        forget = (json["forget"] as? [Any] ?? []).compactMap(Self.number)
    }

    var songCount: Int { lists.reduce(0) { $0 + $1.songs.count } }

    /// Продолжение оборванного ответа: песни — в плейлист с тем же названием, а новые плейлисты — следом
    mutating func resume(with more: AssistantAnswer) {
        for list in more.lists {
            if let index = index(of: list.name) ?? (list.name.isEmpty ? lists.indices.last : nil) {
                lists[index].songs += list.songs
            } else {
                lists.append(list)
            }
        }
        rest = rest ?? more.rest
        remember += more.remember
        forget += more.forget
        isCut = more.isCut
    }

    /// Пропущенные песни: только в те плейлисты, что уже есть
    mutating func fill(from more: AssistantAnswer) {
        for list in more.lists {
            guard let index = index(of: list.name) ?? (lists.count == 1 ? 0 : nil) else { continue }
            lists[index].songs += list.songs
        }
    }

    private func index(of name: String) -> Int? {
        let name = AppleMusicCatalog.normalized(name)
        return name.isEmpty ? nil : lists.firstIndex { AppleMusicCatalog.normalized($0.name) == name }
    }

    // MARK: Поля

    fileprivate static func text(_ value: Any?) -> String {
        let text = (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.lowercased() == "null" ? "" : text
    }

    fileprivate static func number(_ value: Any?) -> Int? {
        value as? Int ?? (value as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Запись от модели; иногда она присылает просто строку
    private static func fact(_ item: Any) -> MusicMemory.Fact? {
        if let text = item as? String { return MusicMemory.Fact(text: text) }
        guard let note = item as? [String: Any], let text = note["text"] as? String else { return nil }
        return MusicMemory.Fact(text: text, artist: note["artist"] as? String, song: note["song"] as? String,
                                opinion: (note["opinion"] as? String).flatMap(MusicMemory.Opinion.init))
    }

    // MARK: JSON

    /// JSON из ответа (вокруг бывают ``` и слова). Оборванный закрываем сами: всё, что пришло целиком, сохраняется,
    /// а недописанная песня отбрасывается
    private static func object(in text: String) -> (json: [String: Any], isCut: Bool)? {
        let bytes = Array(text.utf8)
        guard let start = bytes.firstIndex(of: UInt8(ascii: "{")) else { return nil }
        var clean: [UInt8] = []
        // Скобки, которые ещё предстоит закрыть
        var open: [UInt8] = []
        var isInString = false, isEscaped = false
        var safe: (length: Int, open: [UInt8])? = nil
        for byte in bytes[start...] {
            if isInString {
                if isEscaped {
                    isEscaped = false
                } else if byte == UInt8(ascii: "\\") {
                    isEscaped = true
                } else if byte == UInt8(ascii: "\"") {
                    isInString = false
                } else if byte < 0x20 {
                    // Перенос строки прямо внутри текста: по правилам JSON так нельзя, но модели так пишут
                    clean += Array((byte == 0x0A ? "\\n" : " ").utf8)
                    continue
                }
                clean.append(byte)
                continue
            }
            switch byte {
            case UInt8(ascii: "\""):
                isInString = true
            case UInt8(ascii: "{"):
                open.append(UInt8(ascii: "}"))
            case UInt8(ascii: "["):
                open.append(UInt8(ascii: "]"))
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard open.last == byte else { return nil }
                open.removeLast()
                clean.append(byte)
                if open.isEmpty { return dictionary(clean).map { ($0, false) } }
                safe = (clean.count, open)
                continue
            case UInt8(ascii: ","):
                // Между полями песни не режем: осталась бы песня без исполнителя
                if open.last == UInt8(ascii: "]") || open.count <= 3 { safe = (clean.count, open) }
            default:
                break
            }
            clean.append(byte)
        }
        guard let end = safe else { return nil }
        return dictionary(Array(clean.prefix(end.length)) + end.open.reversed()).map { ($0, true) }
    }

    private static func dictionary(_ bytes: [UInt8]) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any] { return json }
        // Лишняя запятая перед закрывающей скобкой
        let text = String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: ",\\s*([}\\]])", with: "$1", options: .regularExpression)
        return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}

extension AssistantAnswer.List {
    init?(_ json: [String: Any]) {
        let songs = json["songs"] as? [Any] ?? (json["songs"] as? String).map { [$0] } ?? []
        guard !songs.isEmpty else { return nil }
        name = AssistantAnswer.text(json["name"])
        description = AssistantAnswer.text(json["description"])
        pick = AssistantPlaylist.Pick(rawValue: AssistantAnswer.text(json["pick"]).lowercased()) ?? .any
        count = AssistantAnswer.number(json["count"]).flatMap { $0 > 0 ? min($0, 500) : nil }
        let actions = json["actions"] as? [Any] ?? [json["actions"] as Any]
        self.actions = actions.compactMap { AssistantPlaylist.Action(rawValue: AssistantAnswer.text($0).lowercased()) }
        addTo = AssistantAnswer.text(json["addTo"]).nonEmpty
        self.songs = songs
        except = json["except"] as? [Any] ?? []
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
