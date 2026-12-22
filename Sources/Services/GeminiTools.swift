import Foundation
import UIKit

// MARK: - Проверка ключа Gemini

/// «Проверить ключ» в Настройках → ИИ: какие модели доступны ключу, отвечает ли модель ассистента,
/// есть ли модели для картинок (дорисовка обложек)
enum GeminiKeyCheck {
    struct Item: Identifiable {
        enum State { case ok, warning, failed }
        let id = UUID()
        let state: State
        let text: String
    }

    static func run(apiKey rawKey: String) async -> [Item] {
        let apiKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { return [Item(state: .failed, text: "Ключ не вставлен")] }

        // 1. Список моделей ключа
        var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models")!
        components.queryItems = [URLQueryItem(name: "key", value: apiKey), URLQueryItem(name: "pageSize", value: "1000")]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        guard let answer = try? await URLSession.shared.data(for: request) else {
            return [Item(state: .failed, text: "Нет связи с Google — проверьте интернет")]
        }
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status) else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "ошибка \(status)"
            return [Item(state: .failed, text: "Ключ не подошёл: \(message)")]
        }
        let models = (json["models"] as? [[String: Any]] ?? []).compactMap { model -> String? in
            guard let name = model["name"] as? String else { return nil }
            return name.replacingOccurrences(of: "models/", with: "")
        }
        var items = [Item(state: .ok, text: "Ключ рабочий — доступно моделей: \(models.count)")]

        // 2. Модель ассистента: первая доступная из цепочки, и короткий пробный вопрос
        let chain = [AIProvider.geminiModel] + AIProvider.geminiFallbackModels
        if let chat = chain.first(where: { models.contains($0) }) ?? chain.first {
            let mark = chat == AIProvider.geminiModel ? "" : " (основной \(AIProvider.geminiModel) у ключа нет — запасная)"
            do {
                _ = try await AssistantAPI.complete(provider: .gemini, apiKey: apiKey,
                                                    system: "Отвечай одним словом.",
                                                    history: [("user", "Скажи «ок»")])
                items.append(Item(state: .ok, text: "Ассистент отвечает: \(chat)\(mark)"))
            } catch let error as AssistantAPI.APIError where error.isTransient {
                items.append(Item(state: .warning, text: "Модель ассистента сейчас перегружена — попробуйте позже"))
            } catch {
                items.append(Item(state: .failed, text: "Ассистент не ответил: \(error.localizedDescription)"))
            }
        }

        // 3. Модели для картинок
        let imageModels = AIProvider.geminiImageModels.filter { models.contains($0) }
        if let best = imageModels.first {
            items.append(Item(state: .ok, text: "Картинки: есть \(best). Дорисовка работает только на платном тарифе Gemini"))
        } else {
            let other = models.filter { $0.contains("image") || $0.contains("banana") }
            if let any = other.first {
                items.append(Item(state: .warning, text: "Картинки: из известных моделей нет, но есть \(any)"))
            } else {
                items.append(Item(state: .failed, text: "Моделей для картинок у ключа нет — дорисовка обложек не заработает"))
            }
        }
        let lastStatus = await MainActor.run { CoverExtender.shared.lastStatus }
        if let last = lastStatus {
            items.append(Item(state: .warning, text: "Последняя дорисовка: \(last)"))
        }
        return items
    }
}

// MARK: - Дорисовка обложек

/// Дорисовка обложки ИИ до вертикального формата 9:16 (обложка во весь экран): Gemini продолжает картинку
/// вверх и вниз, а сама обложка накладывается поверх нетронутой. Каждая обложка — один раз, результат хранится
/// в `Documents/ExtendedCovers`. Платно (ключ пользователя, платный тариф Gemini)
@MainActor
final class CoverExtender: ObservableObject {
    static let shared = CoverExtender()
    static let settingKey = "aiCoverExtend"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    /// Дорисованные обложки в памяти: ключ → картинка 9:16
    @Published private(set) var images: [String: UIImage] = [:]
    /// Ключ обложки, которая сейчас дорисовывается
    @Published private(set) var working: String? = nil
    /// Последняя ошибка — для «Проверить ключ»
    @Published private(set) var lastStatus: String? = nil

    /// Не повторять неудачные обложки и не тратить запросы без платного тарифа
    private var failedAt: [String: Date] = [:]
    private var blockedUntil: Date? = nil
    private var task: Task<Void, Never>? = nil

    nonisolated private static let canvas = CGSize(width: 720, height: 1280)

    private static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExtendedCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Ключ: обложка + где на экране стоит квадрат (доля ширины), чтобы дорисовка совпала с раскладкой
    static func key(cacheID: String, coverTop: CGFloat) -> String {
        "\(fnv(cacheID))-\(Int((coverTop * 100).rounded()))"
    }

    /// Готовая дорисовка (без обращения к диску — экран читает только это)
    func image(for key: String) -> UIImage? {
        images[key]
    }

