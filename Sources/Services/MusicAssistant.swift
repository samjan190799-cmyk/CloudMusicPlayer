import Foundation
import UIKit

// MARK: - Модели чата

/// Плейлист, который собрал ассистент: что просили и какие песни нашлись
struct AssistantPlaylist: Codable, Equatable {
    struct Request: Codable, Equatable {
        let title: String
        let artist: String
        /// id песни в `songs`, если она нашлась
        var songID: String? = nil
        /// true — такой песни нет, false — каталог не ответил, nil — ещё не искали (или нашлась)
        var isAbsent: Bool? = nil
        /// Не одна песня: всё у исполнителя или альбом (`title`) целиком
        var whole: Whole? = nil

        enum Whole: String, Codable {
            case artist
            case album
        }

        /// «Кино — Перемен»
        var caption: String {
            switch whole {
            case .artist?: return "\(artist) — все песни"
            case .album?: return [artist, "альбом «\(title)»"].filter { !$0.isEmpty }.joined(separator: " — ")
            case nil: return [artist, title].filter { !$0.isEmpty }.joined(separator: " — ")
            }
        }

        /// Одна и та же просьба, как бы её ни записали
        var key: String {
            (whole?.rawValue ?? "") + AppleMusicCatalog.normalized(artist) + "|" + AppleMusicCatalog.normalized(title)
        }
    }

    /// Как подбирать песни
    enum Pick: String, Codable {
        /// На усмотрение ассистента
        case any
        /// Только то, чего у человека ещё нет
        case new
        /// Все его песни, которые подходят под просьбу
        case all
        /// Песни, которые он перечислил сам
        case named
    }

    /// Что сделать с готовым плейлистом
    enum Action: String, Codable {
        case save
        case play
        case download
    }

    var name: String
    var description: String
    var requested: [Request]
    /// Найденные песни, в том же порядке
    var songs: [AppleSong] = []
    /// Поиск песен закончен
    var isResolved = false
    /// id сохранённого плейлиста в медиатеке
    var savedPlaylistID: UUID? = nil
    /// Откуда список: "yandex" — перенос по ссылке из Яндекс Музыки (после поиска сохраняется в медиатеку сам)
    var source: String? = nil

    // Полей ниже в чатах прежних версий нет
    var pick: Pick? = nil
    /// Сколько песен должно получиться; не хватает — ассистент добирает
    var wanted: Int? = nil
    /// Что ещё предстоит сделать, когда песни найдутся
    var actions: [Action]? = nil
    /// Плейлист пользователя, в который просили добавить песни (nil — создаётся новый)
    var target: UUID? = nil
    /// id песен, до которых сохранение в медиатеку ещё не дошло (приложение могли закрыть на середине)
    var unsaved: [String]? = nil
    /// id песен, звука которых на YouTube нет: в медиатеку они не попали
    var silent: [String]? = nil

    /// Что искали и не нашли. В чатах прежних версий этого не узнать: там пометок нет
    var missing: [Request] {
        requested.filter { $0.songID == nil && $0.isAbsent != nil }
    }

    /// Чего не хватает и почему — показываем под плейлистом: молча ничего не пропадает
    struct Gap: Equatable {
        let title: String
        /// «Исполнитель — Название»
        var songs: [String] = []
    }

    var gaps: [Gap] {
        guard isResolved else { return [] }
        var gaps: [Gap] = []
        func add(_ title: String, _ songs: [String]) {
            if !songs.isEmpty { gaps.append(Gap(title: "\(title) (\(songs.count))", songs: songs)) }
        }
        if let wanted = wanted, isFree, songs.count < wanted, !songs.isEmpty { gaps.append(Gap(title: "Набралось \(songs.count) из \(wanted)")) }
        add("Нет связи — ещё не искал", missing.filter { $0.isAbsent == false }.map { $0.caption })
        add("Не нашлись", missing.filter { $0.isAbsent == true }.map { $0.caption })
        let silent = Set(self.silent ?? [])
        add("Нет на YouTube, в медиатеку не попали", songs.filter { silent.contains($0.id) }.map { "\($0.artist) — \($0.title)" })
        return gaps
    }

    /// Поиск или сохранение ещё не закончены
    var isInProgress: Bool { !isResolved || !(unsaved ?? []).isEmpty }

    /// Песни подбирал ассистент: неподходящую можно заменить другой
    var isFree: Bool { pick == .any || pick == .new }

    /// Записать результат поиска и собрать `songs` в порядке просьбы
    mutating func fill(_ found: [Int: AppleSong], absent: [Int: Bool]) {
        for (index, song) in found { requested[index].songID = song.id }
        for (index, isAbsent) in absent { requested[index].isAbsent = isAbsent }
        arrange(songs + found.sorted { $0.key < $1.key }.map { $0.value })
    }

    /// Песни, которые остались в `requested`, — по порядку и без повторов
    mutating func arrange(_ known: [AppleSong]) {
        let byID = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        songs = requested.compactMap { request in
            guard let id = request.songID, seen.insert(id).inserted else { return nil }
            return byID[id]
        }
    }

