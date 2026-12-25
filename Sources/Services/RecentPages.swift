import Foundation

/// Страницы, открытые недавно (альбомы, исполнители, плейлисты): вернулись — страница на месте с первого кадра,
/// а не после загрузки. Полежавшую дольше получаса показываем так же сразу, но следом обновляем
final class RecentPages<Page> {
    private let lock = NSLock()
    private var pages: [String: (page: Page, date: Date)] = [:]
    private let limit = 40

    func page(_ id: String) -> Page? {
        lock.withLock { pages[id]?.page }
    }

    /// Обновлять ещё рано
    func isFresh(_ id: String) -> Bool {
        guard let date = lock.withLock({ pages[id]?.date }) else { return false }
        return Date().timeIntervalSince(date) < 30 * 60
    }

    func keep(_ page: Page, for id: String) {
        lock.withLock {
            pages[id] = (page, Date())
            if pages.count > limit, let oldest = pages.min(by: { $0.value.date < $1.value.date })?.key {
                pages[oldest] = nil
            }
        }
    }
}
