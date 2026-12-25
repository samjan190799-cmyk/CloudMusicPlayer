import Foundation

// MARK: - Модели чата

/// Плейлист, который собрал ассистент: список «название — исполнитель» и найденные в Apple Music песни
struct AssistantPlaylist: Codable, Equatable {
    struct Request: Codable, Equatable {
        let title: String
        let artist: String
    }

    var name: String
    var description: String
    var requested: [Request]
    var songs: [AppleSong] = []
    /// Поиск песен в Apple Music закончен
    var isResolved = false
    /// id сохранённого плейлиста в медиатеке
    var savedPlaylistID: UUID? = nil
    /// Откуда список: "yandex" — перенос по ссылке из Яндекс Музыки (после поиска сохраняется в медиатеку сам)
    var source: String? = nil
}

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    var id = UUID()
    let role: Role
    var text: String
    var playlist: AssistantPlaylist? = nil
    /// Что ассистент запомнил или забыл с этим ответом
    var memoryNote: String? = nil
    var isError = false
    var date = Date()
}

// MARK: - Ассистент

/// Музыкальный ассистент: отвечает на вопросы, собирает плейлисты и помнит вкус (`TasteMemory`, `MusicMemory`).
/// Модель — та, что выбрана в Настройках → ИИ (Gemini, ChatGPT или Claude, ключ пользователя).
/// Без ключа работает простой режим: поиск по каталогу Apple Music и просьбы о памяти (`MemoryCommand`).
@MainActor
final class MusicAssistant: ObservableObject {
    static let shared = MusicAssistant()

    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isThinking = false
    /// id плейлиста, который сейчас сохраняется в медиатеку
    @Published private(set) var savingMessageID: UUID? = nil

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AssistantChat.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            messages = saved
        }
    }

    // MARK: Провайдер

    var provider: AIProvider {
        AIProvider(rawValue: UserDefaults.standard.string(forKey: "selectedAIProvider") ?? "") ?? .gemini
    }

    private var apiKey: String {
        let key: String
        switch provider {
        case .gemini: key = "geminiApiKey"
        case .chatgpt: key = "openaiApiKey"
        case .claude: key = "anthropicApiKey"
        }
        return (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasAI: Bool { !apiKey.isEmpty }

    // MARK: Отправка

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isThinking else { return }
        messages.append(ChatMessage(role: .user, text: trimmed))
        save()
        isThinking = true

        Task {
            let answer: ChatMessage
            if let link = YandexMusicImport.link(in: trimmed) {
                // Ссылка на Яндекс Музыку — переносим список песен, ИИ не нужен
                answer = await yandexAnswer(link)
            } else if hasAI {
                answer = await askAI(trimmed)
            } else if let command = MemoryCommand(trimmed), let done = await perform(command) {
                answer = done
            } else {
                answer = await simpleAnswer(for: trimmed)
            }
            messages.append(answer)
            isThinking = false
            save()
            if answer.playlist != nil {
                await resolvePlaylist(messageID: answer.id)
            }
        }
    }

    func clear() {
        messages.removeAll()
        save()
    }

    // MARK: Ответ ИИ

    private func askAI(_ question: String) async -> ChatMessage {
        let facts = MusicMemory.shared.facts
        let history = messages.suffix(12).map { message -> (role: String, text: String) in
            var text = message.text
            if let playlist = message.playlist {
                let list = playlist.requested.prefix(30).map { "\($0.artist) — \($0.title)" }.joined(separator: "; ")
                text += "\n[Собран плейлист «\(playlist.name)»: \(list)]"
            }
            return (message.role == .user ? "user" : "assistant", text)
        }

        do {
            let raw = try await AssistantAPI.complete(
                provider: provider,
                apiKey: apiKey,
                system: systemPrompt(facts),
                history: Array(history)
            )
            let answer = Self.parse(raw)
            var message = answer.message
            message.memoryNote = await updateMemory(answer, numbered: facts, question: question)
            return message
        } catch {
            // Запомнить и забыть можно и без ответа модели
            if let command = MemoryCommand(question), let done = await perform(command) { return done }
            return ChatMessage(role: .assistant, text: Self.failureText(error, provider: provider), isError: true)
        }
    }

    private func systemPrompt(_ facts: [MusicMemory.Fact]) -> String {
        """
        Ты — музыкальный ассистент в приложении-плеере CloudPlayer. Музыка в приложении берётся из каталога Apple Music.
        Отвечай по-русски, коротко и по делу, дружелюбно. Можешь отвечать на вопросы о музыке, исполнителях, жанрах, истории песен, советовать, что послушать.
        Когда пользователь просит плейлист, подборку, «что послушать», «похожее на …», музыку под настроение или занятие — собери плейлист из 15–30 РЕАЛЬНО существующих песен, которые есть в Apple Music. Не выдумывай песни. Учитывай пожелания (жанр, эпоха, язык, темп, настроение) и, если уместно, вкус пользователя.

        У тебя есть память о вкусе пользователя: она в конце, хранится на его телефоне и не пропадает между разговорами. ♥ — нравится, 👎 — не нравится; этих отметок и записей слушаются радио, «Моя волна» и подборки. Не предлагай то, что с 👎, если пользователь сам этого не попросил. Спросит, что ты помнишь, — расскажи коротко.
        Рассказал о своём вкусе (любимые и нелюбимые исполнители, песни, жанры, языки, что и когда слушает) или попросил запомнить — добавь запись в "remember". Разовые просьбы («плейлист для пробежки») и то, что уже есть в памяти, не записывай. Попросил забыть или запись устарела — поставь её номер в "forget".
        Запись: {"text": "коротко, например «Любит джаз по вечерам»", "artist": null, "song": null, "opinion": null}. Любит исполнителя — "opinion": "love", просит его не включать — "opinion": "ban"; тогда "artist" — одно имя, как оно записано в Apple Music. Просит не включать одну песню — ещё и "song" с её названием.

        Отвечай ТОЛЬКО одним JSON-объектом без пояснений и без markdown:
        {"reply": "текст ответа", "playlist": null, "remember": [], "forget": []}
        или, если собираешь плейлист:
        {"reply": "короткий комментарий к подборке", "playlist": {"name": "короткое название", "description": "одна фраза", "songs": [{"title": "название песни", "artist": "исполнитель"}]}, "remember": [], "forget": []}

        Память о вкусе пользователя:
        \(TasteMemory.text(facts: facts))
        """
    }

    /// Ответ модели: что показать в чате и что изменить в памяти (`forget` — номера записей с единицы)
    struct Answer {
        let message: ChatMessage
        var remember: [MusicMemory.Fact] = []
        var forget: [Int] = []
    }

    /// Достаём JSON из ответа модели (иногда она добавляет ``` или текст вокруг)
    static func parse(_ raw: String) -> Answer {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            text = String(text[start...end])
        }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Модель ответила обычным текстом — показываем как есть
            return Answer(message: ChatMessage(role: .assistant, text: raw.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let reply = (json["reply"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var playlist: AssistantPlaylist? = nil
        if let list = json["playlist"] as? [String: Any],
           let songs = list["songs"] as? [[String: Any]] {
            let requests = songs.compactMap { song -> AssistantPlaylist.Request? in
                guard let title = song["title"] as? String, !title.isEmpty else { return nil }
                return AssistantPlaylist.Request(title: title, artist: song["artist"] as? String ?? "")
            }
            if !requests.isEmpty {
                playlist = AssistantPlaylist(
                    name: (list["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Подборка",
                    description: list["description"] as? String ?? "",
                    requested: Array(requests.prefix(40))
                )
            }
        }
        return Answer(
            message: ChatMessage(role: .assistant, text: reply.isEmpty ? "Готово!" : reply, playlist: playlist),
            remember: (json["remember"] as? [Any] ?? []).compactMap(fact),
            forget: (json["forget"] as? [Any] ?? []).compactMap { $0 as? Int ?? ($0 as? String).flatMap(Int.init) }
        )
    }

    /// Запись от модели; иногда она присылает просто строку
    private static func fact(_ item: Any) -> MusicMemory.Fact? {
        if let text = item as? String { return MusicMemory.Fact(text: text) }
        guard let note = item as? [String: Any], let text = note["text"] as? String else { return nil }
        return MusicMemory.Fact(text: text, artist: note["artist"] as? String, song: note["song"] as? String,
                                opinion: (note["opinion"] as? String).flatMap(MusicMemory.Opinion.init))
    }

    /// Что сказать, если ИИ не ответил: перегрузка, ключ, интернет — по-разному
    private static func failureText(_ error: Error, provider: AIProvider) -> String {
        let name = provider.displayName
        if let api = error as? AssistantAPI.APIError {
            if api.isTransient {
                return "\(name) сейчас перегружен — у Google и других так бывает по несколько минут. Я повторил запрос и попробовал запасную модель, но ответа нет. Нажмите «Повторить» чуть позже."
            }
            if api.isAuth {
                return "Ключ \(name) не подошёл. Проверьте его в Настройках → ИИ (без лишних пробелов)."
            }
            return "\(name) не ответил: \(api.message)"
        }
        if error is URLError {
            return "Нет связи с \(name) — проверьте интернет и нажмите «Повторить»."
        }
        return "Не получилось связаться с \(name): \(error.localizedDescription)"
    }

    /// Повторить последний вопрос, на который пришла ошибка
    func retryLast() {
        guard !isThinking, let last = messages.last, last.role == .assistant, last.isError,
              let question = messages.last(where: { $0.role == .user })?.text else { return }
        messages.removeLast()
        if messages.last?.role == .user && messages.last?.text == question {
            messages.removeLast()
        }
        save()
        send(question)
    }

    // MARK: Память

    /// Запомнить и забыть то, о чём сказала модель. Возвращает подпись под ответом
    private func updateMemory(_ answer: Answer, numbered facts: [MusicMemory.Fact], question: String) async -> String? {
        let forgotten = answer.forget.compactMap { facts.indices.contains($0 - 1) ? facts[$0 - 1] : nil }
        MusicMemory.shared.forget(Set(forgotten.map { $0.id }))
        var wanted = answer.remember
        // «Запомни…» и «не включай…» выполняем, даже если модель ответила только словами
        switch MemoryCommand(question) {
        case .note(let words)? where wanted.isEmpty && forgotten.isEmpty:
            if let own = await fact(from: .note(words)) { wanted = [own.fact] }
        case .ban(let words)? where !wanted.contains { $0.opinion == .ban }:
            if let own = await fact(from: .ban(words)), own.isKnown || wanted.isEmpty { wanted = [own.fact] }
        default:
            break
        }
        var remembered: [MusicMemory.Fact] = []
        for var fact in wanted.prefix(5) {
            if let artist = fact.artist { fact.artist = await TasteMemory.artistName(artist) ?? artist }
            if MusicMemory.shared.remember(fact) { remembered.append(fact) }
        }
        let lines = [("Запомнил", remembered), ("Забыл", forgotten)].filter { !$0.1.isEmpty }
            .map { "\($0.0): " + $0.1.map { $0.text }.joined(separator: "; ") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Просьба о памяти без ИИ. nil — это всё-таки не о памяти: «люблю грозу» — скорее название песни
    private func perform(_ command: MemoryCommand) async -> ChatMessage? {
        let memory = MusicMemory.shared
        let text: String
        switch command {
        case .show:
            text = summary()
        case .forgetAll:
            memory.forget(Set(memory.facts.map { $0.id }))
            text = "Забыл всё, что вы мне рассказали. ♥, 👎 и историю радио можно поправить в «Памяти» — кнопка вверху."
        case .forget(let words):
            let topic = MemoryCommand.topic(of: MemoryCommand.artist(in: words))
            let found = topic.isEmpty ? [] : memory.facts.filter { topic.isSubset(of: MemoryCommand.topic(of: $0.text)) }
            memory.forget(Set(found.map { $0.id }))
            text = found.isEmpty
                ? "Такой записи нет. Всё, что я помню, — в «Памяти», кнопка вверху."
                : "Забыл: " + found.map { $0.text }.joined(separator: "; ")
        case .ban(let words) where Self.isCurrent(words) && AudioPlayerManager.shared.currentTrack == nil:
            text = "Сейчас ничего не играет. Когда заиграет, нажмите 👎 в плеере или напишите мне ещё раз."
        case .ban, .opinion, .note:
            guard let (fact, isKnown) = await fact(from: command) else { return nil }
            memory.remember(fact)
            let name = fact.song ?? fact.artist ?? ""
            switch fact.opinion {
            case .ban? where isKnown: text = "Запомнил: «\(name)» больше не будет ни в радио, ни в «Моей волне», ни в подборках."
            case .ban?: text = "Запомнил: не включать «\(name)». Исполнителя с таким именем я не нашёл — если это он, напишите имя как в Apple Music."
            case .love?: text = "Запомнил: \(name) в радио и «Моей волне» будет чаще."
            case nil: text = "Запомнил: \(fact.text)"
            }
        }
        return ChatMessage(role: .assistant, text: text)
    }

    /// Запись по словам человека; `isKnown` — такой исполнитель есть. nil — непонятно, об исполнителе ли речь
    private func fact(from command: MemoryCommand) async -> (fact: MusicMemory.Fact, isKnown: Bool)? {
        switch command {
        case .note(let words):
            // «Запомни, что я не люблю Тимати» — это ещё и просьба его не включать
            if let inner = MemoryCommand(words), let own = await fact(from: inner), own.isKnown { return own }
            return (MusicMemory.Fact(text: words.prefix(1).uppercased() + words.dropFirst()), true)
        case .ban(let words):
            if Self.isCurrent(words), let track = AudioPlayerManager.shared.currentTrack {
                let shown = NowPlayingAppleInfo.shared.display(for: track)
                let artist = WaveBuilder.primaryArtist(shown.artist)
                let isAboutSong = words.range(of: "исполнител|групп|пев|артист|рэпер", options: [.regularExpression, .caseInsensitive]) == nil
                return (MusicMemory.Fact(text: "Не включать: \(artist)" + (isAboutSong ? " — \(shown.title)" : ""),
                                         artist: artist, song: isAboutSong ? shown.title : nil, opinion: .ban), true)
            }
            let name = MemoryCommand.artist(in: words)
            let known = await TasteMemory.artistName(name)
            return (MusicMemory.Fact(text: "Не включать: \(known ?? name)", artist: known ?? name, opinion: .ban), known != nil)
        case .opinion(let opinion, let words):
            guard let artist = await TasteMemory.artistName(MemoryCommand.artist(in: words)) else { return nil }
            return (MusicMemory.Fact(text: (opinion == .ban ? "Не включать: " : "Любит: ") + artist, artist: artist, opinion: opinion), true)
        case .show, .forgetAll, .forget:
            return nil
        }
    }

    /// «Эту песню», «этого исполнителя» — то, что сейчас в плеере
    private static func isCurrent(_ words: String) -> Bool {
        words.range(of: "^эт(?:у|о|от|ого|их)(?: |$)", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Коротко обо всём, что помним
    private func summary() -> String {
        var lines: [String] = []
        let favorites = MyWave.favorites().count
        if favorites > 0 {
            let artists = TasteMemory.favoriteArtists().prefix(4).map { $0.name }
            lines.append("♥ \(Formatters.tracks(favorites)) в избранном" + (artists.isEmpty ? "" : ", чаще всего — " + artists.joined(separator: ", ")))
        }
        let dislikes = Dislikes.shared.marks
        if !dislikes.isEmpty {
            lines.append("👎 \(Formatters.tracks(dislikes.count)), последние — " + dislikes.suffix(3).reversed().map { "«\($0.title)»" }.joined(separator: ", "))
        }
        let out = TasteMemory.artistsOut()
        if !out.isEmpty { lines.append("Не включаю: " + out.prefix(10).joined(separator: ", ")) }
        let stations = TasteMemory.stations().prefix(5).map { $0.title }
        if !stations.isEmpty { lines.append("Радио: " + stations.joined(separator: ", ")) }
        let notes = MusicMemory.shared.notes.suffix(10).reversed()
        if !notes.isEmpty { lines.append("Вы рассказали: " + notes.joined(separator: "; ")) }
        guard !lines.isEmpty else {
            return "Пока ничего. Ставьте ♥ и 👎 в плеере или напишите, например: «не включай этого исполнителя», «люблю Кино»."
        }
        return "Вот что я помню:\n" + lines.joined(separator: "\n") + "\nВсё это можно поправить в «Памяти» — кнопка вверху."
    }

    // MARK: Перенос из Яндекс Музыки

    private func yandexAnswer(_ link: URL) async -> ChatMessage {
        guard AppleCatalog.isAvailable else {
            return ChatMessage(
                role: .assistant,
                text: "Чтобы перенести песни, разрешите доступ к Apple Music (Настройки → Apple Music, подписка не нужна): по нему я нахожу каждую песню.",
                isError: true
            )
        }
        switch await YandexMusicImport.load(link) {
        case .success(let imported):
            var playlist = AssistantPlaylist(
                name: imported.name,
                description: "Из Яндекс Музыки",
                requested: imported.requests
            )
            playlist.source = "yandex"
            let more = imported.requests.count >= YandexMusicImport.limit ? " (первые \(YandexMusicImport.limit))" : ""
            return ChatMessage(
                role: .assistant,
                text: "Нашёл «\(imported.name)» в Яндекс Музыке — \(Formatters.tracks(imported.requests.count))\(more). Ищу каждую песню и сразу сохраню плейлист в медиатеку.",
                playlist: playlist
            )
        case .failure(.notFound):
            return ChatMessage(
                role: .assistant,
                text: "Не получилось открыть: плейлист закрытый или ссылка неверная. В Яндекс Музыке сделайте плейлист публичным (для «Мне нравится» — откройте коллекцию в настройках приватности), скопируйте ссылку через «Поделиться» и пришлите ещё раз.",
                isError: true
            )
        case .failure(.network):
            return ChatMessage(
                role: .assistant,
                text: "Яндекс Музыка не ответила — проверьте интернет и пришлите ссылку ещё раз.",
                isError: true
            )
        case .failure(.empty):
            return ChatMessage(role: .assistant, text: "В этом плейлисте нет песен.", isError: true)
        case .failure(.unsupportedLink):
            return ChatMessage(
                role: .assistant,
                text: "Такую ссылку не понимаю — пришлите ссылку на плейлист, «Мне нравится», альбом, песню или исполнителя из Яндекс Музыки.",
                isError: true
            )
        }
    }

    // MARK: Простой режим (без ключа ИИ)

    private func simpleAnswer(for query: String) async -> ChatMessage {
        guard AppleCatalog.isAvailable else {
            return ChatMessage(
                role: .assistant,
                text: "Чтобы я мог отвечать на вопросы и собирать плейлисты, добавьте ключ ИИ в Настройках → ИИ. А для подборок из каталога разрешите доступ к Apple Music.",
                isError: true
            )
        }
        guard let results = try? await AppleCatalog.search(query, limit: 25), !results.songs.isEmpty else {
            return ChatMessage(
                role: .assistant,
                text: "Ничего не нашёл по запросу «\(query)». Попробуйте иначе — или добавьте ключ ИИ в Настройках → ИИ, тогда я пойму любую просьбу.",
                isError: true
            )
        }
        var playlist = AssistantPlaylist(
            name: query.prefix(40).capitalized(with: Locale(identifier: "ru_RU")),
            description: "Песни из Apple Music по запросу",
            requested: results.songs.map { AssistantPlaylist.Request(title: $0.title, artist: $0.artist) }
        )
        playlist.songs = results.songs
        playlist.isResolved = true
        return ChatMessage(
            role: .assistant,
            text: "Без ключа ИИ я умею только искать по Apple Music — вот что нашлось. Добавьте ключ в Настройках → ИИ, и я буду собирать плейлисты по любому описанию и отвечать на вопросы.",
            playlist: playlist
        )
    }

    // MARK: Песни плейлиста в Apple Music

    /// Ищем каждую песню в каталоге Apple Music (по 4 одновременно), карточка обновляется по ходу
    private func resolvePlaylist(messageID: UUID) async {
        guard let index = messages.firstIndex(where: { $0.id == messageID }),
              let playlist = messages[index].playlist, !playlist.isResolved else { return }
        guard AppleCatalog.isAvailable else {
            messages[index].playlist?.isResolved = true
            save()
            return
        }

        let requests = playlist.requested
        var found: [Int: AppleSong] = [:]
        var position = 0
        while position < requests.count {
            let batch = Array(requests.enumerated())[position..<min(position + 4, requests.count)]
            let results = await withTaskGroup(of: (Int, AppleSong?).self) { group -> [(Int, AppleSong?)] in
                for (offset, request) in batch {
                    group.addTask { (offset, await Self.findSong(request)) }
                }
                var collected: [(Int, AppleSong?)] = []
                for await item in group { collected.append(item) }
                return collected
            }
            for (offset, song) in results {
                if let song = song { found[offset] = song }
            }
            position += batch.count
            if let current = messages.firstIndex(where: { $0.id == messageID }) {
                var seen = Set<String>()
                let songs = found.keys.sorted().compactMap { found[$0] }.filter { seen.insert($0.id).inserted }
                messages[current].playlist?.songs = playlist.source == nil ? Self.welcome(songs) : songs
            }
        }
        if let current = messages.firstIndex(where: { $0.id == messageID }) {
            messages[current].playlist?.isResolved = true
            if messages[current].playlist?.source == "yandex" {
                let found = messages[current].playlist?.songs.count ?? 0
                messages[current].playlist?.description = "Из Яндекс Музыки · нашлось \(found) из \(requests.count)"
            }
            save()
            if let songs = messages[current].playlist?.songs {
                AppleSongPlayback.shared.prefetch(Array(songs.prefix(3)))
            }
            // Перенос из Яндекс Музыки — сразу в медиатеку
            if messages[current].playlist?.source == "yandex", !(messages[current].playlist?.songs.isEmpty ?? true) {
                saveToLibrary(messages[current])
            }
        }
    }

    /// Подборка без 👎 и без тех, кого просили не включать. Если таких большинство — человек сам их и попросил
    private static func welcome(_ songs: [AppleSong]) -> [AppleSong] {
        let welcome = songs.filter { $0.isWelcome }
        return welcome.count * 2 >= songs.count ? welcome : songs
    }

    /// Песня в Apple Music: совпадают название и исполнитель, иначе первая из выдачи
    nonisolated private static func findSong(_ request: AssistantPlaylist.Request) async -> AppleSong? {
        let term = request.artist.isEmpty ? request.title : "\(request.artist) \(request.title)"
        guard let results = try? await AppleCatalog.search(term, limit: 8) else { return nil }
        let wantedTitle = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(request.title))
        let wantedArtist = AppleMusicCatalog.normalized(AppleSongPlayback.primaryArtist(request.artist))
        func matches(_ song: AppleSong, artist: Bool) -> Bool {
            let title = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(song.title))
            let titleOK = !title.isEmpty && (title == wantedTitle || title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title))
            guard artist else { return titleOK }
            return titleOK && (wantedArtist.isEmpty || AppleMusicCatalog.normalized(song.artist).contains(wantedArtist))
        }
        return results.songs.first { matches($0, artist: true) }
            ?? results.songs.first { matches($0, artist: false) }
    }

    // MARK: Действия с плейлистом

    func play(_ message: ChatMessage, shuffle: Bool = false) {
        guard let songs = message.playlist?.songs, !songs.isEmpty else { return }
        if shuffle {
            AppleSongPlayback.shared.shuffle(songs)
        } else {
            AudioPlayerManager.shared.isShuffleEnabled = false
            AppleSongPlayback.shared.playFromStart(songs)
        }
    }

    /// Сохранить в медиатеку: создаём плейлист и добавляем песни по мере того, как находим их на YouTube
    func saveToLibrary(_ message: ChatMessage) {
        guard savingMessageID == nil,
              let index = messages.firstIndex(where: { $0.id == message.id }),
              let playlist = messages[index].playlist, !playlist.songs.isEmpty,
              playlist.savedPlaylistID == nil else { return }
        guard let playlistID = PlaylistManager.shared.createPlaylist(name: playlist.name) else { return }
        messages[index].playlist?.savedPlaylistID = playlistID
        savingMessageID = message.id
        save()
        AppRouter.shared.showToast("Сохраняем «\(playlist.name)» в медиатеку", icon: "text.badge.plus")

        let songs = playlist.songs
        Task {
            var added = 0
            for song in songs {
                guard let track = await AppleSongPlayback.shared.resolve(song) else { continue }
                let playerTrack = AppleSongPlayback.shared.playerTrack(for: track)
                PlaylistManager.shared.addTrack(playerTrack.toPlaylistTrack(), to: playlistID)
                added += 1
            }
            savingMessageID = nil
            AppRouter.shared.showToast("«\(playlist.name)»: \(Formatters.tracks(added)) в медиатеке", icon: "checkmark.circle.fill")
        }
    }

    private func save() {
        let recent = Array(messages.suffix(120))
        if let data = try? JSONEncoder().encode(recent) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

// MARK: - Запросы к моделям

enum AssistantAPI {
    struct APIError: LocalizedError {
        let message: String
        var status: Int = 0
        var errorDescription: String? { message }

        /// Перегрузка или временный сбой — стоит повторить / взять другую модель
        var isTransient: Bool {
            if [429, 500, 502, 503, 504, 529].contains(status) { return true }
            let text = message.lowercased()
            return ["high demand", "overloaded", "unavailable", "try again later", "rate limit", "resource exhausted"]
                .contains { text.contains($0) }
        }

        /// Ключ не подошёл
        var isAuth: Bool {
            if status == 401 || status == 403 { return true }
            let text = message.lowercased()
            return text.contains("api key") || text.contains("api_key") || text.contains("invalid x-api-key")
        }

        /// Такой модели нет (или она больше не доступна этому ключу)
        var isModelMissing: Bool {
            status == 404 || message.lowercased().contains("is not found") || message.lowercased().contains("not supported")
        }
    }

    /// Временный сбой — ещё одна попытка через паузу
    private static func withRetry(_ attempt: () async throws -> String) async throws -> String {
        do {
            return try await attempt()
        } catch let error as APIError where error.isTransient {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            return try await attempt()
        }
    }

    static func complete(provider: AIProvider, apiKey: String, system: String, history: [(role: String, text: String)]) async throws -> String {
        switch provider {
        case .claude:
            return try await withRetry { try await claude(apiKey: apiKey, system: system, history: history) }
        case .chatgpt:
            return try await withRetry { try await openAI(apiKey: apiKey, system: system, history: history) }
        case .gemini:
            // Основная модель (с повтором), при перегрузке или если её нет — запасные
            var lastError: Error = APIError(message: "нет ответа")
            for model in [AIProvider.geminiModel] + AIProvider.geminiFallbackModels {
                do {
                    return try await withRetry { try await gemini(apiKey: apiKey, model: model, system: system, history: history) }
                } catch let error as APIError where error.isTransient || error.isModelMissing {
                    lastError = error
                    continue
                }
            }
            throw lastError
        }
    }

    private static func claude(apiKey: String, system: String, history: [(role: String, text: String)]) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": AIProvider.claudeModel,
            "max_tokens": 3000,
            "system": system,
            "messages": history.map { ["role": $0.role, "content": $0.text] }
        ]
        let json = try await send(request, body: body)
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw APIError(message: errorText(json) ?? "пустой ответ") }
        return text
    }

    private static func openAI(apiKey: String, system: String, history: [(role: String, text: String)]) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": AIProvider.openAIModel,
            "messages": [["role": "system", "content": system]] + history.map { ["role": $0.role, "content": $0.text] },
            "response_format": ["type": "json_object"]
        ]
        let json = try await send(request, body: body)
        let choices = json["choices"] as? [[String: Any]] ?? []
        let message = choices.first?["message"] as? [String: Any]
        guard let text = message?["content"] as? String, !text.isEmpty else {
            throw APIError(message: errorText(json) ?? "пустой ответ")
        }
        return text
    }

    private static func gemini(apiKey: String, model: String, system: String, history: [(role: String, text: String)]) async throws -> String {
        var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": history.map { ["role": $0.role == "assistant" ? "model" : "user", "parts": [["text": $0.text]]] },
            "generationConfig": ["responseMimeType": "application/json"]
        ]
        let json = try await send(request, body: body)
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let content = candidates.first?["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]] ?? []
        let text = parts.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw APIError(message: errorText(json) ?? "пустой ответ") }
        return text
    }

    private static func send(_ request: URLRequest, body: [String: Any]) async throws -> [String: Any] {
        var request = request
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status) else {
            throw APIError(message: errorText(json) ?? "ошибка HTTP \(status)", status: status)
        }
        return json
    }

    /// Текст ошибки из ответа API (у всех трёх — поле error.message)
    private static func errorText(_ json: [String: Any]) -> String? {
        if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        return nil
    }
}
