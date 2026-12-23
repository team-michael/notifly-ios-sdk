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
    private let host: IdentityHost?

    init(
        group: String, projectID: String, username: String, keychain: KeychainProcessing, host: IdentityHost? = nil
    ) throws {
        self.host = host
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

    func loadPublished() throws -> StoredIdentity? {
        guard let host = host, let record = try keychain.load(),
            let publication = record.publication, publication.matches(host), publication.state == .ready,
            owns(record.identity), let deviceID = record.identity.deviceID, !deviceID.isEmpty
        else { return nil }
        return record.identity
    }

    func invalidate() throws {
        guard let host = host, let record = try keychain.load(),
            let previous = record.publication, previous.matches(host), previous.state == .ready,
            owns(record.identity)
        else { return }
        try keychain.save(SharedIdentityRecord(identity: record.identity, host: host, state: .pending))
    }

    func publish(_ identity: StoredIdentity) throws {
        guard let host = host, owns(identity), identity.deviceID != nil else { return }
        let next = SharedIdentityRecord(identity: identity, host: host, state: .ready)
        if let existing = try keychain.load() {
            guard owns(existing.identity) else { throw IdentityStoreError.conflictingIdentity }
            if existing.isPublished {
                guard let previous = existing.publication, previous.schema == 1,
                    previous.hostBundleID == host.bundleID
                else { throw IdentityStoreError.conflictingIdentity }
                if existing == next { return }
            }
        }
        try keychain.save(next)
    }

    private func owns(_ identity: StoredIdentity) -> Bool {
        identity.projectID == projectID && identity.username == username
    }
}

/// Keep the four 2.13 fields at the top level so existing readers can decode them.
private struct SharedIdentityRecord: Codable, Equatable {
    struct Publication: Codable, Equatable {
        enum State: String, Codable { case pending, ready }
        let schema: Int
        let hostBundleID: String
        let version: String
        let build: String
        let state: State

        func matches(_ host: IdentityHost) -> Bool {
            schema == 1 && host.bundleID == hostBundleID && host.version == version && host.build == build
        }
    }

    let identity: StoredIdentity
    let isPublished: Bool
    let publication: Publication?
    private enum Keys: String, CodingKey { case publication }

    init(identity: StoredIdentity, host: IdentityHost, state: Publication.State) {
        self.identity = identity
        isPublished = true
        publication = Publication(
            schema: 1, hostBundleID: host.bundleID, version: host.version, build: host.build, state: state)
    }

    init(from decoder: Decoder) throws {
        identity = try StoredIdentity(from: decoder)
        let container = try decoder.container(keyedBy: Keys.self)
        // Unknown publication schemas must never be mistaken for legacy identities.
        isPublished = container.contains(.publication)
        publication = try? container.decode(Publication.self, forKey: .publication)
    }

    func encode(to encoder: Encoder) throws {
        try identity.encode(to: encoder)
        var container = encoder.container(keyedBy: Keys.self)
        try container.encodeIfPresent(publication, forKey: .publication)
    }
}
