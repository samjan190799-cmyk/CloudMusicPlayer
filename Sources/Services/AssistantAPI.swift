import Foundation

/// Запросы к моделям: Gemini, ChatGPT и Claude, ключ — пользователя (Настройки → ИИ)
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
        } catch where (error as? APIError)?.isTransient ?? ((error as? URLError)?.code == .networkConnectionLost) {
            // Связь обрывается и тогда, когда приложение надолго свернули посреди ответа
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            return try await attempt()
        }
    }

    /// `memory` — та часть указаний, что меняется от вопроса к вопросу; она идёт после `system`
    static func complete(provider: AIProvider, apiKey: String, system: String, memory: String = "",
                         history: [(role: String, text: String)], timeout: TimeInterval = 90) async throws -> String {
        let whole = memory.isEmpty ? system : system + "\n\n" + memory
        switch provider {
        case .claude:
            return try await withRetry {
                try await claude(apiKey: apiKey, system: system, memory: memory, history: history, timeout: timeout)
            }
        case .chatgpt:
            return try await withRetry { try await openAI(apiKey: apiKey, system: whole, history: history, timeout: timeout) }
        case .gemini:
            // Основная модель (с повтором), при перегрузке или если её нет — запасные
            var lastError: Error = APIError(message: "нет ответа")
            for model in [AIProvider.geminiModel] + AIProvider.geminiFallbackModels {
                do {
                    return try await withRetry {
                        try await gemini(apiKey: apiKey, model: model, system: whole, history: history, timeout: timeout)
                    }
                } catch let error as APIError where error.isTransient || error.isModelMissing {
                    lastError = error
                    continue
                }
            }
            throw lastError
        }
    }

    private static func claude(apiKey: String, system: String, memory: String, history: [(role: String, text: String)],
                               timeout: TimeInterval) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        // Начало запроса (правила и песни пользователя) Claude помнит пять минут и второй раз берёт за него вдесятеро меньше
        let remembered = ["type": "ephemeral"]
        var instructions: [[String: Any]] = [["type": "text", "text": system, "cache_control": remembered]]
        if !memory.isEmpty { instructions.append(["type": "text", "text": memory]) }
        let body: [String: Any] = [
            "model": AIProvider.claudeModel,
            // Сюда входят и размышления модели: при 3000 длинный плейлист обрывался на середине
            "max_tokens": 16000,
            "output_config": ["effort": "medium"],
            "cache_control": remembered,
            "system": instructions,
            "messages": history.map { ["role": $0.role, "content": $0.text] }
        ]
        let json = try await send(request, body: body)
        if json["stop_reason"] as? String == "refusal" {
            throw APIError(message: "модель отказалась отвечать на эту просьбу — попробуйте сказать иначе")
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw APIError(message: errorText(json) ?? "пустой ответ") }
        return text
    }

    private static func openAI(apiKey: String, system: String, history: [(role: String, text: String)],
                               timeout: TimeInterval) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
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

    private static func gemini(apiKey: String, model: String, system: String, history: [(role: String, text: String)],
                               timeout: TimeInterval) async throws -> String {
        var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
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
