import Foundation
import Security

protocol WeChatCredentialStore {
    func read() throws -> Data?
    func save(_ data: Data) throws
    func remove() throws
}

struct WeChatKeychain: WeChatCredentialStore {
    // Use the local macOS login keychain. This works for ad hoc builds
    // without an application identifier or a keychain access group.
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.shaijian.Clothesline.wechat",
            kSecAttrAccount as String: "ClawBot",
            kSecUseDataProtectionKeychain as String: false,
            kSecAttrSynchronizable as String: false
        ]
    }

    func read() throws -> Data? {
        var request = query
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard let data = result as? Data else { throw Failure(status: errSecDecode) }
        return data
    }

    func save(_ data: Data) throws {
        // Update in place so a failed write cannot discard the previous session.
        let values = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecAttrLabel as String] = "晒笺 · 微信连接"
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure(status: status)
        }
    }

    private struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "无法访问微信连接凭证，请检查登录钥匙串是否已解锁并允许晒笺访问（\(status)）。"
        }
    }
}
