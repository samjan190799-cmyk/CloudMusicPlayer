import Foundation
import Network

/// Локальный HTTP-сервер на 127.0.0.1 для воспроизведения больших потоков YouTube.
///
/// AVPlayer просит у сервера файл целиком (`Range: bytes=0-`), а googlevideo режет или обрывает
/// ответ на такие большие запросы (примерно после 10 МБ — это около 10 минут звука). Поэтому длинные
/// треки — подкасты, миксы, аудиокниги — переставали играть. Прокси отдаёт плееру обычный HTTP
/// с поддержкой Range, а сам забирает данные у googlevideo короткими кусками по 1 МБ.
final class StreamProxy {
    static let shared = StreamProxy()

    /// Размер одного запроса к googlevideo
    static let upstreamChunk: Int64 = 1_048_576
    /// Первый кусок ответа — маленький (~8 с звука при 128 кбит/с): звук пошёл почти сразу,
    /// дальше куски растут до 1 МБ, пока песня уже играет (так же после перемотки)
    static let startChunk: Int64 = 131_072

    struct Source {
        let url: URL
        let contentType: String
        let length: Int64
    }

    private let queue = DispatchQueue(label: "com.samvel.cloudmusicplayer.streamproxy")

    // Всё ниже изменяется только на `queue`
    private var listener: NWListener?
    private var port: NWEndpoint.Port?
    /// Порт, на котором сервер работал: после «сна» приложения поднимаемся на нём же,
    /// чтобы ссылки уже открытых треков (127.0.0.1:порт/…) продолжали работать
    private var lastPort: NWEndpoint.Port?
    private var isStarting = false
    private var waiters: [CheckedContinuation<NWEndpoint.Port?, Never>] = []
    private var sources: [String: Source] = [:]
    private var tokenOrder: [String] = []
    private var connections: [ObjectIdentifier: ProxyConnection] = [:]

    private init() {}

    // MARK: - Публичный интерфейс

    /// Адрес на 127.0.0.1, по которому плеер получит поток.
    /// Возвращает nil, если прокси не запустился или googlevideo не отдаёт размер файла (ссылка мертва).
    func localURL(for remote: URL) async -> URL? {
        guard let source = await Self.resolveSource(for: remote) else { return nil }
        guard let port = await ensureRunning() else { return nil }

        let token = UUID().uuidString
        queue.sync {
            sources[token] = source
            tokenOrder.append(token)
            // Старые ссылки не нужны: держим только последние несколько потоков
            while tokenOrder.count > 24 {
                sources.removeValue(forKey: tokenOrder.removeFirst())
            }
        }
        let ext = source.contentType.hasPrefix("video") ? "mp4" : "m4a"
        return URL(string: "http://127.0.0.1:\(port.rawValue)/s/\(token).\(ext)")
    }

    /// Сколько соединений плеера с прокси открыто сейчас (самопроверка следит, что они не копятся)
    var openConnectionCount: Int {
        queue.sync { connections.count }
    }

    // MARK: - Размер и тип файла

    private static func resolveSource(for remote: URL) async -> Source? {
        let query = URLComponents(url: remote, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let mime = query.first(where: { $0.name == "mime" })?.value ?? "audio/mp4"
        // Размер — из параметра clen ссылки (точный размер файла): без лишнего запроса перед стартом.
        // Нет clen — спрашиваем сервер (заодно проверяем, что ссылка жива)
        if let clen = query.first(where: { $0.name == "clen" })?.value.flatMap({ Int64($0) }), clen > 0 {
            return Source(url: remote, contentType: mime, length: clen)
        }
        guard let length = await probeLength(of: remote), length > 0 else { return nil }
        return Source(url: remote, contentType: mime, length: length)
    }

    static func probeLength(of url: URL) async -> Int64? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        guard let result = try? await upstream.data(for: request),
              let http = result.1 as? HTTPURLResponse,
              http.statusCode == 206 else {
            return nil
        }
        return RangedDownloader.parseTotalLength(http.value(forHTTPHeaderField: "Content-Range"))
    }

    // MARK: - Запрос к googlevideo

