import Combine
import Foundation
import Network
import UIKit

/// Что скачано на другом устройстве человека
struct Elsewhere: Identifiable {
    let device: SharedDevice
    let songs: [SharedSong]

    var id: String { device.id }
}

/// Ответ Apple на «Вход с Apple». Подпись проверяет сервер, приложение его только передаёт
struct AppleProof: Equatable {
    let token: String
    /// Apple подписала отпечаток этой строки: с перехваченным ответом без неё не войти
    let nonce: String
}

/// Аккаунт CloudPlayer: ♥, плейлисты и остальное — одни и те же на всех устройствах. Без него и без интернета
/// приложение работает как раньше: всё своё лежит на телефоне, а с сервером оно только сверяется
@MainActor
final class Account: ObservableObject {
    static let shared = Account()

    /// nil — не вошли, пустой — вошли через Apple, а логина нет
    @Published private(set) var login: String?
    /// Можно ли войти в этот аккаунт через Apple. nil — ещё не сверялись
    @Published private(set) var hasApple: Bool?
    @Published private(set) var devices: [SharedDevice] = []
    @Published private(set) var elsewhere: [Elsewhere] = []
    @Published private(set) var isBusy = false
    @Published private(set) var isOnline = true
    /// Когда всё совпало в последний раз
    @Published private(set) var syncedAt: Date?
    /// Почему сейчас не совпадает
    @Published private(set) var problem: String?
    /// Подбираем звук песням с других устройств: сколько готово и сколько всего
    @Published private(set) var search: (done: Int, total: Int)?
    /// Песни с других устройств, которых на YouTube не нашлось
    @Published private(set) var missing: [SharedSong] = []
    /// Сколько в общей медиатеке ♥ и плейлистов
    @Published private(set) var counts = Counts()

    struct Counts: Codable, Equatable {
        var favorites = 0
        var playlists = 0
    }

    var isIn: Bool { login != nil }

    /// Что помним о прошлой сверке
    private struct Memory: Codable {
        /// Метка общей медиатеки, которую этот iPhone уже видел
        var have = ""
        var shown = ShownLibrary()
        var devices: [SharedDevice] = []
        var hasApple: Bool?
        var songs: [String: [SharedSong]] = [:]
        var silent: [SharedSong] = []
        var strangers: [SharedItem] = []
        /// Найденные для них ролики, о которых сервер ещё не знает
        var found: [String: SharedSong] = [:]
        /// Какие песни уже искали и когда
        var tried: [String: Int] = [:]
        /// Разделы, чьи файлы пропали с телефона: ждём, пока их вернёт сервер, а не удаляем эти песни на всех устройствах
        var lost: Set<LibraryPart> = []
        var counts = Counts()
        var at = 0
    }

    private var session: AccountVault.Session?
    private var memory = Memory()
    private var loading: Task<Void, Never>?
    private let files = DispatchQueue(label: "com.samvel.cloudmusicplayer.account", qos: .utility)

