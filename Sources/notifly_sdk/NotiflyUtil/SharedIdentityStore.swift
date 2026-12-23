import Darwin
import Foundation

/// The app can adopt a pre-migration record once. A publication is never an import source.
struct SharedIdentityStore {
    enum MigrationSource {
        case missing
        case legacy(StoredIdentity)
        case published
        case publishedByAnotherApp
    }

    private let keychain: Keychain<SharedIdentityRecord>
    private let projectID: String
    private let username: String
    private let host: IdentityHost?
    private let containerURL: URL?

    init(
        group: String, projectID: String, username: String, keychain: KeychainProcessing,
        host: IdentityHost? = nil, containerURL: URL? = nil
    ) throws {
        self.host = host
        self.containerURL = containerURL
        self.projectID = projectID
        self.username = username
        self.keychain = try Keychain(
            service: "tech.notifly.identity", account: projectID, accessGroup: group, keychain: keychain)
    }

    func readForMigration() throws -> MigrationSource {
        guard let record = try keychain.load() else { return .missing }
        if record.isPublished {
            // A different host's snapshot says nothing about this app's migration history.
            guard let host = host, let publication = record.publication, publication.schema == 1,
                !publication.hostBundleID.isEmpty, let identity = record.identity, owns(identity)
            else { return .published }
            return publication.hostBundleID == host.bundleID ? .published : .publishedByAnotherApp
        }
        guard let identity = record.identity, owns(identity) else {
            throw IdentityStoreError.conflictingIdentity
        }
        return .legacy(identity)
    }

    // When Keychain rejects both writes, a previous .ready record may still be readable.
    // The group container carries only an empty, app- and project-specific retry marker.
    private var pendingMarker: URL? {
        guard let host = host,
            let key = "\(host.bundleID):\(projectID)".addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return nil }
        return containerURL?.appendingPathComponent(".notifly-pending-" + key)
    }

    private var publicationAllowed: Bool {
        guard let path = pendingMarker?.path else { return false }
        return access(path, F_OK) != 0 && errno == ENOENT
    }

    func loadPublished() throws -> StoredIdentity? {
        guard let host = host, publicationAllowed, let record = try keychain.load(),
            let publication = record.publication, publication.matches(host), publication.state == .ready,
            let identity = record.identity, owns(identity), let deviceID = identity.deviceID,
            !deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, publicationAllowed
        else { return nil }
        return identity
    }

    func invalidate() throws {
        do {
            try invalidateKeychainRecord()
        } catch {
            guard let marker = pendingMarker else { throw error }
            try Data().write(to: marker, options: .atomic)
        }
    }

    private func invalidateKeychainRecord() throws {
        guard let host = host, let record = try keychain.load(),
            let previous = record.publication, previous.matches(host), previous.state == .ready,
            let identity = record.identity, owns(identity)
        else { return }
        try keychain.save(SharedIdentityRecord(identity: identity, host: host, state: .pending))
    }

    func publish(_ identity: StoredIdentity) throws {
        guard let host = host, owns(identity), identity.deviceID != nil else { return }
        // Serialize the ownership check and the Keychain upsert across apps, including
        // first publication over a legacy record. Never wait on a suspended host.
        guard let directory = containerURL else { throw IdentityStoreError.identityUnavailable }
        let path = directory.appendingPathComponent(".notifly-identity.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw IdentityStoreError.identityUnavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw IdentityStoreError.identityUnavailable }
        let next = SharedIdentityRecord(identity: identity, host: host, state: .ready)
        let existing = try keychain.load()
        if let existing = existing {
            guard let previousIdentity = existing.identity, owns(previousIdentity) else {
                throw IdentityStoreError.conflictingIdentity
            }
            if existing.isPublished {
                guard let previous = existing.publication, previous.schema == 1,
                    previous.hostBundleID == host.bundleID
                else { throw IdentityStoreError.conflictingIdentity }
            }
        }
        if existing != next { try keychain.save(next) }
        // A retry can find the correct record already present, e.g. after a failed local change.
        if let marker = pendingMarker, unlink(marker.path) != 0 && errno != ENOENT {
            throw IdentityStoreError.identityUnavailable
        }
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

    let identity: StoredIdentity?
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
        let container = try decoder.container(keyedBy: Keys.self)
        // Unknown publication schemas must never be mistaken for legacy identities.
        isPublished = container.contains(.publication)
        publication = try? container.decode(Publication.self, forKey: .publication)
        if isPublished && publication?.schema != 1 {
            identity = nil
        } else {
            identity = try StoredIdentity(from: decoder)
        }
    }

    func encode(to encoder: Encoder) throws {
        guard let identity = identity else { throw IdentityStoreError.invalidLegacyValue }
        try identity.encode(to: encoder)
        var container = encoder.container(keyedBy: Keys.self)
        try container.encodeIfPresent(publication, forKey: .publication)
    }
}
