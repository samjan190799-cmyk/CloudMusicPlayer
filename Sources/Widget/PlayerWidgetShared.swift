import Foundation
import Security

// Что приложение рассказывает виджету и карточке Shazam

/// Акцент из настроек приложения в обеих темах: доли красного, зелёного и синего
struct SharedAccent: Codable, Hashable {
    var light = [0.875, 0.318, 0.251]
    var dark = [0.94, 0.48, 0.41]
}

/// Состояние плеера: пишет приложение (`WidgetFeed`), показывает виджет
struct SharedPlayerState: Codable, Equatable {
    /// По нему iOS узнаёт виджет, который человек уже поставил: поменять — значит убрать его у всех
    static let widgetKind = "CloudMusicPlayerWidget"

    /// nil — в плеере пусто
    var trackID: String? = nil
    var title = "CloudPlayer"
    var artist = "Включите «Мою волну»"
    var isPlaying = false
    /// Прямой эфир: ни конца, ни полоски у него нет
    var isLive = false
    /// Место в песне и её длина, в секундах
    var position: Double = 0
    var duration: Double = 0
    /// Пока песня играет — мгновения её начала и конца: полоску между ними iOS двигает сама
    var startedAt: Date? = nil
    var endsAt: Date? = nil
    var isFavorite = false
    var isDisliked = false
    /// Эфир и аудиокниги в «не нравится» не отмечают
    var canDislike = false
    /// До какого мгновения слушает Shazam, если он слушает
    var listensUntil: Date? = nil
    /// Из чего рисуется обложка песни, у которой нет картинки
    var coverSeed = ""
    var accent = SharedAccent()

    static func load() -> SharedPlayerState {
        SharedStore.load(SharedPlayerState.self, from: .player) ?? SharedPlayerState()
    }

    /// На виджете выглядит так же: место в песне приложение каждый раз считает заново, и доли секунды не важны
    func looksLike(_ other: SharedPlayerState) -> Bool {
        func isNear(_ one: Date?, _ two: Date?) -> Bool {
            guard let one = one, let two = two else { return one == nil && two == nil }
            return abs(one.timeIntervalSince(two)) < 2
        }
        guard isNear(startedAt, other.startedAt), isNear(endsAt, other.endsAt), isNear(listensUntil, other.listensUntil),
              // У играющей песни место показывают начало и конец
              startedAt != nil || abs(position - other.position) < 2 else { return false }
        var same = other
        same.startedAt = startedAt
        same.endsAt = endsAt
        same.listensUntil = listensUntil
        same.position = position
        return self == same
    }
}

/// Обложка вместе с тем, от чего она: чужую виджет не покажет
struct SharedCover: Codable {
    /// id песни в плеере или номер песни, найденной Shazam
    let id: String
    /// JPEG
    let image: Data
}

/// Общая память приложения и расширения — записи в связке ключей, которую видят обе программы
/// (`keychain-access-groups` в подписи). Включать в аккаунте разработчика для неё ничего не надо, а App Group
/// пришлось бы туда добавлять — https://developer.apple.com/forums/thread/825789
enum SharedStore {
    enum Item: String {
        case player
        case playerCover
        case shazamCover
    }

    static func load<Value: Decodable>(_ type: Value.Type, from item: Item) -> Value? {
        var search = query(item)
        search[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? PropertyListDecoder().decode(type, from: data)
    }

    /// true — записано
    @discardableResult
    static func save<Value: Encodable>(_ value: Value, to item: Item) -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(value) else { return false }
        var status = SecItemUpdate(query(item) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = query(item)
            new[kSecValueData as String] = data
            // Виджет и карточка видны и на заблокированном iPhone
            new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(new as CFDictionary, nil)
        }
        if status != errSecSuccess, !isTroubleReported {
            isTroubleReported = true
            print("SharedStore: виджету ничего не передать, связка ключей ответила \(status)")
        }
        return status == errSecSuccess
    }

    private static var isTroubleReported = false

    /// Группу не называем: iOS берёт первую из подписи, а она у приложения и расширения одна
    private static func query(_ item: Item) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "CloudPlayer", kSecAttrAccount as String: item.rawValue]
    }
}
