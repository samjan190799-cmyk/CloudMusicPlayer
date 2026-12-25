import Foundation

/// Ответ или nil, если за `seconds` его нет. Запрос без срока мог не ответить никогда, и радио молча ждало его вечно.
/// Отменили того, кто ждёт, — nil сразу
func withDeadline<T>(_ seconds: Double, _ work: @escaping () async -> T?) async -> T? {
    let answer = FirstAnswer<T>()
    let task = Task { answer.give(await work()) }
    let timer = Task {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        answer.give(nil)
    }
    defer {
        task.cancel()
        timer.cancel()
    }
    return await withTaskCancellationHandler {
        await withCheckedContinuation { answer.wait($0) }
    } onCancel: {
        answer.give(nil)
    }
}

/// Передаёт только первый ответ: продолжить `continuation` дважды нельзя
private final class FirstAnswer<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?
    private var isGiven = false
    private var value: T?

    func wait(_ continuation: CheckedContinuation<T?, Never>) {
        let isReady = lock.withLock { () -> Bool in
            if !isGiven { self.continuation = continuation }
            return isGiven
        }
        // Ответ пришёл раньше, чем его начали ждать
        if isReady { continuation.resume(returning: value) }
    }

    func give(_ value: T?) {
        let waiting = lock.withLock { () -> CheckedContinuation<T?, Never>? in
            guard !isGiven else { return nil }
            isGiven = true
            self.value = value
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}

/// Ответы сразу на несколько запросов; на какие не ответили — пропущены. Один ответил — остальных ждём ещё столько же
/// и две секунды: YouTube иногда отказывает, причём не сразу (до 10 с), и музыка ждала бы этот отказ
func firstAnswers<Input, Output>(to inputs: [Input], _ request: @escaping (Input) async -> Output?) async -> [Output] {
    let started = Date()
    return await withTaskGroup(of: AnswerEvent<Output>.self) { group in
        for input in inputs {
            group.addTask { .answer(await request(input)) }
        }
        var found: [Output] = []
        var waiting = inputs.count
        for await event in group {
            switch event {
            case .enough:
                group.cancelAll()
            case .answer(let answer):
                waiting -= 1
                if let answer = answer {
                    found.append(answer)
                    if found.count == 1, waiting > 0 {
                        let grace = Date().timeIntervalSince(started) + 2
                        group.addTask {
                            try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
                            return .enough
                        }
                    }
                }
                if waiting == 0 { group.cancelAll() }
            }
        }
        return found
    }
}

private enum AnswerEvent<Output> {
    case answer(Output?)
    /// Остальных больше не ждём
    case enough
}

/// Есть ли связь с YouTube. Значок сети врёт в метро и в Wi‑Fi без интернета, поэтому спрашиваем сам YouTube:
/// любой его ответ — связь есть
enum NetworkCheck {
    static func isYouTubeReachable() async -> Bool {
        guard let url = URL(string: "https://www.youtube.com/generate_204") else { return true }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        return (try? await URLSession.shared.data(for: request)) != nil
    }
}
