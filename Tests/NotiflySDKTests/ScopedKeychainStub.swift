import Foundation
import Security
import XCTest
@testable import notifly_sdk

/// Models Security's asymmetric behavior for omitted groups: all for lookup, first for add.
final class ScopedKeychainStub: KeychainProcessing {
    struct Item: Hashable {
        let group: String
        let service: String
        let account: String
    }

    var defaultGroup = "TEAM.app"
    var items: [Item: Data] = [:]
    var readErrors: [String: OSStatus] = [:]
    var writeErrors: [String: OSStatus] = [:]
    var beforeSharedUpdate: (() -> Void)?
    var afterWrite: ((String) -> Void)?
    var readGroups: [String] = []
    var readAccounts: [String] = []
    var readErrorsByAccount: [String: OSStatus] = [:]
    var writeCount = 0

    private func item(_ query: [String: Any]) -> Item {
        Item(
            group: query[kSecAttrAccessGroup as String] as? String ?? defaultGroup,
            service: query[kSecAttrService as String] as? String ?? "",
            account: query[kSecAttrAccount as String] as? String ?? ""
        )
    }

    func copyMatching(_ query: [String: Any]) -> (OSStatus, AnyObject?) {
        let key = item(query)
        readGroups.append(key.group)
        readAccounts.append(key.account)
        if let error = readErrorsByAccount[key.account] { return (error, nil) }
        if let error = readErrors[key.group] { return (error, nil) }
        let matches = items.keys.filter {
            $0.service == key.service && $0.account == key.account
                && (query[kSecAttrAccessGroup as String] == nil || $0.group == key.group)
        }
        guard let first = matches.first else { return (errSecItemNotFound, nil) }
        if query[kSecReturnAttributes as String] as? Bool == true {
            XCTAssertEqual(query[kSecMatchLimit as String] as? String, kSecMatchLimitAll as String)
            return (errSecSuccess, matches.map { [kSecAttrAccessGroup as String: $0.group] } as NSArray)
        }
        return (errSecSuccess, items[first] as NSData?)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        let key = item(attributes)
        guard items[key] == nil else { return errSecDuplicateItem }
        return write(key, attributes)
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        XCTAssertNotNil(query[kSecAttrAccessGroup as String])
        let key = item(query)
        if key.group == "group.notifly.org", let interleaved = beforeSharedUpdate {
            beforeSharedUpdate = nil
            interleaved()
        }
        guard items[key] != nil else { return errSecItemNotFound }
        return write(key, attributes)
    }

    private func write(_ key: Item, _ attributes: [String: Any]) -> OSStatus {
        if let error = writeErrors[key.group] { return error }
        items[key] = attributes[kSecValueData as String] as? Data
        writeCount += 1
        afterWrite?(key.group)
        return errSecSuccess
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        XCTAssertNotNil(query[kSecAttrAccessGroup as String])
        items[item(query)] = nil
        return errSecSuccess
    }
}
