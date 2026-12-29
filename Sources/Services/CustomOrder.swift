import Foundation
import Combine

/// Свой порядок списков (жанры и станции радио, разделы главной): пользователь перетаскивает — порядок запоминается.
/// Хранится список id; новые элементы (которых не было при сохранении) встают на своё обычное место.
final class CustomOrder: ObservableObject {
    static let shared = CustomOrder()

    // Ключи списков
    static let liveGenres = "live.genres"
    static func liveStations(_ genreID: String) -> String { "live.stations." + genreID }
    static let radioGenres = "radio.genres"
    static let radioMoods = "radio.moods"
    static let homeSections = "home.sections"

    private static let storageKey = "customOrders"

    @Published private(set) var orders: [String: [String]]

    private init() {
        orders = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: [String]] ?? [:]
    }

    /// Список в своём порядке
    func apply<Item>(_ items: [Item], key: String, id: (Item) -> String) -> [Item] {
        guard let saved = orders[key], !saved.isEmpty else { return items }
        let savedSet = Set(saved)
        var byID: [String: Item] = [:]
        for item in items where byID[id(item)] == nil {
            byID[id(item)] = item
        }
        var used = Set<String>()
        var result: [Item] = saved.compactMap { key in
            guard let item = byID[key], used.insert(key).inserted else { return nil }
            return item
        }
        // Новые — на своё обычное место (например, «★ Мои станции» в начале)
        for (index, item) in items.enumerated() where !savedSet.contains(id(item)) {
            result.insert(item, at: min(index, result.count))
        }
        return result
    }

    func set(_ ids: [String], for key: String) {
        orders[key] = ids
        save()
    }

    /// Порядок, заданный на другом устройстве
    func replace(with next: [String: [String]]) {
        guard next != orders else { return }
        orders = next
        save()
    }

    func reset(_ key: String) {
        orders[key] = nil
        save()
    }

    func hasCustomOrder(_ key: String) -> Bool {
        !(orders[key] ?? []).isEmpty
    }

    private func save() {
        UserDefaults.standard.set(orders, forKey: Self.storageKey)
    }

    /// `ids`, где `dragging` поставлен на место `target` (перетаскивание поверх другого элемента)
    static func moving(_ dragging: String, over target: String, in ids: [String]) -> [String] {
        guard dragging != target,
              let from = ids.firstIndex(of: dragging),
              let to = ids.firstIndex(of: target) else { return ids }
        var result = ids
        result.remove(at: from)
        result.insert(dragging, at: to)
        return result
    }
}