    private nonisolated static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("SharedLibrary.json")
    }

    private init() {
        wake()
    }

    /// Прочитать вход и память о прошлой сверке. После перезагрузки телефона связка ключей закрыта до первой разблокировки
    private func wake() {
        guard session == nil, let session = AccountVault.session() else { return }
        self.session = session
        login = session.login
        // У большой медиатеки это мегабайты: не задерживаем открытие приложения
        loading = Task {
            let saved = await Self.inBackground { () -> Memory? in
                let memory = (try? Data(contentsOf: Self.fileURL)).flatMap { try? JSONDecoder().decode(Memory.self, from: $0) }
                if let memory = memory { Self.rememberCovers(memory.shown.favorites.map { $0.item } + memory.shown.playlists.flatMap { $0.item.songs }) }
                return memory
            }
            guard self.session?.token == session.token, var saved = saved else { return }
            let lost = Self.unreadParts.intersection(saved.shown.filledParts).subtracting(saved.lost)
            if !lost.isEmpty {
                print("Account: не прочитались \(lost.map { $0.rawValue }) — вернём с сервера")
                saved.lost.formUnion(lost)
            }
            keep(saved, isNew: !lost.isEmpty)
        }
        follow()
    }

    private static var unreadParts: Set<LibraryPart> {
        let parts: [(LibraryPart, Bool)] = [
            (.playlists, PlaylistManager.shared.isUnread), (.dislikes, Dislikes.shared.isUnread), (.follows, ArtistFollows.shared.isUnread),
            (.albums, SavedAlbumsManager.shared.isUnread), (.notes, MusicMemory.shared.isUnread), (.history, ListeningHistory.shared.isUnread)
        ]
        return Set(parts.filter { $0.1 }.map { $0.0 })
    }

    // MARK: Вход

    /// Возвращают nil, если получилось, иначе — что сказать человеку
    func signIn(login: String, password: String) async -> String? { await enter("signin", login, password) }
    func signUp(login: String, password: String) async -> String? { await enter("signup", login, password) }

    private struct Entrance: Encodable {
        var login: String? = nil
        var password: String? = nil
        var token: String? = nil
        var nonce: String? = nil
        var creates: Bool? = nil
        let device: ThisDevice
    }

    /// Как этот iPhone называется в списке устройств
    private struct ThisDevice: Encodable {
        let name: String
        let kind: String
        let key: String

        @MainActor
        init() {
            let device = UIDevice.current
            name = device.name
            kind = device.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            key = AccountVault.deviceKey()
        }
    }

    private func enter(_ request: String, _ login: String, _ password: String) async -> String? {
        let reply = await AccountServer.ask(request, Entrance(login: login, password: password, device: ThisDevice()), as: AccountVault.Session.self)
        guard case .ok(let session) = reply else { return reply.problem }
        await start(session)
        return nil
    }

    enum AppleEntry: Equatable {
        case done
        /// Через Apple сюда ещё не входили. Аккаунт пока не создан: у человека может быть логин с другого устройства
        case isNew
        case failed(String)
    }

    /// «Вход с Apple». `creates` — человек подтвердил, что аккаунта у него ещё нет
    func enter(with apple: AppleProof, creates: Bool = false) async -> AppleEntry {
        struct Answer: Decodable {
            let isNew: Bool?
            let token: String?
            let login: String?
        }
        let request = Entrance(token: apple.token, nonce: apple.nonce, creates: creates, device: ThisDevice())
        switch await AccountServer.ask("apple", request, as: Answer.self) {
        case .ok(let answer):
            if answer.isNew == true { return .isNew }
            guard let token = answer.token, let login = answer.login else { return .failed("Сервер ответил непонятно. Обновите приложение") }
            await start(.init(token: token, login: login))
            return .done
        case .refused(_, let problem):
            return .failed(problem)
        }
    }

    /// «Вход с Apple» уже нажали, но аккаунт у человека есть — с логином. Войдёт в него — подключим и Apple
    @Published var waitingApple: AppleProof?

    /// Следующий раз в этот аккаунт можно будет войти через Apple
    func add(_ apple: AppleProof) async -> String? { await manage("apple/add", ["token": apple.token, "nonce": apple.nonce]) }

    /// Код, который показывает новое устройство. Секрет остаётся у него: чужой человек, увидев код, сам по нему не войдёт
    struct Code: Decodable, Equatable {
        let code: String
        fileprivate let secret: String
        let seconds: Int

        /// Камера телефона откроет по нему страницу, а она — приложение
        var address: String { "\(AccountServer.address)/connect?code=\(code)" }
    }

    func askCode() async -> AccountServer.Reply<Code> {
        await AccountServer.ask("link/start", Entrance(device: ThisDevice()))
    }

    enum Claim { case waiting, done, gone }

    /// Пустили ли этот iPhone. Спрашиваем, пока код на экране
    func claim(_ code: Code) async -> Claim {
        struct Answer: Decodable {
            let isReady: Bool
            let token: String?
            let login: String?
        }
        switch await AccountServer.ask("link/claim", ["code": code.code, "secret": code.secret], as: Answer.self) {
        case .ok(let answer):
            guard answer.isReady, let token = answer.token, let login = answer.login else { return .waiting }
            await start(.init(token: token, login: login))
            return .done
        case .refused(let reason, _):
            return reason == "gone" ? .gone : .waiting
        }
    }

    /// Устройство, которое просится в аккаунт
    struct Guest: Decodable, Equatable {
        struct Device: Decodable, Equatable {
            let name: String
            let kind: String
        }

        let device: Device
    }

    func look(_ code: String) async -> AccountServer.Reply<Guest> {
        await AccountServer.ask("link/look", ["code": code], token: session?.token)
    }

    func confirm(_ code: String) async -> String? { await manage("link/confirm", ["code": code]) }
    func changePassword(_ password: String) async -> String? { await manage("password", ["password": password]) }
    /// Для вошедших через Apple: с логином и паролем войти можно и там, где iPhone нет под рукой
    func setLogin(_ login: String, password: String) async -> String? { await manage("password", ["login": login, "password": password]) }
    func rename(_ device: SharedDevice, to name: String) async -> String? { await manage("device/rename", ["id": device.id, "name": name]) }
    func remove(_ device: SharedDevice) async -> String? { await manage("device/remove", ["id": device.id]) }

    private func manage(_ request: String, _ body: [String: String]) async -> String? {
        let reply = await AccountServer.ask(request, body, token: session?.token, as: AccountServer.Nothing.self)
        // Список устройств придёт со сверкой
        if reply.problem == nil { syncSoon() }
        return reply.problem
    }

    private func start(_ session: AccountVault.Session) async {
        await inTurn {
            await self.loading?.value
            self.session = session
            AccountVault.keep(session)
            // Прошлый аккаунт этому не указ: всё, что есть на iPhone, добавится к новому
            self.keep(Memory(), isNew: true)
            self.login = session.login
            self.problem = nil
            self.follow()
        }
        if let apple = waitingApple {
            waitingApple = nil
            Task { _ = await add(apple) }
        }
        syncSoon()
    }

    /// `keepsSongs` — оставить ♥, плейлисты и остальное на этом iPhone. nil — вышли, иначе — что сказать человеку
    func signOut(keepsSongs: Bool) async -> String? {
        await inTurn {
            if !keepsSongs {
                // Здесь песен не останется, поэтому сначала всё новое должно дойти до сервера
                if let trouble = await self.exchange() { return "Сначала нужно отправить последние изменения. \(trouble)" }
                guard self.session != nil else { return self.problem }
            }
            // Не дошло до сервера — не страшно: устройство можно отключить с любого другого
            _ = await AccountServer.ask("signout", AccountServer.Nothing(), token: self.session?.token, as: AccountServer.Nothing.self)
            self.forget()
            if !keepsSongs { self.empty() }
            return nil
        }
    }

    func delete() async -> String? {
        await inTurn {
            let reply = await AccountServer.ask("delete", AccountServer.Nothing(), token: self.session?.token, as: AccountServer.Nothing.self)
            if case .refused(let code, let problem) = reply, code != "signed_out" { return problem }
            self.forget()
            return nil
        }
    }

    private func forget() {
        session = nil
        AccountVault.keep(nil)
        subscriptions = []
        network?.cancel()
        network = nil
        planned?.cancel()
        finder?.cancel()
        finder = nil
        hasUnsent = false
        failures = 0
        keep(Memory(), isNew: true)
        (login, problem, search) = (nil, nil, nil)
    }

    /// Песен этого человека на iPhone больше не будет. Свои файлы остаются: их больше нигде нет
    private func empty() {
        PlaylistManager.shared.replace(with: [])
        Dislikes.shared.replace(with: [])
        ArtistFollows.shared.replace(with: [])
        SavedAlbumsManager.shared.replace(with: [])
        MusicMemory.shared.replace(with: [])
        ListeningHistory.shared.replace(with: [])
        TrackActions.cancelAllDownloads()
        for track in DownloadManager.shared.localTracks where track.source == .youtube { DownloadManager.shared.deleteTrack(trackId: track.id) }
    }

    // MARK: Когда сверяться

    private var subscriptions = Set<AnyCancellable>()
    private var network: NWPathMonitor?
    private var planned: Task<Void, Never>?
    private var failures = 0
    /// Списки поменяли, и на сервере этого ещё нет
    private var hasUnsent = false
    /// Сколько раз менялся каждый раздел: пока идёт запрос, человек может поставить ещё один ♥
    private var versions: [LibraryPart: Int] = [:]
    private var isInstalling = false
    private let edited = PassthroughSubject<Void, Never>()

    /// Следит за своими списками и сверяется сам
    private func follow() {
        guard subscriptions.isEmpty else { return }
        func watch<Value: Publisher>(_ list: Value, _ part: LibraryPart?) where Value.Failure == Never {
            list.map { _ in }.dropFirst().sink { [weak self] in self?.changed(part) }.store(in: &subscriptions)
        }
        watch(PlaylistManager.shared.$playlists, .playlists)
        watch(Dislikes.shared.$marks, .dislikes)
        watch(ArtistFollows.shared.$artists, .follows)
        watch(SavedAlbumsManager.shared.$collections, .albums)
        watch(MusicMemory.shared.$facts, .notes)
        watch(ListeningHistory.shared.$entries, .history)
        // На других устройствах очищенная история тоже должна исчезнуть
        ListeningHistory.shared.$entries.dropFirst().filter { $0.isEmpty }.sink { [weak self] _ in self?.changed(nil) }.store(in: &subscriptions)
        watch(DownloadManager.shared.$localTracks, nil)
        // ♥ ставят и по нескольку подряд — отправляем вместе
        edited.debounce(for: .seconds(3), scheduler: DispatchQueue.main).sink { [weak self] in
            Task { await self?.syncIfChanged() }
        }.store(in: &subscriptions)

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let isOnline = path.status == .satisfied
            Task { @MainActor in
                let account = Account.shared
                guard account.isOnline != isOnline else { return }
                account.isOnline = isOnline
                if isOnline { account.syncSoon(after: 1) }
            }
        }
        monitor.start(queue: files)
        network = monitor

        // Свежее с других устройств: пока приложение на экране или играет музыка
        Task { [weak self] in
            while let self = self, self.network === monitor {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                let isHeard = AudioPlayerManager.shared.playbackState == .playing
                if self.network === monitor, self.isOnline, isHeard || UIApplication.shared.applicationState == .active { await self.sync() }
            }
        }
    }

    private func changed(_ part: LibraryPart?) {
        if let part = part { versions[part, default: 0] += 1 }
        guard !isInstalling else { return }
        // Историю отдельно не отправляем: она уйдёт со следующей сверкой. Очищенную — сразу, см. ниже
        guard part != .history else { return }
        hasUnsent = true
        edited.send()
    }

    /// Приложение открыли: свежее с других устройств нужно сразу, но не при каждом возвращении из соседнего
    func opened() {
        wake()
        if Date().timeIntervalSince(syncedAt ?? .distantPast) > 60 { syncSoon(after: 0.5) }
    }

    /// Приложение уходит с экрана: iOS даёт несколько секунд, чтобы отправить то, что ещё не ушло
    func closing() {
        guard session != nil, hasUnsent, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Account") { [weak self] in
            // Время вышло. Не отпустить сразу — iOS закроет приложение
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        Task {
            await syncIfChanged()
            endBackgroundTask()
        }
    }

    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func syncSoon(after seconds: Double = 0) {
        guard session != nil else { return }
        planned?.cancel()
        planned = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            // Отменяется только ожидание, а не начатая сверка
            Task { await sync() }
        }
    }

    private func syncIfChanged() async {
        await loading?.value
        guard session != nil else { return }
        let (own, known) = (OwnLibrary.current(), memory)
        let hasChanges = await Self.inBackground { !Self.changes(own, since: known).changes.isEmpty }
        if hasChanges { await sync() } else { hasUnsent = false }
    }

    // MARK: Сверка с сервером

    private var tail: Task<Void, Never>?

    /// Вход, сверка и выход — строго по очереди
    private func inTurn<Result: Sendable>(_ work: @escaping @MainActor () async -> Result) async -> Result {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        tail = Task { _ = await task.value }
        return await task.value
    }

    /// true — всё совпало
    @discardableResult
    func sync() async -> Bool {
        await inTurn {
            await self.loading?.value
            guard self.session != nil else { return false }
            self.isBusy = true
            let problem = await self.exchange()
            self.isBusy = false
            guard self.session != nil else { return false }
            self.problem = problem
            guard let trouble = problem else {
                self.failures = 0
                self.findSounds()
                self.findStrangers()
                return true
            }
            print("Account: сверка не вышла — \(trouble)")
            // Сами повторяем всё реже: через минуту, две, четыре… Человек может нажать кнопку в любой момент
            self.syncSoon(after: 60 * pow(2, Double(min(self.failures, 4))))
            self.failures += 1
            return false
        }
    }

    /// Свои файлы после запуска перечитываются не сразу, а без них песню с файлом пришлось бы искать на YouTube
    private func filesReady() async {
        for _ in 0..<100 where !OwnLibrary.areFilesReady { try? await Task.sleep(nanoseconds: 200_000_000) }
    }

    private struct Request: Encodable {
        let have: String
        let now: Int
        let wantsAll: Bool
        let changes: SharedChanges
    }

    private struct Answer: Decodable {
        let etag: String
        let login: String
        let hasApple: Bool?
        let devices: [SharedDevice]
        /// nil — ничего нового с прошлого раза
        let library: SharedLibrary?
    }

    private nonisolated static func changes(_ own: OwnLibrary, since known: Memory) -> (shown: ShownLibrary, changes: SharedChanges) {
        var shown = own.shown(dates: Dictionary(known.shown.favorites.map { ($0.key, $0.item.at ?? 0) }, uniquingKeysWith: max))
        shown.songs = own.songs(after: known.shown.songs)
        return (shown, SharedChanges(from: known.shown, to: shown, lost: known.lost, found: Array(known.found.values)))
    }

    /// Отправить, что изменилось здесь, и поставить то, что пришло. nil — всё совпало, иначе — что сказать человеку
    private func exchange() async -> String? {
        await filesReady()
        var wantsAll = false
        for _ in 0..<6 {
            let (own, versions, known) = (OwnLibrary.current(), self.versions, memory)
            hasUnsent = false
            let isAsking = wantsAll || !known.lost.isEmpty || !known.found.isEmpty
            let (sent, reply) = await Self.inBackground { [token = session?.token] () -> (ShownLibrary, AccountServer.Reply<Answer>) in
                let (shown, changes) = Self.changes(own, since: known)
                let request = Request(have: known.have, now: Date().milliseconds, wantsAll: isAsking, changes: changes)
                return (shown, await AccountServer.ask("sync", request, token: token))
            }
            let answer: Answer
            switch reply {
            case .ok(let received):
                answer = received
            case .refused("signed_out", let reason):
                // Отключили с другого устройства. Песни остаются
                forget()
                problem = reason
                return nil
            case .refused("start_over", _):
                // На сервере медиатеки больше нет — отправляем свою целиком
                keep(Memory(devices: known.devices, hasApple: known.hasApple, songs: known.songs), isNew: true)
                continue
            case .refused(_, let reason):
                hasUnsent = true
                return reason
            }
            if answer.login != session?.login {
                session?.login = answer.login
                AccountVault.keep(session)
                login = answer.login
            }
            // Пока шёл запрос, могли найтись ещё ролики
            var next = memory
            for key in known.found.keys { next.found[key] = nil }
            next.devices = answer.devices
            next.hasApple = answer.hasApple
            guard let library = answer.library else {
                next.have = answer.etag
                next.shown = sent
                next.at = Date().milliseconds
                keep(next, isNew: true)
                return nil
            }
            let (arrival, shown, moved) = await Self.inBackground { () -> (Arrival, ShownLibrary, Set<LibraryPart>) in
                Self.rememberCovers(library.favorites + library.playlists.flatMap { $0.songs })
                let arrival = Arrival(library, over: own)
                let moved = LibraryPart.allCases.filter { arrival.library.imprint(of: $0) != own.imprint(of: $0) }
                return (arrival, arrival.library.shown(dates: arrival.dates), Set(moved))
            }
            let busy = Set(LibraryPart.allCases.filter { versions[$0] != self.versions[$0] })
            install(arrival, parts: moved.subtracting(busy))
            next.shown = shown.keeping(busy, from: sent)
            next.lost = known.lost.intersection(busy)
            next.songs = library.songs
            next.counts = Counts(favorites: library.favorites.count, playlists: library.playlists.count)
            next.silent = arrival.silent
            next.strangers = arrival.strangers
            let keys = Set(arrival.silent.map { $0.key })
            next.tried = next.tried.filter { keys.contains($0.key) }
            if busy.isEmpty {
                next.have = answer.etag
                next.at = Date().milliseconds
            }
            keep(next, isNew: true)
            if busy.isEmpty { return nil }
            // Пока шёл запрос, списки поменяли: это уйдёт следующим кругом, и всё придёт ещё раз
            wantsAll = true
        }
        return "Списки всё время меняются. Попробуйте ещё раз"
    }

    private func install(_ arrival: Arrival, parts: Set<LibraryPart>) {
        isInstalling = true
        defer { isInstalling = false }
        let library = arrival.library
        AppleSongPlayback.shared.preset(arrival.pairs)
        if parts.contains(.playlists) { PlaylistManager.shared.replace(with: library.playlists) }
        if parts.contains(.dislikes) { Dislikes.shared.replace(with: library.marks) }
        if parts.contains(.follows) { ArtistFollows.shared.replace(with: library.artists) }
        if parts.contains(.albums) { SavedAlbumsManager.shared.replace(with: library.albums) }
        if parts.contains(.notes) { MusicMemory.shared.replace(with: library.facts) }
        if parts.contains(.history) { ListeningHistory.shared.replace(with: library.history) }
    }

    private func keep(_ next: Memory, isNew: Bool) {
        memory = next
        if devices != next.devices { devices = next.devices }
        if hasApple != next.hasApple { hasApple = next.hasApple }
        if counts != next.counts { counts = next.counts }
        elsewhere = next.devices.compactMap { device in
            guard device.isThis != true, let songs = next.songs[device.id], !songs.isEmpty else { return nil }
            return Elsewhere(device: device, songs: songs)
        }
        syncedAt = next.at > 0 ? Date(milliseconds: next.at) : nil
        missing = next.silent.filter { next.tried[$0.key] != nil && next.found[$0.key] == nil }
        guard isNew else { return }
        let isIn = session != nil
        files.async {
            guard isIn, let data = try? JSONEncoder().encode(next) else {
                try? FileManager.default.removeItem(at: Self.fileURL)
                return
            }
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }

    /// Обложки уже нашли на другом устройстве — здесь их можно не искать
    private nonisolated static func rememberCovers(_ songs: [SharedSong]) {
        for song in songs {
            guard let video = song.video, let cover = song.cover, KnownCovers.template(for: video) == nil else { continue }
            KnownCovers.remember(cover, for: video)
        }
    }

    // MARK: Чего на iPhone не хватает

    private var finder: Task<Void, Never>?
    private var soughtItems = Set<String>()

    /// Песня пришла с Android без звука — его там ещё не искали. Подбираем сами, по две сразу, как при «Скачать всё»,
    /// и рассказываем остальным устройствам
    private func findSounds() {
        guard finder == nil, OwnLibrary.areFilesReady else { return }
        let week = Date().milliseconds - 7 * 24 * 3_600_000
        let songs = memory.silent.filter { song in
            // Без исполнителя нашлось бы что угодно
            (memory.tried[song.key] ?? 0) < week && (song.apple != nil || song.name != nil)
        }
        guard !songs.isEmpty else { return }
        search = (0, songs.count)
        finder = Task {
            var rest = songs[...]
            var silences = 0
            await withTaskGroup(of: (song: SharedSong, track: YouTubeTrack?, reachable: Bool).self) { group in
                func next() {
                    guard !Task.isCancelled, let song = rest.popFirst() else { return }
                    group.addTask {
                        let answer = await AppleSongPlayback.shared.resolveDetailed(song.appleSong)
                        return (song, answer.track, answer.reachable)
                    }
                }
                next()
                next()
                while let (song, track, reachable) = await group.next() {
                    guard !Task.isCancelled else { return }
                    if track == nil && !reachable {
                        // YouTube не отвечает: остальные песни поищем в следующий раз
                        silences += 1
                        if silences > 2 { rest = [] }
                        next()
                        continue
                    }
                    silences = 0
                    memory.tried[song.key] = Date().milliseconds
                    search?.done += 1
                    if let track = track {
                        memory.found[song.key] = SharedSong(title: song.title, artist: song.artist, video: track.id, apple: song.apple,
                                                            seconds: track.duration > 0 ? track.duration : nil)
                        // Найденное показываем, не дожидаясь остального
                        if memory.found.count % 20 == 0 { syncSoon() }
                    }
                    next()
                }
            }
            guard !Task.isCancelled else { return }
            finder = nil
            search = nil
            keep(memory, isNew: true)
            if !memory.found.isEmpty { syncSoon() }
        }
    }

    /// Исполнители и альбомы, которые на Android нашлись в другом каталоге: ищем их в Apple Music по названию
    private func findStrangers() {
        guard AppleCatalog.isAvailable else { return }
        let items = memory.strangers.filter { soughtItems.insert("\($0.kind):\($0.id)").inserted }
        guard !items.isEmpty else { return }
        Task {
            for item in items {
                let artist = item.artist ?? ""
                guard let results = try? await AppleCatalog.search([artist, item.title].filter { !$0.isEmpty }.joined(separator: " "), limit: 10),
                      session != nil else { continue }
                let title = AppleMusicCatalog.normalized(item.title)
                if item.kind == "artist", let match = results.artists.first(where: { AppleMusicCatalog.normalized($0.name) == title }) {
                    adopt(SharedItem(id: match.id, kind: item.kind, title: match.name, cover: match.artworkURL(size: 600)?.absoluteString, at: item.at))
                } else if item.kind == "album", let match = results.albums.first(where: {
                    AppleMusicCatalog.normalized($0.title) == title && Dislikes.artistKey($0.artist) == Dislikes.artistKey(artist)
                }) {
                    adopt(SharedItem(id: match.id, kind: item.kind, title: match.title, artist: match.artist,
                                     cover: match.artworkURL(size: 600)?.absoluteString, year: match.year, at: item.at))
                }
            }
        }
    }

    private func adopt(_ item: SharedItem) {
        let date = Date(milliseconds: item.at ?? 0)
        if item.kind == "artist" {
            let artists = ArtistFollows.shared.artists
            guard !artists.contains(where: { $0.id == item.id }) else { return }
            let artist = FollowedArtist(id: item.id, name: item.title, artworkTemplate: SharedSong.template(item.cover), followedAt: date, latestRelease: nil)
            ArtistFollows.shared.replace(with: artists + [artist])
        } else if let album = SavedCollection(item) {
            let albums = SavedAlbumsManager.shared.collections
            guard !albums.contains(where: { $0.id == album.id }) else { return }
            SavedAlbumsManager.shared.replace(with: (albums + [album]).sorted { $0.savedAt > $1.savedAt })
        }
    }

    private nonisolated static func inBackground<Result: Sendable>(_ work: @escaping @Sendable () async -> Result) async -> Result {
        await Task.detached(priority: .utility, operation: work).value
    }
}