    mutating func remove(_ unwanted: [AppleSong]) {
        let ids = Set(unwanted.map { $0.id })
        requested.removeAll { $0.songID.map(ids.contains) ?? false }
        arrange(songs)
    }
}

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    var id = UUID()
    let role: Role
    /// Пустой — если плейлистов в ответе несколько: у второго и следующих только карточка
    var text: String
    var playlist: AssistantPlaylist? = nil
    /// Что ассистент запомнил или забыл с этим ответом
    var memoryNote: String? = nil
    var isError = false
    var date = Date()
}

// MARK: - Ассистент

/// Музыкальный ассистент: отвечает на вопросы, собирает плейлисты и помнит вкус (`TasteMemory`, `MusicMemory`).
/// Знает все песни пользователя по номерам (`AssistantLibrary`), поэтому свои песни не ищет заново и не теряет.
/// Модель — та, что выбрана в Настройках → ИИ (Gemini, ChatGPT или Claude, ключ пользователя).
/// Без ключа работает простой режим: поиск по каталогу Apple Music и просьбы о памяти (`MemoryCommand`).
@MainActor
final class MusicAssistant: ObservableObject {
    static let shared = MusicAssistant()

    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isThinking = false
    /// Чем занят, если ответ требует времени: «Проверяю, не пропустил ли песни»
    @Published private(set) var thinkingNote: String? = nil

    /// «Ищу песни: 12 из 30»
    struct Step: Equatable {
        let text: String
        var done = 0
        var total = 0
        var line: String { total > 0 ? "\(text): \(done) из \(total)" : text }
    }

    /// Что сейчас происходит с плейлистом (по id сообщения)
    @Published private(set) var progress: [UUID: Step] = [:]
    /// Плейлисты, на которых сохранение остановилось: YouTube не отвечает
    @Published private(set) var stalledSaves: Set<UUID> = []

    /// Плейлисты, которыми уже занимаемся
    private var inWork: Set<UUID> = []
    private var answering: Task<Void, Never>? = nil
    private var savingTask: Task<Void, Never>? = nil
    private var saveScheduled = false
    /// Растёт с каждой очисткой чата: ответ на вопрос, который уже стёрли, не нужен
    private var chatNumber = 0
    private let disk = DispatchQueue(label: "assistant.chat", qos: .utility)
    private static let unfinishedKey = "assistantHasUnfinishedWork"

