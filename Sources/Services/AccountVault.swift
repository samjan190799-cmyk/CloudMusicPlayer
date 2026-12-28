import Foundation
import Security

/// Вход и ключ устройства — в связке ключей телефона. В резервную копию они не попадают: на новый iPhone переедут
/// списки, а войти нужно заново
enum AccountVault {
    struct Session: Codable {
        let token: String
        var login: String
    }

    private enum Item: String {
        case session = "account"
        case device = "accountDevice"
    }

    static func session() -> Session? {
        load(.session).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
    }

    static func keep(_ session: Session?) {
        guard let session = session else {
            SecItemDelete(query(.session) as CFDictionary)
            return
        }
        if let data = try? JSONEncoder().encode(session) { save(data, to: .session) }
    }

    /// По нему сервер узнаёт устройство: после переустановки оно не появится в списке вторым
    static func deviceKey() -> String {
        if let data = load(.device), let key = String(data: data, encoding: .utf8) { return key }
        let key = UUID().uuidString
        save(Data(key.utf8), to: .device)
        return key
    }

    private static func load(_ item: Item) -> Data? {
        var search = query(item)
        search[kSecReturnData as String] = true
        var found: CFTypeRef?
        return SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    private static func save(_ data: Data, to item: Item) {
        var status = SecItemUpdate(query(item) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = query(item)
            new[kSecValueData as String] = data
            // Сверка идёт и пока музыка играет на заблокированном iPhone
            new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(new as CFDictionary, nil)
        }
        if status != errSecSuccess { print("AccountVault: связка ключей ответила \(status)") }
    }

    private static func query(_ item: Item) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "CloudPlayer", kSecAttrAccount as String: item.rawValue]
    }
}
