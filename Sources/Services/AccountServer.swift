import Foundation

/// Запросы к серверу аккаунтов (папка `server` в репозитории)
enum AccountServer {
    /// Проверкам — сервер на своём компьютере: приложение запускают с `-accountServer http://127.0.0.1:8790`
    static let address = UserDefaults.standard.string(forKey: "accountServer") ?? "https://cloudplayer-sync.netlify.app"

    /// Ссылка со страницы сервера, `cloudplayer-link://connect?code=12345678`. Открыть её может любой сайт,
    /// поэтому сама она ничего не подключает: приложение только спрашивает «Подключить это устройство?»
    static func isLink(_ url: URL) -> Bool { url.scheme?.lowercased() == "cloudplayer-link" }

    static func code(in url: URL) -> String? {
        guard isLink(url), url.host == "connect", let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let code = query.first(where: { $0.name == "code" })?.value, isCode(code) else { return nil }
        return code
    }

    /// Код с экрана нового устройства — восемь цифр
    static func isCode(_ text: String) -> Bool { text.count == 8 && text.allSatisfy { ("0"..."9").contains($0) } }

    enum Reply<Answer> {
        case ok(Answer)
        /// `code` — причина для программы («signed_out», «gone»), `problem` — слова для человека
        case refused(code: String, problem: String)

        var problem: String? {
            guard case .refused(_, let problem) = self else { return nil }
            return problem
        }
    }

    struct Nothing: Codable {}

    private struct Refusal: Decodable {
        let error: String
        let message: String
    }

    /// `isLong` — сервер ответит не сразу: он ждёт новостей
    static func ask<Request: Encodable, Answer: Decodable>(_ name: String, _ body: Request, token: String? = nil, isLong: Bool = false,
                                                           as answer: Answer.Type = Answer.self) async -> Reply<Answer> {
        guard let url = URL(string: "\(address)/api/v1/\(name)"), let data = try? JSONEncoder().encode(body) else {
            return .refused(code: "", problem: "Не удалось отправить запрос")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await (isLong ? patient : session).data(for: request)
            return read(name, data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            let code = (error as? URLError)?.code
            let isDateWrong = code == .serverCertificateHasBadDate || code == .serverCertificateNotYetValid
            return .refused(code: "", problem: isDateWrong
                ? "На iPhone неверная дата: с ней сервер не открывается. Поставьте правильные дату и время"
                : "Нет связи с сервером. Проверьте интернет")
        }
    }

    private static func read<Answer: Decodable>(_ name: String, _ data: Data, status: Int) -> Reply<Answer> {
        if (200..<300).contains(status) {
            do {
                return .ok(try JSONDecoder().decode(Answer.self, from: data))
            } catch {
                print("AccountServer: ответ на \(name) не прочитался — \(error)")
                return .refused(code: "", problem: "Сервер ответил непонятно. Обновите приложение")
            }
        }
        if let refusal = try? JSONDecoder().decode(Refusal.self, from: data) { return .refused(code: refusal.error, problem: refusal.message) }
        return .refused(code: "", problem: status == 429 ? "Слишком часто. Подождите минуту" : "Сервер сейчас не отвечает. Попробуйте позже")
    }

    private static let session = makeSession(timeout: 30)
    private static let patient = makeSession(timeout: 45)

    private static func makeSession(timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        return URLSession(configuration: configuration)
    }
}
