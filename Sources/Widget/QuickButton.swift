import Foundation

/// Быстрые кнопки: Пункт управления, экран блокировки, кнопка действия и приложение «Команды».
/// Те же названия и значки стоят в намерениях (`QuickButtonIntents`) и в `CloudPlayerShortcuts`: сборка читает их прямо
/// из кода, поэтому сослаться оттуда сюда нельзя
enum QuickButton: String, CaseIterable, Identifiable {
    case shazam
    case wave
    case favorites
    case like
    case dislike
    case playPause
    case next
    case link
    case search
    case assistant

    var id: String { rawValue }

    /// По нему iOS узнаёт кнопку, которую человек уже поставил: поменять — значит убрать её у всех
    var kind: String { "com.samvel.cloudmusicplayer.control.\(rawValue)" }

    var title: String {
        switch self {
        case .shazam: return "Узнать песню"
        case .wave: return "Моя волна"
        case .favorites: return "Играть избранное"
        case .like: return "Нравится"
        case .dislike: return "Не нравится"
        case .playPause: return "Играть / Пауза"
        case .next: return "Следующая песня"
        case .link: return "Ссылка из YouTube"
        case .search: return "Поиск музыки"
        case .assistant: return "Ассистент"
        }
    }

    var icon: String {
        switch self {
        case .shazam: return "shazam.logo.fill"
        case .wave: return "water.waves"
        case .favorites: return "shuffle"
        case .like: return "heart.fill"
        case .dislike: return "hand.thumbsdown.fill"
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .link: return "link"
        case .search: return "magnifyingglass"
        case .assistant: return "sparkles"
        }
    }

    var caption: String {
        switch self {
        case .shazam: return "Shazam слушает, что играет рядом, не открывая приложение"
        case .wave: return "Включает волну, а если она играет — ставит на паузу"
        case .favorites: return "Песни с ♥ вперемешку"
        case .like: return "Добавляет играющую песню в избранное"
        case .dislike: return "Играющая песня больше не включится, пойдёт следующая"
        case .playPause: return "Продолжает с места, где остановились"
        case .next: return "Включает следующую песню"
        case .link: return "Открывает ссылку, которую вы скопировали в YouTube"
        case .search: return "Открывает поиск сразу с клавиатурой"
        case .assistant: return "Открывает чат: попросить плейлист или совет"
        }
    }

    /// Работает, не открывая приложение: из Пункта управления, с экрана блокировки, кнопкой действия
    var staysInBackground: Bool {
        switch self {
        case .shazam, .wave, .favorites, .like, .dislike, .playPause, .next: return true
        case .link, .search, .assistant: return false
        }
    }

    /// Подпись, пока кнопка работает: песня из интернета находится не мгновенно
    var progress: String {
        switch self {
        case .shazam: return "Слушаю…"
        case .wave, .favorites, .playPause: return "Включаю…"
        case .like: return "Добавляю…"
        case .dislike: return "Убираю…"
        case .next: return "Переключаю…"
        case .link, .search, .assistant: return "Открываю…"
        }
    }
}
