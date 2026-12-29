import Foundation
import JavaScriptCore

/// Быстрые ссылки на звук YouTube.
///
/// YouTubeKit на КАЖДУЮ песню заново скачивает страницу видео, программу плеера (~2,5 МБ JavaScript) и разбирает
/// её мериой — чтобы расшифровать подпись ссылки. Сама программа плеера одна на всех (меняется раз в несколько
/// дней), поэтому здесь она разбирается один раз и запоминается — в памяти и на диске; на каждую следующую
/// песню остаётся один запрос к YouTube и расшифровка за единицы миллисекунд. Решение подписи («n» и «sig») —
/// те же скрипты, что использует сам YouTubeKit (Meriyah + astring + yt-ejs-helper, из его же bundle).
///
/// Не нашли, не вышло разобрать, истекло время ожидания рекламы — молча возвращаем nil: вызывающий код
/// (YouTubeService) переходит к прежнему пути через YouTubeKit, он и так всегда был запасным.
actor YouTubeLinks {
    static let shared = YouTubeLinks()

    // MARK: - Здоровье пути (для очереди предзагрузки — можно не экономить, если путь быстрый)

    private static let healthLock = NSLock()
    private static var _isHealthy = false
    /// Последний раз ссылка через запомненную программу удалась — очередь предзагрузки может быть смелее
    static var isHealthySync: Bool { healthLock.withLock { _isHealthy } }
    private static func setHealthy(_ value: Bool) { healthLock.withLock { _isHealthy = value } }

    // MARK: - Запомненная программа

    private struct Loaded {
        let playerURL: URL
        let signatureTimestamp: Int
        let visitorData: String
        let preparedAt: Date
        let context: JSContext
    }

    private var loaded: Loaded?
    private var loadTask: Task<Loaded, Error>?
    /// Разные видео не сыграли за последние полчаса — похоже, программа плеера сменилась, разобранная уже не подходит
    private var recentFailures: [(videoId: String, date: Date)] = []
    /// Ссылки, выданные этим путём (последние), и когда выданы
    private var issuedLinks: [(url: URL, date: Date)] = []
    /// Подготовка не удалась — до этого времени не пробуем снова, песни сразу идут прежним путём
    private var retryAfter = Date.distantPast
    /// Клиенту visionOS отдали только начало файла — до этого времени его больше не спрашиваем
    private var visionRetryAfter = Date.distantPast
    /// Можно ли спрашивать ссылку раньше, чем кончится объявленная реклама (см. `waitUntilOpen`)
    private var asksBeforeAdEnds = true

    /// Рекламу длиннее этой не ждём, с: песню, которая столько молчит, уже переключат
    private static let longestAd: TimeInterval = 20

    /// Через сколько программу стоит свериться заново (не из-за провала, а планово)
    private static let staleAfter: TimeInterval = 12 * 3600

    private init() {}

    /// Подготовить программу заранее (вызывать в фоне при запуске приложения) — чтобы первая песня не ждала
    func warmUp() async {
        _ = try? await ensureLoaded()
    }

    /// Песня по ссылке не сыграла. Виновата программа плеера, только если YouTube отвечает 403 на свежую ссылку:
    /// обрыв интернета — не повод её забывать, а ссылка, выданная давно, закрывается и сама — например, сменилась сеть.
    /// Повторилось на трёх разных песнях — программа устарела
    func reportFailure(for videoId: String, link: URL) async {
        // Нет в списке — ссылку выдал прежний путь
        guard let issued = issuedLinks.last(where: { $0.url == link }), Date().timeIntervalSince(issued.date) < 300,
              await Self.status(of: link) == 403 else { return }
        recentFailures.removeAll { Date().timeIntervalSince($0.date) > 1800 }
        recentFailures.append((videoId, Date()))
        if Set(recentFailures.map { $0.videoId }).count >= 3 {
            print("YouTubeLinks: ⚠️ программа плеера перестала подходить — забываем её")
            forget()
        }
    }

    /// Нехватка памяти: разобранная программа занимает десятки мегабайт. С диска она вернётся за доли секунды
    func releaseMemory() {
        loaded = nil
    }

    private func forget() {
        loaded = nil
        loadTask = nil
        recentFailures.removeAll()
        Self.setHealthy(false)
        try? FileManager.default.removeItem(at: Self.cacheFileURL)
    }

    private func ensureLoaded() async throws -> Loaded {
        if let loaded {
            if Date().timeIntervalSince(loaded.preparedAt) > Self.staleAfter, loadTask == nil, Date() >= retryAfter {
                // Не ждём обновления — текущая программа ещё может работать, просто готовим свежую на будущее.
                // Не сразу: при запуске приложения сеть нужнее экранам и первой песне
                loadTask = Task.detached(priority: .utility) {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                    return try await Self.prepareFresh()
                }
                let refresh = loadTask
                Task { [weak self] in
                    let fresh = try? await refresh?.value
                    await self?.adopt(fresh)
                }
            }
            return loaded
        }
        if let loadTask { return try await loadTask.value }
        guard Date() >= retryAfter else { throw PrepareError.paused }
        let task = Task.detached(priority: .userInitiated) { () async throws -> Loaded in
            if let cached = Self.readDiskCache(), let context = try? Self.makeSolverContext(prepared: cached.preparedCode) {
                return Loaded(playerURL: cached.playerURL, signatureTimestamp: cached.signatureTimestamp,
                              visitorData: cached.visitorData, preparedAt: cached.preparedAt, context: context)
            }
            return try await Self.prepareFresh()
        }
        loadTask = task
        defer { loadTask = nil }
        do {
            let result = try await task.value
            loaded = result
            return result
        } catch {
            // Без программы звука почти наверняка не будет: долго не ждём
            retryAfter = Date().addingTimeInterval(60)
            throw error
        }
    }

    /// Программа плеера ещё разбирается: на старом iPhone это дольше, чем ждёт песня
    var isPreparing: Bool { loaded == nil && loadTask != nil }

    private func adopt(_ fresh: Loaded?) {
        loadTask = nil
        guard let fresh else {
            // Не обновилось — остаёмся на прежней программе и не пробуем заново на каждой песне
            retryAfter = Date().addingTimeInterval(600)
            return
        }
        loaded = fresh
        recentFailures.removeAll()
    }

    // MARK: - Публичный вход

    /// Ссылка на звук за один короткий запрос (а не полная расшифровка с нуля). `nil` — попробуйте прежний путь.
    /// `timeout` — срок на ответ YouTube; у рекламы перед песней он свой (`longestAd`)
    func audioURL(for videoId: String, timeout: TimeInterval) async -> URL? {
        let started = Date()
        // Вторая попытка — только если ссылка осталась закрытой и после рекламы, а ждут ещё недолго
        for _ in 0..<2 where Date().timeIntervalSince(started) < 12 {
            guard let found = await answer(for: videoId, timeout: timeout) else {
                Self.setHealthy(false)
                return nil
            }
            let wait = found.availableAt.timeIntervalSinceNow
            guard wait <= Self.longestAd else { return nil } // реклама слишком длинная — пусть решает YouTubeKit
            if wait > 1 { print("YouTubeLinks: перед \(videoId) реклама \(Int(wait.rounded())) с — ждём") }
            if await Self.waitUntilOpen(found.url, until: found.availableAt, asksEarly: asksBeforeAdEnds) {
                Self.setHealthy(true)
                issuedLinks.append((found.url, Date()))
                if issuedLinks.count > 200 { issuedLinks.removeFirst(issuedLinks.count - 200) }
                return found.url
            }
            guard !Task.isCancelled else { return nil }
            // Возможно, ссылку закрыли насовсем за вопросы раньше срока: дальше ждём молча
            asksBeforeAdEnds = false
        }
        return nil
    }

    private func answer(for videoId: String, timeout: TimeInterval) async -> Answer? {
        await withCheckedContinuation { continuation in
            let first = FirstAnswer(continuation)
            Task { first.finish(await self.resolve(videoId: videoId)) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                first.finish(nil)
            }
        }
    }

    /// Отвечает один раз — тому, кто успел первым (группа задач ждала бы и опоздавшего)
    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Answer?, Never>?
        init(_ continuation: CheckedContinuation<Answer?, Never>) { self.continuation = continuation }
        func finish(_ answer: Answer?) {
            let waiting: CheckedContinuation<Answer?, Never>? = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(returning: answer)
        }
    }

    private func resolve(videoId: String) async -> Answer? {
        do {
            let program = try await ensureLoaded()
            return await bestAnswer(videoId: videoId, program: program)
        } catch {
            print("YouTubeLinks: \(error)")
            return nil
        }
    }

    // MARK: - Запрос к YouTube и выбор звуковой дорожки

    private struct Answer {
        let url: URL
        /// Когда кончится реклама, назначенная перед песней: до этого ссылка закрыта
        let availableAt: Date
    }

    /// Клиенту телевизора файл отдают целиком, но временами назначают рекламу: одна и та же песня то с ней, то без неё.
    /// У visionOS рекламы нет, зато YouTube отдаёт ему только первый мегабайт, а плеер просит файл целиком и получает отказ.
    /// Раньше выбирали того, кто готов раньше, — и как только появлялась реклама, песня не включалась. Поэтому visionOS
    /// годится, только если файл отдают до конца; иначе ждём, пока кончится реклама
    private func bestAnswer(videoId: String, program: Loaded) async -> Answer? {
        let tv = await Self.requestPlayer(videoId: videoId, client: .tvSamsung, program: program)
        if let tv, tv.availableAt.timeIntervalSinceNow <= 1.5 { return tv }
        guard Date() >= visionRetryAfter,
              let vision = await Self.requestPlayer(videoId: videoId, client: .visionOS, program: program) else { return tv }
        let isWhole = await Self.servesWholeFile(vision.url)
        if isWhole == true { return vision }
        if isWhole == false { visionRetryAfter = Date().addingTimeInterval(1800) }
        return tv
    }

    // MARK: - Открыта ли ссылка

    /// Код ответа на запрос двух байт файла начиная с `offset`; nil — сервер не ответил
    private static func status(of url: URL, from offset: Int64 = 0) async -> Int? {
        var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        probe.setValue("bytes=\(offset)-\(offset + 1)", forHTTPHeaderField: "Range")
        guard let answer = try? await URLSession.shared.data(for: probe) else { return nil }
        return (answer.1 as? HTTPURLResponse)?.statusCode
    }

    /// Отдают ли по ссылке файл до конца, а не только его начало: спрашиваем последние байты. nil — сервер не ответил
    static func servesWholeFile(_ url: URL) async -> Bool? {
        let length = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "clen" })?.value.flatMap({ Int64($0) })
        // Размер неизвестен — спрашиваем за первым мегабайтом; 416 значит, что файл короче
        guard let code = await status(of: url, from: length.map { max($0 - 2, 0) } ?? 1_572_864) else { return nil }
        return [200, 206, 416].contains(code)
    }

    /// Дождаться конца рекламы (`end`): до него ссылка отвечает 403. Это не обходится, а честно пережидается — открывает
    /// ссылку сам YouTube. Обычно раньше объявленного (реклама 6 с — открыто через 3–4 с), поэтому со второй половины
    /// срока спрашиваем, открыта ли. false — закрыта и после срока
    static func waitUntilOpen(_ url: URL, until end: Date, asksEarly: Bool) async -> Bool {
        func pause(_ seconds: TimeInterval) async {
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
        }
        let wait = end.timeIntervalSinceNow
        guard wait > 0 else { return true }
        await pause(asksEarly ? wait / 2 : wait)
        // Наши часы и часы YouTube могут расходиться: после срока спрашиваем ещё трижды
        var triesLeft = 3
        while !Task.isCancelled {
            let code = await status(of: url)
            if let code, code != 403 { return true }
            if Date() >= end {
                // Сервер молчит — пусть пробует плеер: у него свои сроки и повторы
                if code == nil { return true }
                triesLeft -= 1
                if triesLeft == 0 { return false }
            }
            await pause(0.6)
        }
        return false
    }

    private struct PlayerClient {
        let name: String
        let id: Int
        let version: String
        let userAgent: String
        let extraContext: [String: String]

        static let tvSamsung = PlayerClient(
            name: "TVHTML5", id: 7, version: "5.20260707",
            userAgent: "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1",
            extraContext: ["deviceMake": "Samsung", "deviceModel": "UKS9800", "osName": "Tizen", "osVersion": "2.4.0"]
        )
        static let visionOS = PlayerClient(
            name: "VISIONOS", id: 101, version: "1.02",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            extraContext: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471"]
        )
    }

    private struct PlayerResponse: Decodable {
        let playabilityStatus: Playability?
        let streamingData: StreamingData?
        let videoDetails: VideoDetails?
        let adSlots: [AdSlot]?
        let adPlacements: [AdPlacement]?

        struct Playability: Decodable {
            let status: String?
            let reason: String?
            let desktopLegacyAgeGateReason: Mark?
        }
        /// Поле есть, а что в нём — неважно
        struct Mark: Decodable { init(from decoder: Decoder) {} }
        struct VideoDetails: Decodable { let videoId: String? }

        struct StreamingData: Decodable {
            let formats: [Format]?
            let adaptiveFormats: [Format]?

            struct Format: Decodable {
                let itag: Int
                let url: String?
                let signatureCipher: String?
                let mimeType: String?
                let bitrate: Int?
                let drmFamilies: [String]?
                let audioTrack: AudioTrack?
                struct AudioTrack: Decodable { let displayName: String? }
            }
        }

        struct AdSlot: Decodable {
            let adSlotRenderer: AdSlotRenderer?
            struct AdSlotRenderer: Decodable {
                let adSlotMetadata: Metadata?
                let fulfillmentContent: FulfillmentContent?
                struct Metadata: Decodable { let triggerEvent: String? }
                struct FulfillmentContent: Decodable {
                    let fulfilledLayout: Layout?
                }
            }
        }
        struct AdPlacement: Decodable {
            let adPlacementRenderer: PlacementRenderer?
            struct PlacementRenderer: Decodable {
                let config: Config?
                let renderer: ContentRenderer?
                struct Config: Decodable {
                    let adPlacementConfig: PlacementConfig?
                    struct PlacementConfig: Decodable { let kind: String? }
                }
                struct ContentRenderer: Decodable {
                    let instreamVideoAdRenderer: VideoAd?
                    let linearAdSequenceRenderer: LinearSequence?
                    struct LinearSequence: Decodable {
                        let linearAds: [ContentRenderer]?
                    }
                    var videoAds: [VideoAd] {
                        [instreamVideoAdRenderer].compactMap { $0 }
                            + (linearAdSequenceRenderer?.linearAds?.compactMap(\.instreamVideoAdRenderer) ?? [])
                    }
                }
            }
        }
        /// Общий тип рекламного ролика — та же раскладка, что в clientResponse веба (adSlots) и ТВ (adPlacements)
        struct Layout: Decodable {
            let playerBytesAdLayoutRenderer: LayoutRenderer?
            struct LayoutRenderer: Decodable {
                let renderingContent: RenderingContent?
                struct RenderingContent: Decodable {
                    let instreamVideoAdRenderer: VideoAd?
                    let playerBytesSequentialLayoutRenderer: SequentialLayout?
                    struct SequentialLayout: Decodable {
                        let sequentialLayouts: [Layout]?
                    }
                    var videoAds: [VideoAd] {
                        let sequential = playerBytesSequentialLayoutRenderer?.sequentialLayouts?
                            .flatMap { $0.playerBytesAdLayoutRenderer?.renderingContent?.videoAds ?? [] } ?? []
                        return (instreamVideoAdRenderer.map { [$0] } ?? []) + sequential
                    }
                }
            }
        }
        struct VideoAd: Decodable {
            let skipOffsetMilliseconds: Int?
            let playerVars: String?
            var waitDuration: TimeInterval {
                if let skipOffsetMilliseconds { return TimeInterval(skipOffsetMilliseconds) / 1000 }
                let lengthSeconds = playerVars
                    .flatMap { URLComponents(string: "?\($0)")?.queryItems }?
                    .first { $0.name == "length_seconds" }?
                    .value
                return lengthSeconds.flatMap(TimeInterval.init) ?? 0
            }
        }

        /// Ссылку до рекламы не открыть (403) — это не обходится, а честно пережидается
        var prerollWaitDuration: TimeInterval {
            let slotAds = (adSlots ?? [])
                .filter { $0.adSlotRenderer?.adSlotMetadata?.triggerEvent == "SLOT_TRIGGER_EVENT_BEFORE_CONTENT" }
                .flatMap { $0.adSlotRenderer?.fulfillmentContent?.fulfilledLayout?.playerBytesAdLayoutRenderer?.renderingContent?.videoAds ?? [] }
            let placementAds = (adPlacements ?? [])
                .filter { $0.adPlacementRenderer?.config?.adPlacementConfig?.kind == "AD_PLACEMENT_KIND_START" }
                .flatMap { $0.adPlacementRenderer?.renderer?.videoAds ?? [] }
            return (slotAds + placementAds).map(\.waitDuration).reduce(0, +)
        }
    }

    private static func requestPlayer(videoId: String, client: PlayerClient, program: Loaded) async -> Answer? {
        guard let requestURL = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return nil }
        var context: [String: Any] = ["clientName": client.name, "clientVersion": client.version]
        context.merge(client.extraContext) { current, _ in current }
        let body: [String: Any] = [
            "context": ["client": context],
            "videoId": videoId,
            "playbackContext": ["contentPlaybackContext": [
                "html5Preference": "HTML5_PREF_WANTS",
                "signatureTimestamp": program.signatureTimestamp
            ]],
            "contentCheckOk": true,
            "racyCheckOk": true
        ]
        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en", forHTTPHeaderField: "accept-language")
        if !program.visitorData.isEmpty { request.setValue(program.visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(String(client.id), forHTTPHeaderField: "X-YouTube-Client-Name")
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = bodyData

        guard let result = try? await URLSession.shared.data(for: request) else { return nil }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else {
            YouTubeService.shared.noteRefusal("HTTP \(status)", for: videoId)
            return nil
        }
        guard let response = try? JSONDecoder().decode(PlayerResponse.self, from: result.0) else { return nil }
        let playability = response.playabilityStatus
        if let reason = SoundRefusal.reason(status: playability?.status, text: playability?.reason,
                                            hasAgeGate: playability?.desktopLegacyAgeGateReason != nil) {
            YouTubeService.shared.noteRefusal(reason, for: videoId)
            return nil
        }
        guard response.videoDetails?.videoId == nil || response.videoDetails?.videoId == videoId else { return nil }

        let wait = response.prerollWaitDuration
        let adaptive = (response.streamingData?.adaptiveFormats ?? [])
            .filter { ($0.mimeType ?? "").hasPrefix("audio/mp4") && ($0.drmFamilies ?? []).isEmpty }
            .filter { format in
                guard let track = format.audioTrack?.displayName else { return true }
                return track.lowercased().hasSuffix("original")
            }
        let combined = (response.streamingData?.formats ?? [])
            .filter { ($0.mimeType ?? "").hasPrefix("video/mp4") && ($0.drmFamilies ?? []).isEmpty }
        guard let best = adaptive.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) })
                ?? combined.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }) else { return nil }

        guard let finalURL = await Self.resolvedURL(for: best, context: program.context) else { return nil }
        return Answer(url: finalURL, availableAt: Date().addingTimeInterval(wait))
    }

    // MARK: - Подпись ссылки

    private static func resolvedURL(for format: PlayerResponse.StreamingData.Format, context: JSContext) async -> URL? {
        if let directURL = format.url {
            guard var components = URLComponents(string: directURL) else { return nil }
            guard applyN(&components, context: context) else { return nil }
            return components.url
        }
        guard let cipher = format.signatureCipher else { return nil }
        let parts = parseQuery(cipher)
        guard let rawURL = parts["url"], let signatureValue = parts["s"], var components = URLComponents(string: rawURL) else { return nil }
        guard applyN(&components, context: context) else { return nil }
        guard let solvedSig = solve(context: context, n: nil, sig: signatureValue).sig, !solvedSig.isEmpty else { return nil }
        let paramName = parts["sp"] ?? "signature"
        var items = components.percentEncodedQueryItems ?? []
        items.append(URLQueryItem(name: paramName, value: percentEncode(solvedSig)))
        components.percentEncodedQueryItems = items
        return components.url
    }

    /// Расшифровывает и подставляет «n» (без него googlevideo режет скорость или отвечает 403)
    private static func applyN(_ components: inout URLComponents, context: JSContext) -> Bool {
        guard var items = components.percentEncodedQueryItems,
              let index = items.firstIndex(where: { $0.name == "n" }) else { return true } // нет «n» — уже готово
        guard let encoded = items[index].value, let decoded = encoded.removingPercentEncoding else { return false }
        guard let solved = solve(context: context, n: decoded, sig: nil).n, !solved.isEmpty, solved != decoded else { return false }
        items[index] = URLQueryItem(name: "n", value: percentEncode(solved))
        components.percentEncodedQueryItems = items
        return true
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
    private static func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    private static func parseQuery(_ query: String) -> [String: String] {
        guard let components = URLComponents(string: "?\(query)") else { return [:] }
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] { result[item.name] = item.value }
        return result
    }

    private struct Solved { let n: String?; let sig: String? }
    /// Вход и вызов — одно целое: без замка две песни сразу получили бы подписи друг друга
    private static let solveLock = NSLock()

    /// Вызов уже загруженного в контекст решателя — считанные миллисекунды, а не разбор всей программы
    private static func solve(context: JSContext, n: String?, sig: String?) -> Solved {
        var input: [String: String] = [:]
        if let n { input["n"] = n }
        if let sig { input["sig"] = sig }
        guard let data = try? JSONSerialization.data(withJSONObject: input), let json = String(data: data, encoding: .utf8) else {
            return Solved(n: nil, sig: nil)
        }
        solveLock.lock()
        defer { solveLock.unlock() }
        context.setObject(json, forKeyedSubscript: "__ytIn" as NSString)
        let js = """
        (function(){
          const i = JSON.parse(__ytIn);
          const o = {};
          try { if (i.n !== undefined) o.n = __ytSolver.n(i.n); } catch (e) {}
          try { if (i.sig !== undefined) o.sig = __ytSolver.sig(i.sig); } catch (e) {}
          return JSON.stringify(o);
        })()
        """
        guard let resultString = context.evaluateScript(js)?.toString(),
              let resultData = resultString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: resultData) as? [String: String] else {
            return Solved(n: nil, sig: nil)
        }
        return Solved(n: object["n"], sig: object["sig"])
    }

    // MARK: - Подготовка программы плеера (редко — раз в несколько дней)

    enum PrepareError: LocalizedError {
        case playerURL, javascript, resourceMissing(String), preprocessing, paused

        var errorDescription: String? {
            switch self {
            case .playerURL: return "не нашли адрес программы плеера"
            case .javascript: return "программа плеера не скачалась"
            case .resourceMissing(let name): return "нет файла \(name) из YouTubeKit"
            case .preprocessing: return "не удалось разобрать программу плеера"
            case .paused: return "подготовка недавно не удалась, пока прежний путь"
            }
        }
    }

    private static func prepareFresh() async throws -> Loaded {
        // Подойдёт любое видео — нужны только адрес программы плеера и идентификатор посетителя
        let html = await page("https://www.youtube.com/watch?v=jNQXAC9IVRw&bpctr=9999999999&has_verified=1") ?? ""
        let visitorData = firstMatch(#""VISITOR_DATA":"([^"]+)""#, in: html) ?? ""
        var path = firstMatch(#""PLAYER_JS_URL"\s*:\s*"(/s/player/[\w./-]+\.js)"#, in: html)
            ?? firstMatch(#"(/s/player/[A-Za-z0-9_]+/[\w./-]+/(?:base|tv-player-[\w-]+)\.js)"#, in: html)
        if path == nil { path = await widgetPath() }
        guard let rawPath = path,
              let playerId = firstMatch(#"/s/player/([A-Za-z0-9_]+)/"#, in: rawPath),
              let suffixRange = rawPath.range(of: "/s/player/\(playerId)") else {
            throw PrepareError.playerURL
        }
        let suffix = String(rawPath[suffixRange.upperBound...])
        let variant = playerVariant(playerId: playerId, path: suffix, html: html)
        guard let jsURL = URL(string: "https://www.youtube.com/s/player/\(playerId)\(variant)") else { throw PrepareError.playerURL }

        let (jsData, _) = try await URLSession.shared.data(from: jsURL)
        guard let js = String(data: jsData, encoding: .utf8) else { throw PrepareError.javascript }
        // Номер версии программы: без него YouTube выдаст ссылки под другую программу, и подписи не подойдут
        guard let timestamp = firstMatch(#"(?:signatureTimestamp|sts)\s*:\s*([0-9]{5,8})"#, in: js).flatMap({ Int($0) }) else {
            throw PrepareError.preprocessing
        }

        let prepared = try await runOnWideStack { try preprocess(js: js) }
        guard let context = try? makeSolverContext(prepared: prepared) else { throw PrepareError.preprocessing }

        let result = Loaded(playerURL: jsURL, signatureTimestamp: timestamp,
                            visitorData: visitorData, preparedAt: Date(), context: context)
        writeDiskCache(result, preparedCode: prepared)
        return result
    }

    private static func page(_ address: String) async -> String? {
        guard let url = URL(string: address) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en", forHTTPHeaderField: "accept-language")
        request.httpShouldHandleCookies = false
        guard let answer = try? await URLSession.shared.data(for: request) else { return nil }
        return String(data: answer.0, encoding: .utf8)
    }

    /// Вместо страницы видео пришла другая (в Европе YouTube сначала спрашивает о cookie) — адрес программы есть
    /// и в скрипте для сайтов, которые встраивают плеер
    static func widgetPath() async -> String? {
        guard let script = await page("https://www.youtube.com/iframe_api"),
              let playerId = firstMatch(#"/s\\?/player\\?/([A-Za-z0-9_]+)\\?/"#, in: script) else { return nil }
        return "/s/player/\(playerId)/player_ias.vflset/en_US/base.js"
    }

    /// Совместимый вариант программы плеера для этого STS (порядок YouTubeKit: `tv-player-ias` почти всегда подходит)
    private static func playerVariant(playerId: String, path: String, html: String) -> String {
        let tv = "/tv-player-ias.vflset/tv-player-ias.js"
        let tcl = playerId == "75013312" ? "/tv-player-ias-tcl.vflset/tv-player-ias-tcl.js" : "/player_ias_tcl.vflset/en_US/base.js"
        if let stsText = firstMatch(#""STS"\s*:\s*"?([0-9]+)"?\s*[,}]"#, in: html), let sts = Int(stsText), sts != 0 {
            if stsText.count == 5 { return tv }
            if stsText.count == 8 && stsText.hasSuffix("001") { return tcl }
            return path
        }
        if matches(#"[_-]tcl[.-]"#, path) { return tcl }
        return matches(#"^/player_(?:ias|es6|embed|embed_es6)(?:_tcc|_tce)?\.vflset/"#, path) ? tv : path
    }

    // MARK: - JavaScript: разбор программы плеера и сам решатель (те же скрипты, что у YouTubeKit)

    private static func makeBaseContext() throws -> JSContext {
        guard let vm = JSVirtualMachine(), let context = JSContext(virtualMachine: vm) else {
            throw PrepareError.preprocessing
        }
        context.exceptionHandler = { _, exception in
            print("YouTubeLinks: ошибка JS — \(exception?.toString() ?? "?")")
        }
        context.evaluateScript(environmentShims)
        for (name, ext) in [("meriyah", "umd.js"), ("astring", "umd.js")] {
            context.evaluateScript(try resourceText(name, ext))
        }
        context.evaluateScript(requireShim)
        context.evaluateScript(try resourceText("yt_ejs_helper", "js"))
        return context
    }

    /// Минимальное окружение браузера — такое же, как у YouTubeKit
    private static let environmentShims = #"""
            globalThis.XMLHttpRequest = { prototype: {} };
            globalThis.URL = class URL {
                constructor(url) {
                    this.href = url;
                    const match = url.match(/^(https?:)\/\/([^/:]+)(:(\d+))?(\/[^?#]*)?(\?[^#]*)?(#.*)?$/);
                    this.protocol = match ? match[1] : '';
                    this.hostname = match ? match[2] : '';
                    this.port = match && match[4] ? match[4] : '';
                    this.pathname = match && match[5] ? match[5] : '/';
                    this.search = match && match[6] ? match[6] : '';
                    this.hash = match && match[7] ? match[7] : '';
                }
            };
            globalThis.navigator = { userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36' };
            const window = Object.assign(Object.create(null), globalThis);
            window.location = new URL("https://www.youtube.com/watch?v=youtubekit-wins");
            const document = {};
            let self = globalThis;
            if (typeof globalThis.structuredClone !== "function") {
                globalThis.structuredClone = (value) => JSON.parse(JSON.stringify(value));
            }
        """#

    private static let requireShim = #"""
            function require(name) {
                const module = { meriyah: globalThis.meriyah, astring: globalThis.astring }[name];
                if (!module) throw new Error(`Missing library: ${name}`);
                return module;
            }
        """#

    /// Разбор всей программы плеера (~2,5 МБ) — секунды работы, поэтому делается один раз и редко
    private static func preprocess(js: String) throws -> String {
        let context = try makeBaseContext()
        let payload: [String: Any] = ["type": "player", "player": js, "requests": [] as [Any], "output_preprocessed": true]
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: data, encoding: .utf8) else {
            throw PrepareError.preprocessing
        }
        context.setObject(json, forKeyedSubscript: "__ytInput" as NSString)
        guard let resultString = context.evaluateScript("JSON.stringify(jsc.default(JSON.parse(__ytInput)))")?.toString(),
              let resultData = resultString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: resultData) as? [String: Any],
              let prepared = object["preprocessed_player"] as? String, !prepared.isEmpty else {
            throw PrepareError.preprocessing
        }
        return prepared
    }

    /// Готовый решатель: сама программа плеера уже разобрана, здесь её остаётся один раз выполнить
    private static func makeSolverContext(prepared: String) throws -> JSContext {
        guard let vm = JSVirtualMachine(), let context = JSContext(virtualMachine: vm) else {
            throw PrepareError.preprocessing
        }
        context.exceptionHandler = { _, exception in
            print("YouTubeLinks: ошибка JS (решатель) — \(exception?.toString() ?? "?")")
        }
        context.evaluateScript(environmentShims)
        context.setObject(prepared, forKeyedSubscript: "__ytCode" as NSString)
        let bootstrap = "var __ytSolver = { n: null, sig: null }; Function('_result', __ytCode)(__ytSolver);"
        context.evaluateScript(bootstrap)
        guard context.objectForKeyedSubscript("__ytSolver")?.objectForKeyedSubscript("n")?.isObject == true else {
            throw PrepareError.preprocessing
        }
        return context
    }

    private static func resourceText(_ name: String, _ ext: String) throws -> String {
        guard let url = resourceBundle.url(forResource: name, withExtension: ext),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw PrepareError.resourceMissing("\(name).\(ext)")
        }
        return text
    }

    /// Скрипты решателя (Meriyah, astring, yt-ejs-helper) лежат внутри приложения — их привёз YouTubeKit
    private static let resourceBundle: Bundle = {
        if let url = Bundle.main.url(forResource: "YouTubeKit_YouTubeKit", withExtension: "bundle"), let bundle = Bundle(url: url) {
            return bundle
        }
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("YouTubeKit_YouTubeKit.bundle")
        if let bundle = Bundle(url: sibling) { return bundle }
        if let bundle = Bundle.allBundles.first(where: { $0.url(forResource: "yt_ejs_helper", withExtension: "js") != nil }) {
            return bundle
        }
        return .main
    }()

    /// Глубокая рекурсия при разборе большой программы — отдельная нить с просторным стеком, как в самом YouTubeKit
    private static func runOnWideStack<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                do { continuation.resume(returning: try work()) } catch { continuation.resume(throwing: error) }
            }
            thread.stackSize = 8 * 1024 * 1024
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    // MARK: - Регулярные выражения (мелкий помощник — без подключения чужих внутренних типов)

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: - Диск: чтобы не разбирать программу плеера заново при каждом запуске приложения

    private static let cacheFileURL: URL = {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return folder.appendingPathComponent("YouTubeLinksProgram.json")
    }()

    private struct DiskProgram: Codable {
        let playerURL: URL
        let signatureTimestamp: Int
        let visitorData: String
        let preparedAt: Date
        let preparedCode: String
    }

    private static func writeDiskCache(_ loaded: Loaded, preparedCode: String) {
        let program = DiskProgram(playerURL: loaded.playerURL, signatureTimestamp: loaded.signatureTimestamp,
                                  visitorData: loaded.visitorData, preparedAt: loaded.preparedAt, preparedCode: preparedCode)
        guard let data = try? JSONEncoder().encode(program) else { return }
        try? data.write(to: cacheFileURL, options: .atomic)
    }

    private static func readDiskCache() -> DiskProgram? {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let program = try? JSONDecoder().decode(DiskProgram.self, from: data) else { return nil }
        // Старая сохранённая программа всё ещё может быть верной — используем сразу, обновление подтянется в фоне
        guard Date().timeIntervalSince(program.preparedAt) < 14 * 24 * 3600 else { return nil }
        return program
    }
}

/// Почему YouTube не отдал звук. Причина начинается со слова: AGE — отдаёт только после входа, PRIVATE — автор закрыл ролик,
/// LOGIN_REQUIRED — «подтвердите, что вы не бот», HTTP 403 — запрос отклонён, остальное — как ответил сам YouTube
enum SoundRefusal {
    static let advice = "YouTube не отдаёт песни этой сети. Подключите другую сеть или смените сервер VPN"

    /// nil — отказа нет
    static func reason(status: String?, text: String?, hasAgeGate: Bool) -> String? {
        guard status != "OK" else { return nil }
        let text = text ?? ""
        var kind = status ?? "?"
        if kind == "LOGIN_REQUIRED" {
            if hasAgeGate || text.range(of: "your age|age.restricted|inappropriate", options: [.regularExpression, .caseInsensitive]) != nil {
                kind = "AGE"
            } else if text.range(of: "private", options: .caseInsensitive) != nil {
                kind = "PRIVATE"
            }
        }
        return "\(kind): \(text)"
    }

    /// Отказано не песне, а всей сети: следующая песня не поможет
    static func isWholeNetwork(_ reason: String?) -> Bool {
        guard let reason = reason else { return false }
        return ["LOGIN_REQUIRED", "HTTP 403", "HTTP 429"].contains { reason.hasPrefix($0) }
    }
}
