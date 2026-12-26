import ActivityKit
import Foundation

/// Карточка Shazam в Dynamic Island и на экране блокировки («живая активность» iOS). Запускает и обновляет её
/// приложение (`ShazamCard`), рисует расширение (`ShazamCardWidget`).
/// Всё, что здесь передаётся, — вместе с обложкой не больше 4 КБ: таков предел iOS
@available(iOS 17.0, *)
struct ShazamActivityAttributes: ActivityAttributes {
    var accent = SharedAccent()

    struct ContentState: Codable, Hashable {
        enum Stage: String, Codable {
            case listening
            case found
            case notFound
            /// Микрофона iOS не дала, но следующему нажатию, скорее всего, даст
            case again
            /// В фоне слушать не вышло: дальше — в приложении
            case trouble
        }

        var stage: Stage
        /// Когда начали слушать и когда перестанем: кольцо между этими мгновениями iOS двигает сама
        var startedAt = Date()
        var endsAt = Date()
        /// Найденная песня: по этому номеру приложение узнаёт её, когда нажмут кнопку
        var recordID: String? = nil
        var title = ""
        var artist = ""
        var isFavorite = false
        /// Нажали «Слушать», звук ещё ищется
        var isStarting = false
        /// Короткое сообщение вместо второй строки
        var note: String? = nil
        /// Обложка готова: лежит в общей памяти, а если её нет — прямо здесь, но мелкая
        var hasCover = false
        var cover: Data? = nil
    }
}
