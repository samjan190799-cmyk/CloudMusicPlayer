import Foundation

/// Куда в приложении ведёт нажатие на виджет или на карточку Shazam
enum AppLink: String {
    /// Экран Shazam: что найдено
    case shazam
    /// Экран Shazam, и он сразу слушает
    case listen
    case player
    case search

    private static let scheme = "cloudplayer"

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    init?(_ url: URL) {
        guard url.scheme == Self.scheme, let place = url.host, let link = AppLink(rawValue: place) else { return nil }
        self = link
    }
}
