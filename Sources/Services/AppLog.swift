import Foundation

/// Журнал приложения: последние сообщения о поиске, извлечении звука и воспроизведении.
/// Виден в Настройках → «Журнал воспроизведения», его можно скопировать и прислать разработчику.
final class AppLog {
    static let shared = AppLog()

    private let lock = NSLock()
    private var lines: [String] = []
    private let limit = 600
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private init() {}

    func append(_ line: String) {
        let stamped = formatter.string(from: Date()) + " " + Self.redacted(line)
        lock.withLock {
            lines.append(stamped)
            if lines.count > limit {
                lines.removeFirst(lines.count - limit)
            }
        }
        #if targetEnvironment(simulator)
        Self.keep(stamped)
        #endif
    }

    #if targetEnvironment(simulator)
    /// Проверкам на GitHub нужен журнал и тех запусков, которых никто не видел: процесс закрылся, а файл остался
    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        .map { open($0.appendingPathComponent("app.log").path, O_WRONLY | O_CREAT | O_APPEND, 0o644) } ?? -1

    private static func keep(_ line: String) {
        let bytes = Array("[\(getpid())] \(line)\n".utf8)
        _ = write(file, bytes, bytes.count)
    }
    #endif

    var text: String {
        lock.withLock { lines.joined(separator: "\n") }
    }

    var recent: [String] {
        lock.withLock { Array(lines.suffix(300)) }
    }

    func clear() {
        lock.withLock { lines.removeAll() }
    }

    /// Ссылки на потоки содержат подписи и токены — в журнал пишем только хост и путь
    private static func redacted(_ line: String) -> String {
        guard line.contains("http") else { return line }
        return line.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            guard word.hasPrefix("http"), let url = URL(string: String(word)), let host = url.host else { return String(word) }
            return "\(host)\(url.path)…"
        }.joined(separator: " ")
    }
}

/// Все `print` приложения дополнительно попадают в журнал (функция перекрывает `Swift.print` внутри модуля)
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    let line = items.map { "\($0)" }.joined(separator: separator)
    Swift.print(line, terminator: terminator)
    AppLog.shared.append(line)
}
