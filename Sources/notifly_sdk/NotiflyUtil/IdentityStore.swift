import Foundation
import Security

/// Reads SDK identifiers from Keychain and migrates project-prefixed UserDefaults values.
///
/// Use one writable instance per project. Operations are synchronous and serialized by
/// this instance's lock. Extensions should use a read-only instance, which always reads
/// fresh values and never migrates or removes the host application's data.
final class IdentityStore {

    private let projectID: String
    private let username: String?
    private let defaults: UserDefaults
    private let keychain: Keychain<StoredIdentity>
    private let isReadOnly: Bool
    private let shared: SharedIdentityStore?
    private let migrationDefaults: UserDefaults?
    private let legacyDeviceID: () throws -> String?
    private let lock = NSLock()
    private var cachedIdentity: StoredIdentity?

    // Remove the migration marker last. Other SDK values are outside this store's scope.
    private let legacyKeys = [
        NotiflyCustomDefaultKey.deviceId,
        NotiflyCustomDefaultKey.externalUserId,
        NotiflyCustomDefaultKey.username,
        NotiflyCustomDefaultKey.projectId
    ]

    init(
        projectID: String,
        defaults: UserDefaults,
        keychain: Keychain<StoredIdentity>,
        isReadOnly: Bool = false,
        username: String? = nil,
        shared: SharedIdentityStore? = nil,
        migrationDefaults: UserDefaults? = nil,
        legacyDeviceID: @escaping () throws -> String? = { nil }
    ) throws {
        guard !projectID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw IdentityStoreError.invalidProjectID
        }
        self.projectID = projectID
        self.username = username
        self.defaults = defaults
        self.keychain = keychain
        self.isReadOnly = isReadOnly
        self.shared = shared
        self.migrationDefaults = migrationDefaults
        self.legacyDeviceID = legacyDeviceID
    }

    /// Returns the cached identity, or loads and migrates it on the calling thread.
    /// A missing Keychain item and legacy project marker return nil without generating IDs.
    func load() throws -> StoredIdentity? {
        lock.lock()
        defer { lock.unlock() }
        if isReadOnly { return try shared?.loadPublished() }
        if let cachedIdentity = cachedIdentity { return cachedIdentity }
        return try loadUncached()
    }

    /// Supplies registration values only for missing fields, without replacing existing IDs.
    func load(orCreate initialIdentity: StoredIdentity) throws -> StoredIdentity {
        lock.lock()
        defer { lock.unlock() }
        guard !isReadOnly else { throw IdentityStoreError.readOnly }
        try validate(initialIdentity)
        if let cached = cachedIdentity, cached.username != nil, cached.deviceID != nil { return cached }
        guard let identity = try loadUncached(orCreate: initialIdentity) else {
            throw IdentityStoreError.identityUnavailable
        }
        return identity
    }

    /// Changes the user while preserving the latest persisted device and registration fields.
    func setExternalUserID(_ value: String?) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isReadOnly else { throw IdentityStoreError.readOnly }
        guard let current = try loadUncached() else { throw IdentityStoreError.identityUnavailable }
        let identity = StoredIdentity(
            projectID: current.projectID,
            username: current.username,
            deviceID: current.deviceID,
            externalUserID: value
        )
        if identity != current {
            invalidatePublication()
            do {
                try keychain.save(identity)
            }
            catch {
                publish(current)
                throw error
            }
        }
        publish(identity)
        cachedIdentity = identity
    }

    func retryPublication() {
        lock.lock()
        defer { lock.unlock() }
        if let identity = cachedIdentity { publish(identity) }
    }

    private func invalidatePublication() {
        do {
            try shared?.invalidate()
        }
        catch {
            Logger.error("Failed to invalidate the notification identity in both shared stores.")
        }
    }

    private func publish(_ identity: StoredIdentity) {
        do {
            try shared?.publish(identity)
        }
        catch {
            Logger.error("Failed to refresh notification identity. Will retry on initialization or user change.")
        }
    }

    /// Replaces the identity after resolving any pending migration.
    /// Publishes the new identity only after a successful write and matching Keychain readback.
    func save(_ identity: StoredIdentity) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isReadOnly else { throw IdentityStoreError.readOnly }
        try validate(identity)
        _ = try loadUncached()
        try writeAndVerify(identity)
        publish(identity)
        cachedIdentity = identity
    }

    private var migrationDomains: [UserDefaults] {
        if let standard = migrationDefaults, standard !== defaults { return [defaults, standard] }
        return [defaults]
    }

    private typealias LegacySource = (domain: UserDefaults, values: [String: String])

    // A missing project marker means a partial record. An empty list means no legacy data.
    private func legacySources() throws -> [LegacySource]? {
        var sources: [LegacySource] = []
        for domain in migrationDomains {
            let values = try legacyValues(in: domain)
            if values.isEmpty { continue }
            guard let marker = values[NotiflyCustomDefaultKey.projectId] else { return nil }
            guard marker == projectID, sources.first.map({ $0.values == values }) ?? true else {
                throw IdentityStoreError.conflictingIdentity
            }
            sources.append((domain, values))
        }
        return sources
    }

    private func finishMigration(_ identity: StoredIdentity, sources: [LegacySource], deviceOnly: Bool) throws {
        // Once local state exists, obsolete defaults must never override it or block its use.
        if sources.isEmpty && !deviceOnly {
            for domain in migrationDomains {
                guard let values = try? legacyValues(in: domain), !values.isEmpty else { continue }
                try? removeLegacyValues(values, in: domain, matching: identity)
            }
        }
        else {
            for (domain, values) in sources {
                try removeLegacyValues(values, in: domain, matching: identity)
            }
        }
        migrationDefaults?.set(true, forKey: keychain.adoptionKey)
    }

    private func loadUncached(orCreate initial: StoredIdentity? = nil) throws -> StoredIdentity? {
        cachedIdentity = nil
        let stored = try keychain.load()
        if let stored = stored { try validate(stored) }
        let adopted = migrationDefaults?.bool(forKey: keychain.adoptionKey) == true
        var current = stored
        var sources: [LegacySource] = []
        var canImport = stored == nil && !adopted
        var deviceOnly = false
        if canImport, let shared = shared {
            switch try shared.readForMigration() {
            case .missing: break
            case .legacy(let identity): current = identity
            case .published: canImport = false
            case .publishedByAnotherApp:
                // Only the old device account is bundle-scoped. Never take the other app's user.
                deviceOnly = true
            }
        }
        if current == nil && canImport && !deviceOnly {
            guard let records = try legacySources() else {
                if initial == nil { return nil }
                throw IdentityStoreError.conflictingIdentity
            }
            sources = records
            if let values = sources.first?.values {
                let legacy = StoredIdentity(
                    projectID: projectID,
                    username: values[NotiflyCustomDefaultKey.username],
                    deviceID: values[NotiflyCustomDefaultKey.deviceId],
                    externalUserID: values[NotiflyCustomDefaultKey.externalUserId]
                )
                try validate(legacy)
                current = legacy
            }
        }
        if let initial = initial {
            var deviceID = current?.deviceID
            if deviceID == nil && canImport { deviceID = try legacyDeviceID() }
            current = StoredIdentity(
                projectID: projectID,
                username: current?.username ?? initial.username,
                deviceID: deviceID ?? initial.deviceID,
                externalUserID: current == nil ? initial.externalUserID : current?.externalUserID
            )
            guard current?.username != nil, current?.deviceID != nil else {
                throw IdentityStoreError.identityUnavailable
            }
        }
        guard let identity = current else { return nil }
        try validate(identity)
        if identity != stored {
            // The local item can disappear while a same-build notification snapshot survives.
            if stored == nil && !canImport { invalidatePublication() }
            try writeAndVerify(identity)
        }
        if !adopted {
            try finishMigration(identity, sources: sources, deviceOnly: deviceOnly)
        }
        cachedIdentity = identity
        if initial != nil { publish(identity) }
        return identity
    }

    /// Before 2.9, device IDs could be raw UTF-8, in a generic password with no service.
    static func legacyDeviceID(bundleID: String, keychain: KeychainProcessing) throws -> String? {
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "",
            kSecAttrAccount as String: "\(bundleID).notiflyUniqueDeviceId",
            kSecAttrSynchronizable as String: false
        ]
        guard var query = try Keychain<StoredIdentity>.resolveLocalQuery(item, keychain: keychain) else { return nil }
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, value) = keychain.copyMatching(query)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let data = value as? Data, let deviceID = String(data: data, encoding: .utf8), !deviceID.isEmpty else {
            throw KeychainError.invalidData
        }
        return deviceID
    }

    private func writeAndVerify(_ identity: StoredIdentity) throws {
        try keychain.save(identity)
        // A successful write followed by a failed read leaves persistence uncertain.
        cachedIdentity = nil
        guard try keychain.load() == identity else {
            throw IdentityStoreError.verificationFailed
        }
    }

    private func validate(_ identity: StoredIdentity) throws {
        if let deviceID = identity.deviceID, deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw IdentityStoreError.invalidLegacyValue
        }
        guard identity.projectID == projectID,
            username == nil || identity.username == nil || identity.username == username
        else {
            throw IdentityStoreError.conflictingIdentity
        }
    }

    private func legacyValues(in defaults: UserDefaults) throws -> [String: String] {
        var values: [String: String] = [:]
        for key in legacyKeys {
            guard let value = defaults.object(forKey: legacyKey(key)) else { continue }
            guard let string = value as? String else { throw IdentityStoreError.invalidLegacyValue }
            values[key] = string
        }
        return values
    }

    private func removeLegacyValues(
        _ values: [String: String], in defaults: UserDefaults, matching identity: StoredIdentity
    ) throws {
        var expected = [NotiflyCustomDefaultKey.projectId: identity.projectID]
        expected[NotiflyCustomDefaultKey.username] = identity.username
        expected[NotiflyCustomDefaultKey.deviceId] = identity.deviceID
        expected[NotiflyCustomDefaultKey.externalUserId] = identity.externalUserID
        for (key, value) in values {
            guard expected[key] == value else { throw IdentityStoreError.conflictingIdentity }
        }
        guard try legacyValues(in: defaults) == values else { throw IdentityStoreError.legacyChanged }
        for key in legacyKeys where values[key] != nil {
            defaults.removeObject(forKey: legacyKey(key))
        }
    }

    private func legacyKey(_ key: String) -> String {
        "\(projectID)_\(key)"
    }
}

struct StoredIdentity: Codable, Equatable {

    let projectID: String
    let username: String?
    let deviceID: String?
    let externalUserID: String?

    private enum CodingKeys: String, CodingKey {

        case projectID = "projectId"
        case username
        case deviceID = "deviceId"
        case externalUserID = "externalUserId"
    }
}

enum IdentityStoreError: Error, Equatable {

    case invalidProjectID
    case invalidLegacyValue
    case conflictingIdentity
    case legacyChanged
    case verificationFailed
    case readOnly
    case identityUnavailable
}
