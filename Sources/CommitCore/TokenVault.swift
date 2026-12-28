import Foundation
import Security

public protocol TokenVault: Sendable {
    func save(_ token: String, for id: UUID) throws
    func read(for id: UUID) throws -> String
    func remove(for id: UUID) throws
}

public struct KeychainTokenVault: TokenVault {
    typealias Attributes = [String: Any]

    struct Items: Sendable {
        let add: @Sendable (Attributes) -> OSStatus
        let update: @Sendable (Attributes, Attributes) -> OSStatus
        let copy: @Sendable (Attributes) -> (OSStatus, Data?)
        let delete: @Sendable (Attributes) -> OSStatus
    }

    private let items: Items

    // Use the default macOS keychain. Local builds have no provisioned access group.
    public init() {
        items = Items(
            add: { SecItemAdd($0 as CFDictionary, nil) },
            update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
            copy: { query in
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                return (status, result as? Data)
            },
            delete: { SecItemDelete($0 as CFDictionary) }
        )
    }

    init(items: Items) { self.items = items }

    private func query(for id: UUID) -> Attributes {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "my.commit-bar.tokens",
         kSecAttrAccount as String: id.uuidString]
    }

    public func save(_ token: String, for id: UUID) throws {
        guard valid(token) else { throw Failure.invalid }
        let key = query(for: id)
        let value = [kSecValueData as String: Data(token.utf8)]
        var status = items.add(key.merging(value) { _, new in new })
        if status == errSecDuplicateItem {
            // Keep the existing credential intact if replacement fails.
            status = items.update(key, value)
        }
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    public func read(for id: UUID) throws -> String {
        var key = query(for: id)
        key[kSecReturnData as String] = true
        key[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = items.copy(key)
        guard status == errSecSuccess else { throw Failure.status(status) }
        guard let data, let token = String(data: data, encoding: .utf8), valid(token) else {
            throw Failure.invalid
        }
        return token
    }

    public func remove(for id: UUID) throws {
        let status = items.delete(query(for: id))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.status(status) }
    }

    private func valid(_ token: String) -> Bool {
        !token.isEmpty && token.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
    }

    private enum Failure: LocalizedError {
        case invalid, status(OSStatus)

        var errorDescription: String? {
            switch self {
            case .invalid: "访问令牌格式无效，请重新输入。"
            case .status(errSecItemNotFound): "钥匙串中没有此账号的访问令牌，请重新连接。"
            case .status(errSecUserCanceled): "已取消访问钥匙串。"
            case .status(errSecAuthFailed), .status(errSecInteractionNotAllowed):
                "无法访问钥匙串，请解锁并允许提交簿访问后重试。"
            case .status(let code): "钥匙串操作失败（\(code)），请稍后重试。"
            }
        }
    }
}
