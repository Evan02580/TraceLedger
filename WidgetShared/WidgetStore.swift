import Foundation
import Security

/// The app writes into the widget's own keychain group. The widget has no access to the app's keys.
struct WidgetStore {
    enum Item: String { case ledger, cover }

    private let group: String
    private let service: String

    init?(bundle: Bundle = .main, service: String = "TraceLedger.Today") {
        guard let group = bundle.object(forInfoDictionaryKey: "WidgetAccessGroup") as? String, !group.isEmpty
        else { return nil }
        self.group = group
        self.service = service
    }

    private func query(_ item: Item) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: item.rawValue,
            kSecAttrAccessGroup as String: group,
        ]
    }

    func read(_ item: Item) -> Data? {
        var parameters = query(item)
        parameters[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(parameters as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    var ledger: WidgetLedger? {
        guard let data = read(.ledger) else { return nil }
        return try? PropertyListDecoder().decode(WidgetLedger.self, from: data)
    }

    @discardableResult
    func replace(_ item: Item, with data: Data?) -> Bool {
        let parameters = query(item)
        guard let data else { return SecItemDelete(parameters as CFDictionary) == errSecSuccess }
        if read(item) == data { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            // Midnight timelines and automatic shortcut entries can run while the screen is locked.
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(parameters as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(parameters.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
