import Foundation
import Security

/// Stores one caller-defined Codable value as a generic-password Keychain item.
///
/// Operations run synchronously on the calling thread. This type does not cache values
/// or choose an execution queue; callers control scheduling and multi-step transactions.
struct Keychain<Value: Codable> {

    private let service: String
    private let account: String
    private let accessGroup: String?
    private let keychain: KeychainProcessing

    var adoptionKey: String { "\(service).\(account).adopted" }

    /// A nil group uses the default group on add and resolves the exact group before any mutation.
    init(
        service: String,
        account: String,
        accessGroup: String?,
        keychain: KeychainProcessing = SystemKeychain()
    ) throws {
        guard !service.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            accessGroup?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true
        else {
            throw KeychainError.invalidConfiguration
        }
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.keychain = keychain
    }

    /// Returns nil only when the item does not exist. Access and decoding errors propagate.
    func load() throws -> Value? {
        guard var query = try existingQuery() else { return nil }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, result) = keychain.copyMatching(query)
        guard status != errSecItemNotFound else { return nil }
        try check(status)
        guard let data = result as? Data else { throw KeychainError.invalidData }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    /// Creates or replaces the value without deleting the existing item first.
    /// Items remain on this device and are accessible after its first unlock.
    func save(_ value: Value) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(value),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        if let query = try existingQuery() {
            let status = keychain.update(query, attributes: attributes)
            if status != errSecItemNotFound { return try check(status) }
        }

        let newItem = itemQuery.merging(attributes) { _, newValue in newValue }
        let addStatus = keychain.add(newItem)
        if addStatus == errSecDuplicateItem {
            // Another caller may create the item between our update and add.
            guard let query = try existingQuery() else { throw KeychainError.status(addStatus) }
            try check(keychain.update(query, attributes: attributes))
        }
        else {
            try check(addStatus)
        }
    }

    /// Removes the item. An already absent item is a successful no-op.
    func delete() throws {
        guard let query = try existingQuery() else { return }
        let status = keychain.delete(query)
        guard status != errSecItemNotFound else { return }
        try check(status)
    }

    private var itemQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
        query[kSecAttrAccessGroup as String] = accessGroup
        return query
    }

    private func existingQuery() throws -> [String: Any]? {
        if accessGroup != nil { return itemQuery }
        return try Self.resolveLocalQuery(itemQuery, keychain: keychain)
    }

    // Omitted groups are a wildcard for reads, updates and deletes. Fetch attributes only
    // for this exact service/account, then pin the group before accessing the data.
    static func resolveLocalQuery(_ item: [String: Any], keychain: KeychainProcessing) throws -> [String: Any]? {
        var lookup = item
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitAll
        let (status, result) = keychain.copyMatching(lookup)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let matches = result as? [[String: Any]], matches.count == 1,
            let group = matches[0][kSecAttrAccessGroup as String] as? String,
            !group.isEmpty, !group.hasPrefix("group.notifly.")
        else { throw KeychainError.invalidData }
        var query = item
        query[kSecAttrAccessGroup as String] = group
        return query
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }
}

enum KeychainError: Error, Equatable {

    case invalidConfiguration
    case invalidData
    case status(OSStatus)
}
