import Foundation

/// Скачивание файла Range-запросами по 1 МБ.
/// googlevideo отдаёт ссылки только кусками: запрос всего файла режется по скорости или
/// получает HTTP 403, а запросы по 1 МБ проходят (проверено смоук-тестом).
/// Первый кусок идёт один — по нему видно, жива ли ссылка и какого размера файл; остальные — по несколько сразу.
enum RangedDownloader {
    static let chunkSize: Int64 = 1_048_576
    /// Сколько кусков одного файла качается одновременно
    static let parallelChunks = 3

    private enum Piece {
        case part(Data, total: Int64?)
        /// Сервер проигнорировал Range и отдал файл целиком
        case whole(Data)
        /// Запрошено за концом файла (416)
        case end
        case failed
    }

    /// Скачивает `url` в `destination`. Возвращает `false` при ошибке или отмене задачи.
    static func download(
        from url: URL,
        to destination: URL,
        progress: ((Double) -> Void)? = nil
    ) async -> Bool {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: destination)
        guard fileManager.createFile(atPath: destination.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: destination) else {
            return false
        }
        defer { try? handle.close() }

        var offset: Int64 = 0
        var knownTotal: Int64?
        switch await piece(of: url, from: 0, length: chunkSize) {
        case .whole(let data):
            guard !data.isEmpty, (try? handle.write(contentsOf: data)) != nil else { return false }
            progress?(1)
            return true
        case .part(let data, let total):
            guard (try? handle.write(contentsOf: data)) != nil else { return false }
            offset = Int64(data.count)
            knownTotal = total
        case .end, .failed:
            return false
        }

        guard let total = knownTotal, total > 0 else {
            // Размер сервер не назвал — по очереди, до неполного куска
            var last = offset
            while last == chunkSize {
                switch await piece(of: url, from: offset, length: chunkSize) {
                case .part(let data, _):
                    guard (try? handle.write(contentsOf: data)) != nil else { return false }
                    last = Int64(data.count)
                    offset += last
                case .end:
                    last = 0
                case .whole, .failed:
                    return false
                }
            }
            return offset > 0
        }

        var written = offset
        progress?(min(Double(written) / Double(total), 1))
        return await withTaskGroup(of: (start: Int64, data: Data?).self) { group in
            var next = offset
            var running = 0
            while written < total {
                while running < parallelChunks, next < total {
                    let start = next
                    let length = min(chunkSize, total - start)
                    next += length
                    running += 1
                    group.addTask { (start, await fullPiece(of: url, from: start, length: length)) }
                }
                guard let result = await group.next() else { return false }
                running -= 1
                // Куски приходят вразнобой — каждый ложится на своё место в файле
                guard !Task.isCancelled, let data = result.data,
                      (try? handle.seek(toOffset: UInt64(result.start))) != nil,
                      (try? handle.write(contentsOf: data)) != nil else {
                    group.cancelAll()
                    return false
                }
                written += Int64(data.count)
                progress?(min(Double(written) / Double(total), 1))
            }
            return written == total
        }
    }

    /// Кусок ровно в `length` байт: если сервер отдал меньше, добирает остаток
    private static func fullPiece(of url: URL, from start: Int64, length: Int64) async -> Data? {
        var collected = Data()
        while Int64(collected.count) < length {
            let received = Int64(collected.count)
            guard case .part(let data, _) = await piece(of: url, from: start + received, length: length - received),
                  Int64(data.count) <= length - received else { return nil }
            collected.append(data)
        }
        return collected
    }

    /// Один Range-запрос с повторами: 3 попытки при отказе сервера, 5 — при обрывах связи
    private static func piece(of url: URL, from offset: Int64, length: Int64) async -> Piece {
        var failedAttempts = 0
        while !Task.isCancelled {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            request.setValue("bytes=\(offset)-\(offset + length - 1)", forHTTPHeaderField: "Range")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { return .failed }
                if http.statusCode == 200 && offset == 0 { return .whole(data) }
                if http.statusCode == 416 && offset > 0 { return .end }
                if http.statusCode == 206, !data.isEmpty {
                    return .part(data, total: parseTotalLength(http.value(forHTTPHeaderField: "Content-Range")))
                }
                print("RangedDownloader: HTTP \(http.statusCode) на смещении \(offset)")
                failedAttempts += 1
                if failedAttempts >= 3 { return .failed }
                try? await Task.sleep(nanoseconds: UInt64(failedAttempts) * 700_000_000)
            } catch {
                if Task.isCancelled { return .failed }
                print("RangedDownloader: ошибка сети на смещении \(offset): \(error.localizedDescription)")
                failedAttempts += 1
                // Долгие загрузки переживают короткие обрывы связи: до 5 повторов с нарастающей паузой
                if failedAttempts >= 5 { return .failed }
                try? await Task.sleep(nanoseconds: UInt64(failedAttempts) * 1_000_000_000)
            }
        }
        return .failed
    }

    /// «bytes 0-1048575/3433041» → 3433041
    static func parseTotalLength(_ header: String?) -> Int64? {
        guard let header = header, let slash = header.lastIndex(of: "/") else { return nil }
        let value = header[header.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        return Int64(value)
    }
}
