import Foundation

/// The app can adopt a pre-migration record once. A publication is never an import source.
struct SharedIdentityStore {
    enum MigrationSource {
        case missing
        case legacy(StoredIdentity)
        case published
    }

    private let keychain: Keychain<SharedIdentityRecord>
    private let projectID: String
    private let username: String

    init(group: String, projectID: String, username: String, keychain: KeychainProcessing) throws {
        self.projectID = projectID
        self.username = username
        self.keychain = try Keychain(
            service: "tech.notifly.identity", account: projectID, accessGroup: group, keychain: keychain)
    }

    func readForMigration() throws -> MigrationSource {
        guard let record = try keychain.load() else { return .missing }
        if record.isPublished { return .published }
        let identity = record.identity
        guard identity.projectID == projectID, identity.username == username else {
            throw IdentityStoreError.conflictingIdentity
        }
        return .legacy(identity)
    }
}

private struct SharedIdentityRecord: Codable {
    let identity: StoredIdentity
    let isPublished: Bool

    private enum Keys: String, CodingKey { case publication }

    init(from decoder: Decoder) throws {
        identity = try StoredIdentity(from: decoder)
        isPublished = try decoder.container(keyedBy: Keys.self).contains(.publication)
    }

    func encode(to encoder: Encoder) throws {
        try identity.encode(to: encoder)
    }
}
