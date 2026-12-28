import Foundation
import Security
import XCTest
@testable import CommitCore

final class TokenVaultTests: XCTestCase {
    private typealias Attributes = KeychainTokenVault.Attributes

    // No operation in these tests can reach the user's keychain.
    private func vault(
        add: @escaping @Sendable (Attributes) -> OSStatus = { _ in XCTFail("Unexpected add"); return errSecParam },
        update: @escaping @Sendable (Attributes, Attributes) -> OSStatus = { _, _ in XCTFail("Unexpected update"); return errSecParam },
        copy: @escaping @Sendable (Attributes) -> (OSStatus, Data?) = { _ in XCTFail("Unexpected read"); return (errSecParam, nil) },
        delete: @escaping @Sendable (Attributes) -> OSStatus = { _ in XCTFail("Unexpected delete"); return errSecParam }
    ) -> KeychainTokenVault {
        KeychainTokenVault(items: .init(add: add, update: update, copy: copy, delete: delete))
    }

    func testStoresOnlySecretBytesAsDataAndReadsByAccount() throws {
        let id = UUID()
        let token = "sample-token"
        let store = vault(add: { item in
            XCTAssertEqual(item[kSecClass as String] as? String, kSecClassGenericPassword as String)
            XCTAssertEqual(item[kSecAttrService as String] as? String, "my.commit-bar.tokens")
            XCTAssertEqual(item[kSecAttrAccount as String] as? String, id.uuidString)
            XCTAssertEqual(item[kSecValueData as String] as? Data, Data(token.utf8))
            XCTAssertEqual(item.count, 4)
            return errSecSuccess
        }, copy: { query in
            XCTAssertEqual(query[kSecAttrAccount as String] as? String, id.uuidString)
            XCTAssertEqual(query[kSecReturnData as String] as? Bool, true)
            XCTAssertEqual(query[kSecMatchLimit as String] as? String, kSecMatchLimitOne as String)
            return (errSecSuccess, Data(token.utf8))
        })
        try store.save(token, for: id)
        XCTAssertEqual(try store.read(for: id), token)
    }

    func testDuplicateReplacesDataInPlaceAndFailureDoesNotDelete() throws {
        let id = UUID()
        for code in [errSecSuccess, errSecAuthFailed] {
            let store = vault(add: { _ in errSecDuplicateItem }, update: { key, changes in
                XCTAssertEqual(key[kSecAttrAccount as String] as? String, id.uuidString)
                XCTAssertNil(key[kSecValueData as String])
                XCTAssertEqual(changes[kSecValueData as String] as? Data, Data("replacement".utf8))
                XCTAssertEqual(changes.count, 1)
                return code
            })
            if code == errSecSuccess {
                try store.save("replacement", for: id)
            } else {
                XCTAssertThrowsError(try store.save("replacement", for: id)) {
                    XCTAssertFalse($0.localizedDescription.contains("replacement"))
                }
            }
        }
    }

    func testMissingIsAnErrorOnlyOnRead() throws {
        let id = UUID()
        let store = vault(copy: { _ in (errSecItemNotFound, nil) }, delete: { key in
            XCTAssertEqual(key[kSecAttrAccount as String] as? String, id.uuidString)
            XCTAssertEqual(key[kSecAttrService as String] as? String, "my.commit-bar.tokens")
            return errSecItemNotFound
        })
        XCTAssertThrowsError(try store.read(for: id)) { XCTAssertTrue($0.localizedDescription.contains("请重新连接")) }
        try store.remove(for: id)
        XCTAssertThrowsError(try vault(delete: { _ in errSecUserCanceled }).remove(for: id))
    }

    func testInvalidValuesAndFailedWritesAreRejected() {
        let id = UUID()
        for token in ["", "a b", "secret\r\nInjected", "a\0b"] {
            XCTAssertThrowsError(try vault().save(token, for: id))
            XCTAssertThrowsError(try vault(copy: { _ in (errSecSuccess, Data(token.utf8)) }).read(for: id))
        }
        XCTAssertThrowsError(try vault(copy: { _ in (errSecSuccess, Data([0xff])) }).read(for: id))
        XCTAssertThrowsError(try vault(add: { _ in errSecUserCanceled }).save("secret", for: id))
    }
}