    /// Подготовить дорисовку: взять с диска, а если её ещё нет — дорисовать (одна за раз; новая песня
    /// отменяет прежнюю). Вызывать не из `body`, а из `.task`
    func prepare(key: String, cover: UIImage, coverTop: CGFloat) {
        guard images[key] == nil else { return }
        let url = Self.folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: url), let saved = UIImage(data: data) {
            images[key] = saved
            return
        }
        guard Self.isEnabled, working != key else { return }
        let apiKey = (UserDefaults.standard.string(forKey: "geminiApiKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { return }
        if let until = blockedUntil, until > Date() { return }
        if let failed = failedAt[key], Date().timeIntervalSince(failed) < 24 * 3600 { return }

        task?.cancel()
        working = key
        task = Task { [weak self] in
            let result = await Self.extend(cover: cover, coverTop: coverTop, apiKey: apiKey)
            guard !Task.isCancelled else { return }
            self?.finish(key: key, result: result)
        }
    }

    private func finish(key: String, result: Result<UIImage, ExtendError>) {
        if working == key { working = nil }
        switch result {
        case .success(let image):
            if let data = image.jpegData(compressionQuality: 0.88) {
                try? data.write(to: Self.folder.appendingPathComponent(key + ".jpg"), options: .atomic)
            }
            images[key] = image
            lastStatus = nil
        case .failure(.needsPaidPlan(let message)):
            blockedUntil = Date().addingTimeInterval(24 * 3600)
            lastStatus = "нужен платный тариф Gemini (\(message))"
        case .failure(.other(let message)):
            failedAt[key] = Date()
            lastStatus = message
        }
    }

    // MARK: Запрос к Gemini

    enum ExtendError: Error {
        case needsPaidPlan(String)
        case other(String)
    }

    nonisolated private static func extend(cover: UIImage, coverTop: CGFloat, apiKey: String) async -> Result<UIImage, ExtendError> {
        let canvasImage = composeCanvas(cover: cover, coverTop: coverTop, fill: UIColor(white: 0.5, alpha: 1))
        guard let jpeg = canvasImage.jpegData(compressionQuality: 0.85) else { return .failure(.other("не удалось подготовить обложку")) }
        let prompt = """
        This is a square music album cover placed on a tall 9:16 canvas. The flat gray areas above and below it are empty. \
        Outpaint them: naturally continue the scene, background, lighting and texture of the cover so the whole canvas \
        looks like one seamless full-screen picture. Do not change the cover itself, do not add any text, letters, logos, \
        frames, borders or new people.
        """
        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": prompt],
                    ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]
                ]
            ]],
            "generationConfig": [
                "responseModalities": ["IMAGE"],
                "imageConfig": ["aspectRatio": "9:16"]
            ]
        ]
        var lastError = "нет ответа"
        for model in AIProvider.geminiImageModels {
            var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
            components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            var request = URLRequest(url: components.url!)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)

            guard let answer = try? await URLSession.shared.data(for: request) else {
                return .failure(.other("нет связи с Google"))
            }
            let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any]) ?? [:]
            if !(200..<300).contains(status) {
                let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "ошибка \(status)"
                let lowered = message.lowercased()
                if status == 404 || lowered.contains("not found") || lowered.contains("not supported") {
                    lastError = "модели \(model) нет"
                    continue
                }
                if lowered.contains("billing") || lowered.contains("free tier") || lowered.contains("limit: 0")
                    || lowered.contains("paid") || (status == 429 && lowered.contains("quota")) {
                    return .failure(.needsPaidPlan(message))
                }
                if status == 429 || status >= 500 {
                    lastError = "\(model) перегружена"
                    continue
                }
                return .failure(.other(message))
            }
            guard let generated = firstImage(in: json) else {
                lastError = "\(model) не вернула картинку"
                continue
            }
            return .success(composite(generated: generated, cover: cover, coverTop: coverTop))
        }
        return .failure(.other(lastError))
    }

    nonisolated private static func firstImage(in json: [String: Any]) -> UIImage? {
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        for candidate in candidates {
            let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            for part in parts {
                let inline = (part["inlineData"] as? [String: Any]) ?? (part["inline_data"] as? [String: Any])
                if let base64 = inline?["data"] as? String, let data = Data(base64Encoded: base64), let image = UIImage(data: data) {
                    return image
                }
            }
        }
        return nil
    }

    // MARK: Холст

    /// Квадрат обложки во всю ширину холста 9:16, сверху на `coverTop` (доля ширины)
    nonisolated private static func coverRect(coverTop: CGFloat) -> CGRect {
        CGRect(x: 0, y: coverTop * canvas.width, width: canvas.width, height: canvas.width)
    }

    nonisolated private static func composeCanvas(cover: UIImage, coverTop: CGFloat, fill: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            fill.setFill()
            context.fill(CGRect(origin: .zero, size: canvas))
            cover.draw(in: coverRect(coverTop: coverTop))
        }
    }

    /// Дорисованный холст + сама обложка поверх (с мягкими краями сверху и снизу) — оригинал не меняется
    nonisolated private static func composite(generated: UIImage, cover: UIImage, coverTop: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rect = coverRect(coverTop: coverTop)
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            generated.draw(in: CGRect(origin: .zero, size: canvas))
            let cg = context.cgContext
            cg.saveGState()
            if let mask = featherMask(height: Int(rect.height)) {
                cg.clip(to: rect, mask: mask)
            }
            cover.draw(in: rect)
            cg.restoreGState()
        }
    }

    /// Маска 1×h: по 5% сверху и снизу плавно в ноль (симметричная — переворот координат не важен)
    nonisolated private static func featherMask(height: Int) -> CGImage? {
        guard height > 0, let context = CGContext(
            data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        let fade = max(1, Int(Double(height) * 0.05))
        for row in 0..<height {
            let edge = min(row, height - 1 - row)
            let value = min(1, Double(edge) / Double(fade))
            context.setFillColor(gray: CGFloat(value), alpha: 1)
            context.fill(CGRect(x: 0, y: row, width: 1, height: 1))
        }
        return context.makeImage()
    }

    private static func fnv(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}