    fileprivate static let upstream: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// Один кусок файла (до 3 попыток). nil — ссылка перестала работать.
    fileprivate static func fetchChunk(from url: URL, offset: Int64, length: Int64) async -> Data? {
        for attempt in 0..<3 {
            if Task.isCancelled { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
            if let result = try? await upstream.data(for: request),
               let http = result.1 as? HTTPURLResponse,
               http.statusCode == 206,
               !result.0.isEmpty {
                return result.0
            }
            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
        }
        return nil
    }

    // MARK: - Запуск сервера

    /// Проверить, что сервер жив, и поднять заново, если iOS закрыла сокет, пока приложение «спало»
    /// (пауза с выключенным экраном). Вызывать при возобновлении и при возвращении в приложение
    func wake() {
        Task { _ = await ensureRunning() }
    }

    private func ensureRunning() async -> NWEndpoint.Port? {
        await withCheckedContinuation { continuation in
            queue.async {
                if let port = self.port, let listener = self.listener {
                    if case .ready = listener.state {
                        continuation.resume(returning: port)
                        return
                    }
                    // Сокет умер (приложение усыпляли) — перезапускаем
                    if !self.isStarting {
                        print("StreamProxy: сервер не отвечает после паузы — поднимаем заново на порту \(port)")
                        listener.stateUpdateHandler = nil
                        listener.cancel()
                        self.listener = nil
                        self.port = nil
                    }
                }
                self.waiters.append(continuation)
                if !self.isStarting {
                    self.startListener()
                }
            }
        }
    }

    /// Вызывается на `queue`
    private func startListener() {
        isStarting = true

        // Только интерфейс loopback: сервер недоступен ни из сети, ни из других устройств
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true

        // Сначала прежний порт (открытые треки ссылаются на него), занят — любой свободный
        let candidate = lastPort.flatMap { try? NWListener(using: parameters, on: $0) }
        guard let listener = candidate ?? (try? NWListener(using: parameters)) else {
            finishStart(port: nil)
            return
        }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.finishStart(port: listener.port)
            case .failed, .cancelled:
                self.listenerStopped(listener)
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    /// Вызывается на `queue`
    private func finishStart(port: NWEndpoint.Port?) {
        isStarting = false
        self.port = port
        if let port = port { lastPort = port }
        if port == nil {
            listener?.cancel()
            listener = nil
        }
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(returning: port) }
    }

    /// Вызывается на `queue`
    private func listenerStopped(_ stopped: NWListener) {
        guard listener === stopped else { return }
        listener = nil
        port = nil
        if isStarting {
            finishStart(port: nil)
        }
    }

    /// Вызывается на `queue`
    private func accept(_ connection: NWConnection) {
        let handler = ProxyConnection(
            connection: connection,
            queue: queue,
            lookup: { [weak self] token in self?.sources[token] },
            onClose: { [weak self] id in self?.connections.removeValue(forKey: id) }
        )
        connections[ObjectIdentifier(handler)] = handler
        handler.start()
    }
}

// MARK: - Одно соединение с плеером

private final class ProxyConnection {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let lookup: (String) -> StreamProxy.Source?
    private let onClose: (ObjectIdentifier) -> Void