    nonisolated private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AssistantChat.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) {
            messages = saved
        }
        if messages.last?.role == .user {
            messages.append(ChatMessage(role: .assistant, text: "Приложение закрыли раньше, чем я успел ответить.", isError: true))
        }
        Task { await resume() }
    }

    /// Приложение закрыли, пока ассистент искал или сохранял песни, — при запуске он продолжает, не дожидаясь,
    /// когда откроют его вкладку
    static func resumeAfterLaunch() {
        if UserDefaults.standard.bool(forKey: unfinishedKey) { _ = shared }
    }

    private func resume() async {
        runSaving()
        for message in messages where message.playlist?.isResolved == false { await finishPlaylist(message.id, talk: nil) }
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
        let chat = chatNumber

        answering = Task {
            stayAwake()
            defer { fallAsleep() }
            var answers: [ChatMessage]
            var talk: Talk? = nil
            if let link = YandexMusicImport.link(in: trimmed) {
                // Ссылка на Яндекс Музыку — переносим список песен, ИИ не нужен
                answers = [await yandexAnswer(link)]
            } else if hasAI {
                (answers, talk) = await askAI(trimmed)
            } else if let command = MemoryCommand(trimmed), let done = await perform(command) {
                answers = [done]
            } else {
                answers = [await simpleAnswer(for: trimmed)]
            }
            guard chat == chatNumber else { return }
            isThinking = false
            thinkingNote = nil
            messages += answers
            save()
            for answer in answers where answer.playlist != nil {
                await finishPlaylist(answer.id, talk: talk)
            }
        }
    }

    func clear() {
        chatNumber += 1
        answering?.cancel()
        isThinking = false
        thinkingNote = nil
        messages.removeAll()
        progress = [:]
        stalledSaves = []
        save()
    }

    /// Приложение свернули, пока ассистент занят: iOS даёт доделать начатое, обычно около полминуты
    private var works = 0
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private func stayAwake() {
        works += 1
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Assistant") { [weak self] in
            // Время вышло. Не отпустить сразу — iOS закроет приложение
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    private func fallAsleep() {
        works -= 1
        if works == 0 { endBackgroundTask() }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Чем занят ассистент — если этот разговор ещё не стёрли
    private func note(_ text: String) {
        if !Task.isCancelled { thinkingNote = text }
    }

    // MARK: Ответ ИИ

    /// Один вопрос к модели. Правила и песни не меняются и в уточняющих запросах: провайдер узнаёт начало
    /// и не читает его заново
    private struct Talk {
        let facts: [MusicMemory.Fact]
        let library: AssistantLibrary
        let rules: String
        let memory: String
        var history: [(role: String, text: String)]
    }

    private func makeTalk() async -> Talk {
        let facts = MusicMemory.shared.facts
        let library = await AssistantLibrary.snapshot(chat: messages.compactMap { $0.playlist })
        return Talk(facts: facts, library: library, rules: AssistantPrompt.rules(library), memory: AssistantPrompt.memory(facts),
                    history: AssistantPrompt.history(messages, library: library))
    }

    /// Спросить модель; `text` — просьба приложения дополнить её предыдущий ответ
    private func ask(_ talk: Talk, adding text: String? = nil) async throws -> (answer: AssistantAnswer, talk: Talk) {
        var talk = talk
        if let text = text { talk.history.append(("user", text)) }
        // Длинный список модель пишет минутами, а ответ приходит целиком — ждём дольше обычного
        let raw = try await AssistantAPI.complete(provider: provider, apiKey: apiKey, system: talk.rules, memory: talk.memory,
                                                  history: talk.history, timeout: 280)
        talk.history.append(("assistant", raw))
        return (AssistantAnswer(raw), talk)
    }

    private func askAI(_ question: String) async -> (answers: [ChatMessage], talk: Talk?) {
        do {
            let whole = try await wholeAnswer(await makeTalk())
            let talk = whole.talk
            var answer = whole.answer
            guard !answer.isBroken else { throw AssistantAPI.APIError(message: "ответ оборвался на середине") }
            let isIncomplete = answer.isCut
            answer = await checked(answer, question: question, talk: talk)

            let playlists = answer.lists.compactMap { makePlaylist(from: $0, library: talk.library) }
            var text = answer.reply.isEmpty ? "Готово!" : answer.reply
            if isIncomplete { text += "\n\nСписок оборвался — напишите «продолжи», и я его допишу." }
            var first = ChatMessage(role: .assistant, text: text, playlist: playlists.first)
            first.memoryNote = await updateMemory(answer, numbered: talk.facts, question: question)
            return ([first] + playlists.dropFirst().map { ChatMessage(role: .assistant, text: "", playlist: $0) }, talk)
        } catch {
            // Запомнить и забыть можно и без ответа модели
            if let command = MemoryCommand(question), let done = await perform(command) { return ([done], nil) }
            return ([ChatMessage(role: .assistant, text: Self.failureText(error, provider: provider), isError: true)], nil)
        }
    }

    /// Ответ целиком: длинный список, который оборвался, модель дописывает с того же места
    private func wholeAnswer(_ start: Talk) async throws -> (answer: AssistantAnswer, talk: Talk) {
        var (answer, talk) = try await ask(start)
        for _ in 0..<6 where answer.isCut && !answer.lists.isEmpty {
            note("Список длинный — дописываю")
            let before = answer.songCount
            guard let next = try? await ask(talk, adding: AssistantPrompt.goOn(after: answer)), !next.answer.isBroken else { break }
            talk = next.talk
            answer.resume(with: next.answer)
            if answer.songCount == before { break }
        }
        return (answer, talk)
    }

    // MARK: Ничего не пропущено?

    /// Модели пропускают песни в длинных списках, поэтому то, что должно быть полным, проверяем отдельно
    private func checked(_ start: AssistantAnswer, question: String, talk: Talk) async -> AssistantAnswer {
        var answer = start
        let library = talk.library
        // «Все», «разложи» — значит, полный список, даже если модель так его не пометила
        let wantsAll = Self.says("(?:^|[^а-яё])(?:все|всё|всеми|(?<!для )всех|всю|кажд[а-яё]+|целиком|полностью|разлож[а-яё]+|раздели[а-яё]*|рассортир[а-яё]+|распредел[а-яё]+)(?![а-яё])", question)
        for index in answer.lists.indices where wantsAll && answer.lists[index].pick == .any && answer.lists[index].count == nil {
            let picks = library.picks(answer.lists[index].songs)
            if !picks.isEmpty, picks.allSatisfy({ $0.song != nil }) { answer.lists[index].pick = .all }
        }

        for index in answer.lists.indices where answer.lists[index].pick == .named {
            let lines = Self.songLines(question)
            if lines.count >= 3, answer.lists.count == 1 {
                answer.lists[index].songs = Self.adding(lines, to: answer.lists[index].songs, library: library)
            } else if library.picks(answer.lists[index].songs).count >= 10 {
                note("Сверяю список с вашим")
                if let more = try? await ask(talk, adding: AssistantPrompt.checkNamed(answer.lists[index].name)).answer {
                    more.lists.forEach { answer.lists[index].songs += $0.songs }
                }
            }
        }

        let partial = answer.lists.contains { $0.pick == .all && !library.isWhole($0.songs) }
        if partial {
            for _ in 0..<2 {
                let before = library.numbers(in: answer).count
                await checkAll(&answer, question: question, talk: talk)
                // Нашлось много пропущенного — смотрим ещё раз
                guard (library.numbers(in: answer).count - before) * 6 > before else { break }
            }
        }
        if let name = answer.rest ?? (partial && answer.lists.count > 1 && wantsAll ? "Остальное" : nil) {
            let left = leftOut(of: answer, question: question, library: library)
            if !left.isEmpty, answer.lists.contains(where: { $0.pick == .all }) {
                answer.lists.append(.init(name: name, description: "Всё, что не вошло в другие", pick: .all,
                                          actions: answer.lists.first?.actions ?? [], songs: left))
            }
        }
        return answer
    }

    /// Песни, из которых просили выбирать, но которых нет ни в одном плейлисте ответа
    private func leftOut(of answer: AssistantAnswer, question: String, library: AssistantLibrary) -> [Int] {
        let taken = library.numbers(in: answer)
        let isAboutFavorites = Self.says("избранн|любим|лайк|понравивш|♥|❤", question)
            && !taken.contains { $0 > library.lastFavorite }
        return Array(1..<((isAboutFavorites ? library.lastFavorite : library.lastOwn) + 1)).filter { !taken.contains($0) }
    }

    /// Показать модели свои песни, которых она не взяла: какие ещё подходят
    private func checkAll(_ answer: inout AssistantAnswer, question: String, talk: Talk) async {
        let left = leftOut(of: answer, question: question, library: talk.library)
        guard !left.isEmpty else { return }
        note("Проверяю, не пропустил ли песни")
        let size = 250
        let parts = stride(from: 0, to: min(left.count, size * 10), by: size).map { Array(left[$0..<min($0 + size, left.count)]) }
        for pair in stride(from: 0, to: parts.count, by: 2).map({ Array(parts[$0..<min($0 + 2, parts.count)]) }) {
            let answers = await withTaskGroup(of: (Int, AssistantAnswer?).self) { group -> [AssistantAnswer] in
                for (index, part) in pair.enumerated() {
                    group.addTask { @MainActor in
                        (index, try? await self.ask(talk, adding: AssistantPrompt.checkAll(part, library: talk.library)).answer)
                    }
                }
                var found: [(Int, AssistantAnswer)] = []
                for await (index, answer) in group { if let answer = answer { found.append((index, answer)) } }
                return found.sorted { $0.0 < $1.0 }.map { $0.1 }
            }
            answers.forEach { answer.fill(from: $0) }
        }
    }

    private static func says(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Песни, которые человек перечислил строками: «1. Кино — Перемен». Вступление («Собери плейлист - вот песни:») — не песня
    static func songLines(_ text: String) -> [(artist: String, title: String)] {
        let mark = "^\\s*(?:\\d{1,4}\\s*[.)]|[-–—•*])\\s*"
        var lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).hasSuffix(":") }
        let marked = lines.filter { says(mark, $0) }
        if marked.count >= 3 { lines = marked }
        return lines.compactMap { line in
            let clean = line.replacingOccurrences(of: mark, with: "", options: .regularExpression)
            for separator in [" — ", " – ", " - "] {
                guard let range = clean.range(of: separator) else { continue }
                let artist = clean[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let title = clean[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !artist.isEmpty, !title.isEmpty { return (artist, title) }
            }
            return nil
        }
    }

    /// Дописать в ответ модели строки человека, которых в нём не хватает, — на их места
    private static func adding(_ lines: [(artist: String, title: String)], to songs: [Any], library: AssistantLibrary) -> [Any] {
        let picks = library.picks(songs)
        guard picks.count < lines.count else { return songs }
        var left = picks.map { $0.request }
        var missing = Array(lines.enumerated())
        // Сначала точные совпадения, потом похожие: модель могла исправить опечатку, порядок слов или убрать пометку
        let checks: [(AssistantPlaylist.Request, (artist: String, title: String)) -> Bool] = [
            { $0.key == AssistantPlaylist.Request(title: $1.title, artist: $1.artist).key },
            { request, line in
                let title = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(request.title))
                return !title.isEmpty && AppleMusicCatalog.normalized(line.artist + line.title).contains(title)
            },
            { NameMatching.titlesAlike($0.title, $1.title) || NameMatching.titlesAlike($0.title, $1.artist) }
        ]
        for isSame in checks {
            missing.removeAll { _, line in
                guard let index = left.firstIndex(where: { isSame($0, line) }) else { return false }
                left.remove(at: index)
                return true
            }
        }
        var result = picks.map { pick -> Any in
            pick.request.songID.flatMap(library.number(of:)) ?? ["title": pick.request.title, "artist": pick.request.artist]
        }
        for (index, line) in missing.prefix(lines.count - picks.count) {
            result.insert(["title": line.title, "artist": line.artist], at: min(index, result.count))
        }
        return result
    }

    /// Плейлист чата из ответа модели: свои песни — сразу, новые ещё предстоит найти
    private func makePlaylist(from list: AssistantAnswer.List, library: AssistantLibrary) -> AssistantPlaylist? {
        var picks = library.picks(list.songs, except: list.except)
        let target = list.addTo.flatMap(library.target)
        let isFree = list.pick == .any || list.pick == .new
        if list.pick == .new {
            // Просили то, чего у него нет. Своих большинство — модель просто не так пометила плейлист
            let fresh = picks.filter { $0.request.songID.flatMap(library.number(of:)).map { !library.isOwn($0) } ?? true }
            if fresh.count * 2 >= picks.count { picks = fresh }
        }
        if isFree, target == nil {
            let welcome = picks.filter { $0.song?.isWelcome ?? true }
            if welcome.count * 2 >= picks.count { picks = welcome }
        }
        if isFree, let count = list.count { picks = Array(picks.prefix(count)) }
        guard !picks.isEmpty else { return nil }

        var playlist = AssistantPlaylist(name: target?.name ?? (list.name.isEmpty ? "Подборка" : list.name),
                                         description: list.description, requested: picks.map { $0.request })
        playlist.songs = picks.compactMap { $0.song }
        playlist.pick = list.pick
        // «Все песни Кино» — сколько их, станет известно позже
        let isCounted = !picks.contains { $0.request.whole != nil }
        playlist.wanted = isFree ? list.count ?? (isCounted ? picks.count : nil) : nil
        playlist.target = target?.id
        playlist.actions = target == nil || list.actions.contains(.save) ? list.actions : list.actions + [.save]
        return playlist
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
    private func updateMemory(_ answer: AssistantAnswer, numbered facts: [MusicMemory.Fact], question: String) async -> String? {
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
        // «Плейлист из избранного» собираем и без ИИ
        if Self.says("избранн", query) {
            let picks = await AssistantLibrary.snapshot(chat: []).picks(["♥"])
            if !picks.isEmpty {
                var playlist = AssistantPlaylist(name: "Моё избранное", description: "Все песни с ♥", requested: picks.map { $0.request })
                playlist.songs = picks.compactMap { $0.song }
                playlist.pick = .all
                if Self.says("созда|сдела|сохрани", query) { playlist.actions = [.save] }
                return ChatMessage(role: .assistant, text: "Собрал всё ваше избранное. Чтобы я подбирал из него по жанру или настроению, добавьте ключ ИИ в Настройках → ИИ.",
                                   playlist: playlist)
            }
        }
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

    // MARK: Песни плейлиста

    private func current(_ id: UUID) -> AssistantPlaylist? {
        messages.first { $0.id == id }?.playlist
    }

    private func update(_ id: UUID, _ change: (inout AssistantPlaylist) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }), var playlist = messages[index].playlist else { return }
        change(&playlist)
        messages[index].playlist = playlist
        scheduleSave()
    }

    /// Найти песни, добрать недостающие и сделать, что просили: сохранить, включить, скачать
    private func finishPlaylist(_ id: UUID, talk: Talk?) async {
        guard current(id)?.isResolved == false, inWork.insert(id).inserted else { return }
        defer { inWork.remove(id) }
        let library: AssistantLibrary
        if let talk = talk { library = talk.library } else { library = await AssistantLibrary.snapshot(chat: []) }
        await findSongs(id, library: library)
        await fillUp(id, talk: talk)
        progress[id] = nil
        update(id) { playlist in
            playlist.isResolved = true
            if playlist.source == "yandex" {
                let found = playlist.requested.filter { $0.songID != nil }.count
                playlist.description = "Из Яндекс Музыки · нашлось \(found) из \(playlist.requested.count)"
            }
        }
        guard let message = messages.first(where: { $0.id == id }), let playlist = message.playlist, !playlist.songs.isEmpty else { return }
        AppleSongPlayback.shared.prefetch(Array(playlist.songs.prefix(3)))

        let actions = playlist.actions ?? []
        update(id) { $0.actions = nil }
        if actions.contains(.play), Date().timeIntervalSince(message.date) < 600 { play(message) }
        // Перенос из Яндекс Музыки — сразу в медиатеку
        if actions.contains(.save) || playlist.source == "yandex" { saveToLibrary(message) }
        if actions.contains(.download) { AppleSongPlayback.shared.downloadAll(playlist.songs) }
    }

    /// Найти песни, у которых записи ещё нет: своим поиск не нужен
    private func findSongs(_ id: UUID, library: AssistantLibrary) async {
        await openWholeLists(id, library: library)
        guard let start = current(id) else { return }
        AppleSongPlayback.shared.adoptOwn(start.songs)
        let pending = start.requested.indices.filter { start.requested[$0].songID == nil && start.requested[$0].isAbsent == nil }
        if await search(for: pending, of: id) {
            // Сеть есть, а о каких-то песнях каталог промолчал — спрашиваем о них ещё раз
            let unanswered = pending.filter { current(id)?.requested[$0].isAbsent == false }
            if !unanswered.isEmpty {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                _ = await search(for: unanswered, of: id)
            }
        }
        guard start.isFree, start.target == nil else { return }
        // Подборка без 👎 и без тех, кого просили не включать. Если таких большинство — человек сам их и попросил
        update(id) { playlist in
            let unwanted = playlist.songs.filter { song in
                if start.pick == .new, !AppleSongPlayback.isOwn(song.id),
                   let number = library.number(title: song.title, artist: song.artist), library.isOwn(number) { return true }
                return !song.isWelcome
            }
            if unwanted.count * 2 <= playlist.songs.count { playlist.remove(unwanted) }
        }
    }

    /// По 4 песни одновременно, карточка обновляется по ходу. false — сети нет или чат очистили: дальше искать незачем
    private func search(for pending: [Int], of id: UUID) async -> Bool {
        // Названное человеком ищем до конца: нет в Apple Music — на YouTube
        guard let start = current(id) else { return false }
        let isExact = !start.isFree
        let width = AppleCatalog.isAvailable ? 4 : 2
        var silence = 0
        for position in stride(from: 0, to: pending.count, by: width) {
            progress[id] = Step(text: "Ищу песни", done: position, total: pending.count)
            let batch = pending[position..<min(position + width, pending.count)]
            let outcomes = await withTaskGroup(of: (Int, AppleSongSearch.Outcome).self) { group -> [Int: AppleSongSearch.Outcome] in
                for index in batch {
                    let request = start.requested[index]
                    group.addTask { (index, await Self.findSong(request, isExact: isExact)) }
                }
                var collected: [Int: AppleSongSearch.Outcome] = [:]
                for await (index, outcome) in group { collected[index] = outcome }
                return collected
            }
            // Пока искали, чат очистили
            guard current(id) != nil else { return false }
            var found: [Int: AppleSong] = [:]
            var absent: [Int: Bool] = [:]
            for (index, outcome) in outcomes {
                switch outcome {
                case .found(let song): found[index] = song
                case .notFound: absent[index] = true
                case .noAnswer: absent[index] = false
                }
            }
            silence = absent.values.filter { !$0 }.count == outcomes.count ? silence + 1 : 0
            // Ни одного ответа два раза подряд — нет сети: остальные не мучаем, их можно поискать ещё раз
            if silence == 2 { pending[position...].forEach { absent[$0] = false } }
            update(id) { $0.fill(found, absent: absent) }
            if silence == 2 { return false }
        }
        return true
    }

    /// «Все песни Кино» и «альбом целиком» становятся песнями: список даёт каталог, модель по памяти половину забывает
    private func openWholeLists(_ id: UUID, library: AssistantLibrary) async {
        for request in current(id)?.requested ?? [] where request.whole != nil && request.isAbsent == nil {
            let isAlbum = request.whole == .album
            progress[id] = Step(text: isAlbum ? "Открываю альбом «\(request.title)»" : "Собираю все песни: \(request.artist)")
            var list: [AppleSong]? = []
            if AppleCatalog.isAvailable {
                list = isAlbum ? await AppleSongSearch.album(request.title, artist: request.artist)
                    : await AppleSongSearch.everything(by: request.artist)
            }
            update(id) { playlist in
                guard let index = playlist.requested.firstIndex(of: request) else { return }
                guard let list = list, !list.isEmpty else {
                    playlist.requested[index].isAbsent = list != nil
                    return
                }
                let songs = list.compactMap { song -> AppleSong? in
                    guard let number = library.number(title: song.title, artist: song.artist), library.isOwn(number) else { return song }
                    // Что у человека уже есть — берём его записью. А просил только новое — не берём
                    return playlist.pick == .new ? nil : library.entries[number - 1].song
                }
                playlist.requested.replaceSubrange(index...index, with: songs.map { .init(title: $0.title, artist: $0.artist, songID: $0.id) })
                playlist.arrange(playlist.songs + songs)
            }
        }
    }

    /// Песня в Apple Music, а названная самим человеком — и на YouTube, если в каталоге её нет или доступа к нему не дали
    nonisolated private static func findSong(_ request: AssistantPlaylist.Request, isExact: Bool) async -> AppleSongSearch.Outcome {
        if AppleCatalog.isAvailable {
            var outcome = await AppleSongSearch.find(title: request.title, artist: request.artist, isThorough: true)
            if case .notFound = outcome, isExact, !request.artist.isEmpty {
                // «Перемен — Кино»: исполнитель и название перепутаны местами
                outcome = await AppleSongSearch.find(title: request.artist, artist: request.title, isThorough: false)
            }
            if case .found = outcome { return outcome }
            guard isExact else { return outcome }
        }
        let song = AppleSong(id: "ask:" + request.key, title: request.title, artist: request.artist, album: nil, durationSeconds: 0, artworkTemplate: nil)
        let pair = await AppleSongPlayback.shared.resolveDetailed(song)
        guard let track = pair.track else { return pair.reachable ? .notFound : .noAnswer }
        return .found(AppleSong(id: song.id, title: song.title, artist: song.artist, album: nil, durationSeconds: track.duration,
                                artworkTemplate: track.thumbnailUrl.isEmpty ? nil : track.thumbnailUrl))
    }

    /// Подборка вышла короче, чем просили: часть песен не нашлась или не подошла — модель предлагает другие
    private func fillUp(_ id: UUID, talk: Talk?) async {
        var talk = talk
        for _ in 0..<3 {
            guard hasAI, let playlist = current(id), playlist.isFree, let wanted = playlist.wanted,
                  playlist.songs.count < wanted,
                  // Каталог молчит — новых песен там сейчас не найти
                  !playlist.requested.contains(where: { $0.isAbsent == false }) else { break }
            let lacking = wanted - playlist.songs.count
            progress[id] = Step(text: "Подбираю ещё \(lacking)")
            if talk == nil { talk = await makeTalk() }
            guard let talk = talk else { break }
            // С запасом: и среди новых что-нибудь не найдётся
            let request = AssistantPrompt.fill(playlist, count: lacking + max(2, lacking / 3), library: talk.library)
            guard let list = try? await ask(talk, adding: request).answer.lists.first, current(id) != nil else { break }
            let known = Set(playlist.requested.compactMap { $0.songID })
            let asked = Set(playlist.requested.map { $0.key })
            let picks = talk.library.picks(list.songs).filter { pick in
                if let song = pick.song {
                    return !known.contains(song.id) && song.isWelcome
                        && !(playlist.pick == .new && talk.library.number(of: song.id).map(talk.library.isOwn) == true)
                }
                return !asked.contains(pick.request.key)
            }
            guard !picks.isEmpty else { break }
            update(id) { playlist in
                playlist.requested += picks.map { $0.request }
                playlist.arrange(playlist.songs + picks.compactMap { $0.song })
            }
            await findSongs(id, library: talk.library)
            guard let count = current(id)?.songs.count, count > playlist.songs.count else { break }
        }
        update(id) { playlist in
            guard playlist.isFree, let wanted = playlist.wanted, playlist.songs.count >= wanted else { return }
            // Лишнее не нужно, а вместо ненайденных уже есть другие
            let kept = Set(playlist.songs.prefix(wanted).map { $0.id })
            playlist.requested.removeAll { $0.songID.map { !kept.contains($0) } ?? true }
            playlist.arrange(playlist.songs)
        }
    }

    // MARK: Действия с плейлистом

    func play(_ message: ChatMessage, from index: Int? = nil, shuffle: Bool = false) {
        guard let songs = current(message.id)?.songs ?? message.playlist?.songs, !songs.isEmpty else { return }
        if shuffle {
            AppleSongPlayback.shared.shuffle(songs)
        } else if let index = index {
            AppleSongPlayback.shared.play(songs, at: index)
        } else {
            AudioPlayerManager.shared.isShuffleEnabled = false
            AppleSongPlayback.shared.playFromStart(songs)
        }
    }

    /// Поискать ещё раз то, что не нашлось: сеть вернулась или песню выложили
    func searchAgain(_ message: ChatMessage) {
        guard let before = current(message.id), before.isResolved, !inWork.contains(message.id) else { return }
        let silent = Set(before.silent ?? [])
        update(message.id) { playlist in
            playlist.isResolved = false
            for index in playlist.requested.indices where playlist.requested[index].songID == nil { playlist.requested[index].isAbsent = nil }
        }
        Task {
            await finishPlaylist(message.id, talk: nil)
            guard let playlist = current(message.id) else { return }
            let known = Set(before.songs.map { $0.id })
            let more = playlist.songs.map { $0.id }.filter { !known.contains($0) || silent.contains($0) }
            // Плейлист уже в медиатеке — нашедшееся добавляем и туда
            if playlist.savedPlaylistID != nil, !more.isEmpty {
                update(message.id) { playlist in
                    playlist.silent = nil
                    playlist.unsaved = (playlist.unsaved ?? []) + more
                }
                runSaving()
            } else if more.isEmpty {
                AppRouter.shared.showToast("Больше ничего не нашлось", icon: "magnifyingglass")
            }
        }
    }

    // MARK: Сохранение в медиатеку

    /// Плейлист уже лежит в медиатеке целиком (удалили там — можно сохранить снова)
    func isSaved(_ playlist: AssistantPlaylist) -> Bool {
        guard let id = playlist.savedPlaylistID, (playlist.unsaved ?? []).isEmpty else { return false }
        return PlaylistManager.shared.playlists.contains { $0.id == id }
    }

    /// Сохранить в медиатеку: новым плейлистом или в тот, куда просили добавить. Свои песни — сразу, остальным сначала
    /// ищем звук на YouTube. Закроют приложение — при следующем запуске продолжим с того же места
    func saveToLibrary(_ message: ChatMessage) {
        guard let playlist = current(message.id), playlist.isResolved, !playlist.songs.isEmpty, !isSaved(playlist) else { return }
        let manager = PlaylistManager.shared
        func existing(_ id: UUID?) -> UUID? { manager.playlists.first { $0.id == id }?.id }
        let started = existing(playlist.savedPlaylistID)
        guard let id = started ?? existing(playlist.target) ?? manager.createPlaylist(name: playlist.name) else { return }
        update(message.id) { playlist in
            playlist.savedPlaylistID = id
            if started == nil {
                playlist.unsaved = playlist.songs.map { $0.id }
                playlist.silent = nil
            }
        }
        stalledSaves.remove(message.id)
        save()
        runSaving()
    }

    /// Плейлисты сохраняются по очереди: несколько из одного ответа не мешают друг другу
    private func runSaving() {
        guard savingTask == nil else { return }
        savingTask = Task {
            stayAwake()
            defer { fallAsleep() }
            while let message = messages.first(where: { !($0.playlist?.unsaved ?? []).isEmpty && !stalledSaves.contains($0.id) }) {
                await store(message.id)
                progress[message.id] = nil
            }
            savingTask = nil
        }
    }

    /// Сколько песен попало в медиатеку
    private struct Saved {
        var added = 0
        /// Уже были в плейлисте, в который просили добавить (или звучат тем же роликом)
        var repeated = 0
    }

    private func store(_ id: UUID) async {
        guard let playlist = current(id), let target = playlist.savedPlaylistID else { return }
        let playback = AppleSongPlayback.shared
        playback.adoptOwn(playlist.songs)
        let waiting = Set(playlist.unsaved ?? [])
        var queue = playlist.songs.filter { waiting.contains($0.id) }
        // Найденное держим и у себя: общий список пар могут почистить раньше, чем песня попадёт в плейлист
        var pairs: [String: YouTubeTrack] = [:]
        // Песни, о которых YouTube не ответил: вернёмся к ним в конце
        var later: [AppleSong] = []
        var isRetry = false
        var silence = 0
        var saved = Saved()
        // Начало сохранено раньше: приложение закрыли, и часть песен может уже лежать в плейлисте. Это не повторы
        let isContinued = playlist.target == nil && waiting.count < playlist.songs.count
        while !queue.isEmpty || !later.isEmpty {
            // Чат очистили или плейлист удалили — сохранять больше некуда
            guard let now = current(id), PlaylistManager.shared.playlists.contains(where: { $0.id == target }) else {
                update(id) { $0.unsaved = [] }
                return
            }
            if silence == 3 || (queue.isEmpty && isRetry) {
                // Песни остаются в `unsaved` до «Продолжить» или следующего запуска приложения
                stalledSaves.insert(id)
                AppRouter.shared.showToast("YouTube не отвечает — «\(now.name)» сохранён не весь", icon: "exclamationmark.triangle.fill")
                return
            }
            if queue.isEmpty {
                isRetry = true
                (queue, later) = (later, [])
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            progress[id] = Step(text: "Сохраняю в медиатеку", done: now.songs.count - (now.unsaved ?? []).count, total: now.songs.count)

            // Песни, звук которых уже есть, кладём разом, остальным ищем его по две — порядок остаётся прежним
            var ready: [(song: AppleSong, track: YouTubeTrack)] = []
            for song in queue {
                guard let track = pairs[song.id] ?? playback.resolved[song.id] else { break }
                ready.append((song, track))
            }
            guard ready.isEmpty else {
                put(ready, into: target, of: id, saved: &saved)
                queue.removeFirst(ready.count)
                continue
            }
            let batch = Array(queue.prefix(2))
            let answers = await withTaskGroup(of: (String, YouTubeTrack?, Bool).self) { group -> [(id: String, track: YouTubeTrack?, reachable: Bool)] in
                for song in batch {
                    group.addTask {
                        let answer = await playback.resolveDetailed(song)
                        return (song.id, answer.track, answer.reachable)
                    }
                }
                var answers: [(id: String, track: YouTubeTrack?, reachable: Bool)] = []
                for await answer in group { answers.append(answer) }
                return answers
            }
            for answer in answers { pairs[answer.id] = answer.track }
            let failed = answers.filter { $0.track == nil }
            let silent = failed.filter { $0.reachable }.map { $0.id }
            let unanswered = batch.filter { song in failed.contains { $0.id == song.id && !$0.reachable } }
            queue.removeAll { song in failed.contains { $0.id == song.id } }
            later += unanswered
            silence = unanswered.count == batch.count ? silence + 1 : 0
            guard !silent.isEmpty else { continue }
            update(id) { playlist in
                playlist.silent = (playlist.silent ?? []) + silent
                playlist.unsaved?.removeAll(where: silent.contains)
            }
        }
        update(id) { $0.unsaved = [] }
        save()
        if isContinued { saved.repeated = 0 }
        announce(saved, of: id)
    }

    private func put(_ songs: [(song: AppleSong, track: YouTubeTrack)], into target: UUID, of id: UUID, saved: inout Saved) {
        let manager = PlaylistManager.shared
        var tracks = songs.map { AppleSongPlayback.shared.playlistTrack(for: $0.song, playedBy: $0.track) }
        func inPlaylist() -> [PlaylistTrack] { manager.playlists.first { $0.id == target }?.tracks ?? [] }
        let before = inPlaylist()
        if current(id)?.target != nil {
            // Эта песня там уже есть, пусть и другой записью
            func key(_ track: PlaylistTrack) -> String {
                AssistantPlaylist.Request(title: track.display.title, artist: track.display.artist).key
            }
            let known = Set(before.map(key))
            tracks.removeAll { known.contains(key($0)) }
        }
        if target == PlaylistManager.favoritesUUID {
            tracks.forEach(manager.addFavorite)
        } else {
            manager.addTracks(tracks, to: target)
        }
        let added = inPlaylist().count - before.count
        saved.added += added
        saved.repeated += songs.count - added
        let ids = Set(songs.map { $0.song.id })
        update(id) { $0.unsaved?.removeAll(where: ids.contains) }
    }

    private func announce(_ saved: Saved, of id: UUID) {
        guard let playlist = current(id) else { return }
        var text: String
        if playlist.target != nil {
            text = "В «\(playlist.name)» " + (saved.added > 0 ? "добавлено: \(Formatters.tracks(saved.added))" : "ничего не добавлено")
        } else {
            let count = PlaylistManager.shared.playlists.first { $0.id == playlist.savedPlaylistID }?.tracks.count ?? saved.added
            text = "«\(playlist.name)»: \(Formatters.tracks(count)) в медиатеке"
        }
        if saved.repeated > 0 { text += playlist.target == nil ? ", повторов: \(saved.repeated)" : ", уже были: \(saved.repeated)" }
        let silent = playlist.silent?.count ?? 0
        if silent > 0 { text += ", нет на YouTube: \(silent)" }
        AppRouter.shared.showToast(text, icon: silent == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
    }

    // MARK: Чат на диске

    /// Карточка плейлиста меняется по нескольку раз в секунду, а чат записываем не чаще раза в секунду
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            saveScheduled = false
            save()
        }
    }

    private func save() {
        let recent = Array(messages.suffix(120))
        UserDefaults.standard.set(recent.contains { $0.playlist?.isInProgress == true }, forKey: Self.unfinishedKey)
        // Чат с большими плейлистами — мегабайты: на главном потоке запись была бы заметна
        disk.async {
            if let data = try? JSONEncoder().encode(recent) {
                try? data.write(to: Self.fileURL, options: .atomic)
            }
        }
    }
}