    // Изменяется только на `queue`
    private var buffer = Data()
    private var closed = false
    private var serving: Task<Void, Never>?

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        lookup: @escaping (String) -> StreamProxy.Source?,
        onClose: @escaping (ObjectIdentifier) -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.lookup = lookup
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.close()
            default:
                break
            }
        }
        connection.start(queue: queue)
        readRequest()
    }

    private func close() {
        guard !closed else { return }
        closed = true
        serving?.cancel()
        connection.cancel()
        onClose(ObjectIdentifier(self))
    }

    // MARK: Чтение запроса

    /// Вызывается на `queue`
    private func readRequest() {
        if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
            let head = buffer.subdata(in: buffer.startIndex..<end.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
            handle(head: head)
            return
        }
        guard buffer.count < 64 * 1024 else {
            close()
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.closed else { return }
            if let data = data, !data.isEmpty {
                self.buffer.append(data)
            }
            if error != nil || (isComplete && (data?.isEmpty ?? true)) {
                self.close()
                return
            }
            self.readRequest()
        }
    }

    private enum RequestedRange {
        case whole
        case bytes(Int64, Int64)
        case unsatisfiable
    }

    /// Вызывается на `queue`
    private func handle(head: Data) {
        guard let text = String(data: head, encoding: .utf8) else {
            close()
            return
        }
        let lines = text.components(separatedBy: "\r\n")
        let requestLine = (lines.first ?? "").split(separator: " ")
        guard requestLine.count >= 2 else {
            respondEmpty(status: "400 Bad Request", keepAlive: false)
            return
        }
        let method = String(requestLine[0])
        let path = String(requestLine[1])

        var rangeHeader: String? = nil
        for line in lines.dropFirst() where line.lowercased().hasPrefix("range:") {
            rangeHeader = String(line.dropFirst("range:".count)).trimmingCharacters(in: .whitespaces)
        }

        guard (method == "GET" || method == "HEAD"), path.hasPrefix("/s/") else {
            respondEmpty(status: "404 Not Found", keepAlive: false)
            return
        }
        let token = String(path.dropFirst(3).split(separator: ".").first ?? "")
        guard let source = lookup(token) else {
            respondEmpty(status: "404 Not Found", keepAlive: false)
            return
        }

        let range = Self.parseRange(rangeHeader, total: source.length)
        let isHead = method == "HEAD"

        serving = Task { [weak self] in
            guard let self = self else { return }
            let keepAlive = await self.serve(source: source, range: range, isHead: isHead)
            self.queue.async {
                if keepAlive && !self.closed {
                    self.readRequest()
                } else {
                    self.close()
                }
            }
        }
    }

    private static func parseRange(_ header: String?, total: Int64) -> RequestedRange {
        guard var value = header?.lowercased(), value.hasPrefix("bytes=") else { return .whole }
        value.removeFirst("bytes=".count)
        let firstSpec = value.split(separator: ",").first.map(String.init) ?? value
        let pieces = firstSpec
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard pieces.count == 2 else { return .whole }

        if pieces[0].isEmpty {
            // «последние N байт»
            guard let suffix = Int64(pieces[1]), suffix > 0 else { return .unsatisfiable }
            return .bytes(max(total - suffix, 0), total - 1)
        }
        guard let start = Int64(pieces[0]) else { return .whole }
        if start >= total { return .unsatisfiable }
        let requestedEnd = pieces[1].isEmpty ? total - 1 : (Int64(pieces[1]) ?? total - 1)
        let end = min(requestedEnd, total - 1)
        guard end >= start else { return .unsatisfiable }
        return .bytes(start, end)
    }

    // MARK: Ответ

    /// Вызывается на `queue`
    private func respondEmpty(status: String, keepAlive: Bool) {
        let head = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { [weak self] _ in
            self?.queue.async { self?.close() }
        })
    }

    private func send(_ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }

    /// Возвращает true, если соединение можно использовать для следующего запроса
    private func serve(source: StreamProxy.Source, range: RequestedRange, isHead: Bool) async -> Bool {
        let total = source.length
        let status: String
        let start: Int64
        let end: Int64
        var extraHeaders = ""

        switch range {
        case .unsatisfiable:
            let head = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: keep-alive\r\n\r\n"
            return await send(Data(head.utf8))
        case .whole:
            status = "200 OK"
            start = 0
            end = total - 1
        case .bytes(let rangeStart, let rangeEnd):
            status = "206 Partial Content"
            start = rangeStart
            end = rangeEnd
            extraHeaders = "Content-Range: bytes \(rangeStart)-\(rangeEnd)/\(total)\r\n"
        }

        let length = end - start + 1
        let head = "HTTP/1.1 \(status)\r\n"
            + "Content-Type: \(source.contentType)\r\n"
            + "Content-Length: \(length)\r\n"
            + "Accept-Ranges: bytes\r\n"
            + extraHeaders
            + "Connection: keep-alive\r\n\r\n"
        guard await send(Data(head.utf8)) else { return false }
        if isHead { return true }

        // Тело отдаём кусками по 1 МБ; следующий кусок запрашиваем, пока уходит предыдущий.
        // Если плеер перестал читать (буфер полон), send ждёт — запросы к googlevideo сами притормаживают.
        var offset = start
        // Первый кусок маленький — плееру хватает, чтобы сразу начать; потом 256 КБ, 512 КБ, 1 МБ
        var chunk = StreamProxy.startChunk
        var pending: Task<Data?, Never>? = Self.fetchTask(source.url, offset: offset, end: end, size: chunk)
        defer { pending?.cancel() }

        while offset <= end {
            if Task.isCancelled { return false }
            guard let task = pending, var data = await task.value, !data.isEmpty else { return false }

            let remaining = end - offset + 1
            if Int64(data.count) > remaining {
                data = data.prefix(Int(remaining))
            }
            let nextOffset = offset + Int64(data.count)
            chunk = min(chunk * 2, StreamProxy.upstreamChunk)
            pending = nextOffset <= end ? Self.fetchTask(source.url, offset: nextOffset, end: end, size: chunk) : nil

            guard await send(data) else { return false }
            offset = nextOffset
        }
        return true
    }

    private static func fetchTask(_ url: URL, offset: Int64, end: Int64, size: Int64 = StreamProxy.upstreamChunk) -> Task<Data?, Never> {
        let length = min(size, end - offset + 1)
        return Task { await StreamProxy.fetchChunk(from: url, offset: offset, length: length) }
    }
}
