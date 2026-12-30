import Foundation
import Security
import XCTest
@testable import notifly_sdk

final class IdentityStoreTests: XCTestCase {

    private let identity = StoredIdentity(
        projectID: "project", username: "org", deviceID: "original-Device-한글", externalUserID: "user"
    )

    func testProjectMarkerMigratesExactIdentifiersAndOnlyRemovesTheirKeys() throws {
        let fixture = try makeFixture()
        let untouched = [
            "project_notifly_password": "password",
            "project_notifly_authToken": "token",
            "project_notifly_isRegisteredAPNs": "registered",
            "other_notifly_deviceId": "other-device"
        ]
        for (key, value) in untouched { fixture.defaults.set(value, forKey: key) }

        XCTAssertEqual(try fixture.store.load(), identity)
        XCTAssertEqual(try fixture.keychain.load(), identity)
        for key in legacyValues.keys { XCTAssertNil(fixture.defaults.object(forKey: key)) }
        for (key, value) in untouched { XCTAssertEqual(fixture.defaults.string(forKey: key), value) }
        XCTAssertEqual(fixture.backend.writes, 1)
    }

    func testMissingMarkerDoesNotMigrateOrDeleteRemainingValues() throws {
        let fixture = try makeFixture()
        fixture.defaults.removeObject(forKey: "project_notifly_project_id")
        XCTAssertNil(try fixture.store.load())
        XCTAssertEqual(fixture.backend.writes, 0)
        XCTAssertEqual(fixture.defaults.string(forKey: "project_notifly_external_user_id"), "user")

        fixture.defaults.set("project", forKey: "project_notifly_project_id")
        XCTAssertEqual(try fixture.store.load(), identity)
    }

    func testMarkerAloneMigratesWithoutGeneratingMissingIdentifiers() throws {
        let fixture = try makeFixture(hasLegacy: false)
        fixture.defaults.set("project", forKey: "project_notifly_project_id")
        let migrated = try XCTUnwrap(fixture.store.load())
        XCTAssertEqual(migrated.projectID, "project")
        XCTAssertNil(migrated.username)
        XCTAssertNil(migrated.deviceID)
        XCTAssertNil(migrated.externalUserID)
        XCTAssertEqual(try fixture.keychain.load(), migrated)
    }

    func testExistingKeychainResumesCleanupWithoutAnotherWrite() throws {
        let fixture = try makeFixture(stored: identity)
        fixture.defaults.removeObject(forKey: "project_notifly_external_user_id")
        XCTAssertEqual(try fixture.store.load(), identity)
        XCTAssertEqual(fixture.backend.writes, 0)
        for key in legacyValues.keys { XCTAssertNil(fixture.defaults.object(forKey: key)) }
    }

    func testVerifiedKeychainCleansRemainingKeysEvenIfMarkerWasAlreadyRemoved() throws {
        let fixture = try makeFixture(stored: identity)
        fixture.defaults.removeObject(forKey: "project_notifly_project_id")
        XCTAssertEqual(try fixture.store.load(), identity)
        for key in legacyValues.keys { XCTAssertNil(fixture.defaults.object(forKey: key)) }
    }

    func testKeychainAccessFailuresPreserveLegacyAndBlockWrites() throws {
        for status in [errSecInteractionNotAllowed, errSecMissingEntitlement] {
            let fixture = try makeFixture()
            fixture.backend.readStatus = status
            XCTAssertThrowsError(try fixture.store.load()) { error in
                XCTAssertEqual(error as? KeychainError, .status(status))
            }
            XCTAssertThrowsError(try fixture.store.save(identity))
            assertLegacyPreserved(fixture.defaults)
            XCTAssertEqual(fixture.backend.writes, 0)
        }
    }

    func testCorruptKeychainIsNotOverwritten() throws {
        let fixture = try makeFixture()
        let corruptData = Data("invalid JSON".utf8)
        fixture.backend.data = corruptData
        XCTAssertThrowsError(try fixture.store.load())
        XCTAssertThrowsError(try fixture.store.save(identity))
        XCTAssertEqual(fixture.backend.data, corruptData)
        assertLegacyPreserved(fixture.defaults)
    }

    func testMalformedOrForeignLegacyValuesAreNotMigrated() throws {
        for (key, value) in [
            ("project_notifly_project_id", "other" as Any),
            ("project_notifly_deviceId", 123 as Any)
        ] {
            let fixture = try makeFixture()
            fixture.defaults.set(value, forKey: key)
            XCTAssertThrowsError(try fixture.store.load())
            XCTAssertNotNil(fixture.defaults.object(forKey: key))
            XCTAssertEqual(fixture.backend.writes, 0)
        }
    }

    func testFailedMigrationWritePreservesOriginalValues() throws {
        let fixture = try makeFixture()
        fixture.backend.writeStatus = errSecInteractionNotAllowed
        XCTAssertThrowsError(try fixture.store.load())
        assertLegacyPreserved(fixture.defaults)
        XCTAssertNil(fixture.backend.data)
    }

    func testReadbackFailureKeepsMarkerAndNextLoadResumesCleanup() throws {
        let fixture = try makeFixture()
        fixture.backend.afterWrite = { fixture.backend.readStatus = errSecInteractionNotAllowed }
        XCTAssertThrowsError(try fixture.store.load())
        XCTAssertThrowsError(try fixture.store.load())
        assertLegacyPreserved(fixture.defaults)

        fixture.backend.readStatus = nil
        XCTAssertEqual(try fixture.store.load(), identity)
        XCTAssertNil(fixture.defaults.object(forKey: "project_notifly_project_id"))
        XCTAssertEqual(fixture.backend.writes, 1)
    }

    func testMismatchedReadbackDoesNotDeleteLegacy() throws {
        let fixture = try makeFixture()
        fixture.backend.afterWrite = { fixture.backend.data = nil }
        XCTAssertThrowsError(try fixture.store.load()) { error in
            XCTAssertEqual(error as? IdentityStoreError, .verificationFailed)
        }
        assertLegacyPreserved(fixture.defaults)
    }

    func testLegacyChangeDuringCopyIsNotDeleted() throws {
        let fixture = try makeFixture()
        fixture.backend.afterWrite = {
            fixture.defaults.set("new-user", forKey: "project_notifly_external_user_id")
        }
        XCTAssertThrowsError(try fixture.store.load()) { error in
            XCTAssertEqual(error as? IdentityStoreError, .legacyChanged)
        }
        XCTAssertEqual(fixture.defaults.string(forKey: "project_notifly_project_id"), "project")
        XCTAssertEqual(fixture.defaults.string(forKey: "project_notifly_external_user_id"), "new-user")
    }

    func testConflictingKeychainAndLegacyValuesArePreserved() throws {
        let fixture = try makeFixture(stored: identity)
        fixture.defaults.set("different-device", forKey: "project_notifly_deviceId")
        XCTAssertEqual(try fixture.store.load(), identity)
        XCTAssertEqual(try fixture.keychain.load(), identity)
        XCTAssertEqual(fixture.defaults.string(forKey: "project_notifly_deviceId"), "different-device")
        XCTAssertNotNil(fixture.defaults.object(forKey: "project_notifly_project_id"))
    }

    func testReadOnlyStoreWithoutPublicationCannotMigrateOrChangeIdentity() throws {
        let fixture = try makeFixture(isReadOnly: true)
        XCTAssertNil(try fixture.store.load())
        XCTAssertThrowsError(try fixture.store.save(identity)) { error in
            XCTAssertEqual(error as? IdentityStoreError, .readOnly)
        }
        XCTAssertThrowsError(try fixture.store.setExternalUserID(nil))
        assertLegacyPreserved(fixture.defaults)
        XCTAssertEqual(fixture.backend.writes, 0)
    }

    func testSaveMigratesFirstThenPersistsLogoutAndUpdatesCache() throws {
        let fixture = try makeFixture()
        let loggedOut = StoredIdentity(
            projectID: "project", username: "org", deviceID: identity.deviceID, externalUserID: nil
        )
        try fixture.store.save(loggedOut)
        XCTAssertEqual(try fixture.keychain.load(), loggedOut)
        XCTAssertEqual(fixture.backend.writes, 2)
        XCTAssertNil(fixture.defaults.object(forKey: "project_notifly_project_id"))

        fixture.backend.readStatus = errSecInteractionNotAllowed
        XCTAssertEqual(try fixture.store.load(), loggedOut)
    }

    func testFailedUpdateKeepsPreviousStoredAndCachedIdentity() throws {
        let fixture = try makeFixture()
        _ = try fixture.store.load()
        fixture.backend.writeStatus = errSecInteractionNotAllowed
        let changed = StoredIdentity(
            projectID: "project", username: "org", deviceID: identity.deviceID, externalUserID: "new"
        )
        XCTAssertThrowsError(try fixture.store.save(changed))
        XCTAssertEqual(try fixture.store.load(), identity)
        XCTAssertEqual(try fixture.keychain.load(), identity)
    }

    func testForeignProjectCannotBeLoadedOrSaved() throws {
        let foreign = StoredIdentity(
            projectID: "other", username: "org", deviceID: "device", externalUserID: nil
        )
        let fixture = try makeFixture(stored: foreign)
        XCTAssertThrowsError(try fixture.store.load())
        XCTAssertThrowsError(try fixture.store.save(identity))
        XCTAssertThrowsError(try fixture.store.save(foreign))
        XCTAssertEqual(try fixture.keychain.load(), foreign)
        assertLegacyPreserved(fixture.defaults)
        XCTAssertEqual(fixture.backend.writes, 0)
    }

    func testConcurrentLoadsPerformOneMigration() throws {
        let fixture = try makeFixture()
        DispatchQueue.concurrentPerform(iterations: 20) { _ in
            do {
                let loaded = try fixture.store.load()
                XCTAssertEqual(loaded, identity)
            } catch {
                XCTFail("Concurrent identity load failed: \(error)")
            }
        }
        XCTAssertEqual(fixture.backend.writes, 1)
        XCTAssertEqual(try fixture.keychain.load(), identity)
    }

    private var legacyValues: [String: String] {
        [
            "project_notifly_project_id": "project",
            "project_notifly_username": "org",
            "project_notifly_deviceId": "original-Device-한글",
            "project_notifly_external_user_id": "user"
        ]
    }

    private func assertLegacyPreserved(_ defaults: UserDefaults, file: StaticString = #filePath, line: UInt = #line) {
        for (key, value) in legacyValues {
            XCTAssertEqual(defaults.string(forKey: key), value, file: file, line: line)
        }
    }

    private func makeFixture(
        hasLegacy: Bool = true,
        stored: StoredIdentity? = nil,
        isReadOnly: Bool = false
    ) throws -> IdentityFixture {
        let suite = "tech.notifly.identity-store-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        if hasLegacy {
            for (key, value) in legacyValues { defaults.set(value, forKey: key) }
        }
        let backend = IdentityTestKeychain()
        backend.data = try stored.map { try JSONEncoder().encode($0) }
        let keychain = try Keychain<StoredIdentity>(
            service: "test.identity", account: "project", accessGroup: "group.test", keychain: backend
        )
        let store = try IdentityStore(
            projectID: "project", defaults: defaults, keychain: keychain, isReadOnly: isReadOnly
        )
        return IdentityFixture(defaults: defaults, backend: backend, keychain: keychain, store: store)
    }
}

// MARK: - App Group migration

extension IdentityStoreTests {
    private func migrationSetup() throws -> MigrationFixture {
        let fixture = try MigrationFixture()
        addTeardownBlock { fixture.clear() }
        return fixture
    }

    func testImportsUnversionedSharedRecordOnce() throws {
        let f = try migrationSetup()
        try f.seedShared(identity)
        f.legacy.set("project", forKey: "project_notifly_project_id")
        f.legacy.set("stale", forKey: "project_notifly_external_user_id")
        XCTAssertEqual(try f.open().load(orCreate: f.initial), identity)
        XCTAssertEqual(try f.local.load(), identity)
        XCTAssertEqual(try f.open(group: false).load(orCreate: f.initial), identity)
        XCTAssertEqual(f.legacy.string(forKey: "project_notifly_external_user_id"), "stale")
    }

    func testSkippedUpgradeStartsAnonymous() throws {
        let f = try migrationSetup()
        try f.seedShared(identity)
        let skipped = try f.open(group: false).load(orCreate: f.initial)
        XCTAssertEqual(skipped, f.initial)
        XCTAssertFalse(f.backend.readGroups.contains("group.notifly.org"))
        XCTAssertEqual(try f.open().load(orCreate: f.initial), f.initial)
    }

    func testNoImportAfterLocalLogout() throws {
        let f = try migrationSetup()
        try f.seedShared(identity)
        let app = try f.open()
        _ = try app.load(orCreate: f.initial)
        try app.setExternalUserID(nil)
        try f.seedShared(identity)
        XCTAssertNil(try f.open().load(orCreate: f.initial).externalUserID)
        try f.local.delete()
        XCTAssertNil(try f.open().load(orCreate: f.initial).externalUserID)
    }

    func testInterruptedMigrationResumesWithoutChangingIDs() throws {
        let f = try migrationSetup()
        try f.seedShared(identity)
        f.backend.afterWrite = { [weak f] group in
            if group == "TEAM.app" { f?.backend.readErrors[group] = errSecInteractionNotAllowed }
        }
        XCTAssertThrowsError(try f.open().load(orCreate: f.initial))
        XCTAssertEqual(try f.shared.load(), identity)
        f.backend.readErrors.removeAll()
        f.backend.afterWrite = nil
        XCTAssertEqual(try f.open().load(orCreate: f.initial), identity)
    }

    func testFirstSharedReadErrorDoesNotOverwriteExistingUser() throws {
        let f = try migrationSetup()
        try f.seedShared(identity)
        f.backend.readErrors["group.notifly.org"] = errSecInteractionNotAllowed
        XCTAssertThrowsError(try f.open().load(orCreate: f.initial))
        XCTAssertNil(try f.local.load())
        f.backend.readErrors.removeAll()
        XCTAssertEqual(try f.open().load(orCreate: f.initial), identity)
    }

    func testNamedSuiteAndStandardMigrateOnlyMatchingDomain() throws {
        for named in [true, false] {
            let f = try migrationSetup()
            let source = named ? f.legacy : f.standard
            for (key, value) in legacyValues { source.set(value, forKey: key) }
            XCTAssertEqual(try f.open(group: false).load(orCreate: f.initial), identity)
            XCTAssertNil(source.string(forKey: "project_notifly_external_user_id"))
        }
    }

    func testConflictingLegacyDomainsRemainUntouched() throws {
        let f = try migrationSetup()
        for (key, value) in legacyValues {
            f.legacy.set(value, forKey: key)
            f.standard.set(value, forKey: key)
        }
        f.standard.set("other", forKey: "project_notifly_external_user_id")
        XCTAssertThrowsError(try f.open().load(orCreate: f.initial))
        XCTAssertNil(try f.local.load())
        assertLegacyPreserved(f.legacy)
        XCTAssertEqual(f.standard.string(forKey: "project_notifly_external_user_id"), "other")
    }

    func testLegacyDevicePriority() throws {
        let old = ScopedKeychainStub.Item(group: "TEAM.app", service: "", account: "app.notiflyUniqueDeviceId")
        let shared = StoredIdentity(projectID: "project", username: "org", deviceID: "D2", externalUserID: "B")
        let loggedOut = StoredIdentity(projectID: "project", username: "org", deviceID: "D4", externalUserID: nil)

        func seedUser(in defaults: UserDefaults, device: String? = "D3") {
            defaults.set("project", forKey: "project_notifly_project_id")
            defaults.set("A", forKey: "project_notifly_external_user_id")
            defaults.set(device, forKey: "project_notifly_deviceId")
        }

        func check(
            _ device: String, user: String?, readsOld: Bool, group: Bool = false,
            line: UInt = #line, prepare: (MigrationFixture) throws -> Void = { _ in }
        ) throws {
            let f = try migrationSetup()
            f.backend.items[old] = Data("D1".utf8)
            try prepare(f)
            let originalBytes = f.backend.items[old]
            let result = try f.open(group: group).load(orCreate: f.initial)
            XCTAssertEqual(result.deviceID, device, line: line)
            XCTAssertEqual(result.externalUserID, user, line: line)
            XCTAssertEqual(f.backend.readAccounts.contains(old.account), readsOld, line: line)
            XCTAssertEqual(f.backend.items[old], originalBytes, line: line)
            XCTAssertEqual(try f.local.load(), result, line: line)
        }

        try check("D1", user: nil, readsOld: true)
        try check("D1", user: nil, readsOld: true, group: true)
        try check("D1", user: "A", readsOld: true) { seedUser(in: $0.legacy, device: nil) }
        try check("D3", user: "A", readsOld: false) { seedUser(in: $0.legacy) }
        try check("D3", user: "A", readsOld: false) { seedUser(in: $0.standard) }
        try check("D2", user: "B", readsOld: false, group: true) {
            try $0.seedShared(shared)
            seedUser(in: $0.legacy)
        }
        try check("D4", user: nil, readsOld: false, group: true) {
            try $0.local.save(loggedOut)
            try $0.seedShared(shared)
            seedUser(in: $0.legacy)
        }
        try check("new-device", user: nil, readsOld: false) {
            $0.standard.set(true, forKey: $0.local.adoptionKey)
            seedUser(in: $0.legacy)
        }
        try check("new-device", user: nil, readsOld: true) { $0.backend.items[old] = nil }
    }

    func testLegacyDeviceReadFailureNeverAllocatesReplacement() throws {
        let old = ScopedKeychainStub.Item(group: "TEAM.app", service: "", account: "app.notiflyUniqueDeviceId")
        let duplicate = ScopedKeychainStub.Item(group: "TEAM.shared", service: "", account: old.account)
        let bytes = Data("D1".utf8)

        func check(line: UInt = #line, inject: (ScopedKeychainStub) -> Void) throws {
            let f = try migrationSetup()
            let store = try f.open(group: false)
            f.backend.items[old] = bytes
            inject(f.backend)
            let before = f.backend.items
            XCTAssertThrowsError(try store.load(orCreate: f.initial), line: line)
            XCTAssertEqual(f.backend.items, before, line: line)
            XCTAssertEqual(f.backend.writeCount, 0, line: line)
            XCTAssertFalse(f.standard.bool(forKey: f.local.adoptionKey), line: line)

            f.backend.readErrorsByAccount.removeAll()
            f.backend.items[duplicate] = nil
            f.backend.items[old] = bytes
            XCTAssertEqual(try store.load(orCreate: f.initial).deviceID, "D1", line: line)
        }

        try check { $0.readErrorsByAccount[old.account] = errSecInteractionNotAllowed }
        try check { $0.readErrorsByAccount[old.account] = errSecMissingEntitlement }
        try check { $0.items[duplicate] = Data("D2".utf8) }
        try check { $0.items[old] = Data() }
        try check { $0.items[old] = Data([0xff]) }
        try check { $0.items[old] = Data("  ".utf8) }
    }

    func testLegacyDeviceOnlyItemIsReadWithoutModification() throws {
        let f = try migrationSetup()
        let key = ScopedKeychainStub.Item(group: "TEAM.app", service: "", account: "app.notiflyUniqueDeviceId")
        f.backend.items[key] = Data("original-Device-한글".utf8)
        XCTAssertEqual(try f.open(group: false).load(orCreate: f.initial).deviceID, "original-Device-한글")
        XCTAssertEqual(f.backend.items[key], Data("original-Device-한글".utf8))
    }

    func testPublishedSnapshotNeverSeedsNewLocalIdentity() throws {
        let f = try migrationSetup()
        f.backend.items[.init(group: "group.notifly.org", service: "tech.notifly.identity", account: "project")] =
            Data(#"{"projectId":"project","username":"org","deviceId":"old","externalUserId":"A","publication":{}}"#.utf8)
        XCTAssertEqual(try f.open().load(orCreate: f.initial), f.initial)
    }

    func testBlankDeviceCannotBeAdoptedOrPublished() throws {
        for device in ["", " \t\n"] {
            let f = try migrationSetup()
            let invalid = StoredIdentity(projectID: "project", username: "org", deviceID: device, externalUserID: "A")
            try f.seedShared(invalid)
            XCTAssertThrowsError(try f.open().load(orCreate: f.initial))
            XCTAssertNil(try f.local.load())
            XCTAssertEqual(try f.shared.load(), invalid)
            try f.local.save(invalid)
            XCTAssertThrowsError(try f.open().load(orCreate: f.initial))
        }
    }

    func testFutureSnapshotWithoutLegacyFieldsIsPreserved() throws {
        let f = try migrationSetup()
        let item = ScopedKeychainStub.Item(group: "group.notifly.org", service: "tech.notifly.identity", account: "project")
        let data = Data(#"{"publication":{"schema":2},"identity":{"externalUserId":"A"}}"#.utf8)
        f.backend.items[item] = data
        try f.register(group: true)
        XCTAssertEqual(try NotiflyStore.loadIdentity(), f.initial)
        XCTAssertEqual(f.backend.items[item], data)
        try f.register(group: true, isExtension: true)
        XCTAssertThrowsError(try NotiflyStore.loadIdentity())
    }

    func testTwoAppsCannotBothClaimTheSameSnapshotDuringPublication() throws {
        for legacy in [false, true] {
            let f = try migrationSetup()
            if legacy { try f.seedShared(identity) }
            try f.register(group: true)
            var otherWasReady = false
            f.backend.beforeSharedUpdate = {
                do {
                    try f.register(group: true, bundle: "other.host")
                    _ = try NotiflyStore.loadIdentity()
                    let other = try SharedIdentityStore(
                        group: "group.notifly.org", projectID: "project", username: "org", keychain: f.backend,
                        host: IdentityHost(bundleID: "other.host", version: "1.0", build: "1"),
                        containerURL: f.container)
                    otherWasReady = try other.loadPublished() != nil
                } catch { XCTFail("Host must remain usable: \(error)") }
            }
            _ = try NotiflyStore.loadIdentity()
            XCTAssertFalse(otherWasReady)
            try f.register(group: true, isExtension: true)
            XCTAssertNotNil(try NotiflyStore.loadIdentity())
        }
    }
}

private struct IdentityFixture {

    let defaults: UserDefaults
    let backend: IdentityTestKeychain
    let keychain: Keychain<StoredIdentity>
    let store: IdentityStore
}

// The tested store serializes access; fixtures are inspected only after operations finish.
final class IdentityTestKeychain: KeychainProcessing {

    var data: Data?
    var readStatus: OSStatus?
    var writeStatus: OSStatus?
    var afterWrite: (() -> Void)?
    var onOperation: (() -> Void)?
    var writes = 0

    func copyMatching(_ query: [String: Any]) -> (OSStatus, AnyObject?) {
        onOperation?()
        if let readStatus = readStatus { return (readStatus, nil) }
        guard let data = data else { return (errSecItemNotFound, nil) }
        if query[kSecReturnAttributes as String] as? Bool == true {
            return (errSecSuccess, [[kSecAttrAccessGroup as String: "TEAM.app"]] as NSArray)
        }
        return (errSecSuccess, data as NSData)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        onOperation?()
        guard data == nil else { return errSecDuplicateItem }
        return write(attributes)
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        onOperation?()
        guard data != nil else { return errSecItemNotFound }
        return write(attributes)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        XCTFail("Identity migration must not delete Keychain items")
        return errSecUnimplemented
    }

    private func write(_ attributes: [String: Any]) -> OSStatus {
        if let writeStatus = writeStatus { return writeStatus }
        data = attributes[kSecValueData as String] as? Data
        writes += 1
        let callback = afterWrite
        afterWrite = nil
        callback?()
        return errSecSuccess
    }
}

final class MigrationFixture {
    let backend = ScopedKeychainStub()
    let initial = StoredIdentity(projectID: "project", username: "org", deviceID: "new-device", externalUserID: nil)
    let name = UUID().uuidString
    let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let legacy: UserDefaults
    let standard: UserDefaults
    let local: Keychain<StoredIdentity>
    let shared: Keychain<StoredIdentity>

    init() throws {
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: false)
        legacy = try XCTUnwrap(UserDefaults(suiteName: name + ".legacy"))
        standard = try XCTUnwrap(UserDefaults(suiteName: name + ".standard"))
        local = try Keychain(service: "tech.notifly.identity.local.v1.app.org", account: "project",
                             accessGroup: nil, keychain: backend)
        shared = try Keychain(service: "tech.notifly.identity", account: "project",
                              accessGroup: "group.notifly.org", keychain: backend)
    }

    func seedShared(_ value: StoredIdentity) throws {
        try shared.save(value)
    }

    func open(group: Bool = true) throws -> IdentityStore {
        let source = try group ? SharedIdentityStore(
            group: "group.notifly.org", projectID: "project", username: "org", keychain: backend) : nil
        return try IdentityStore(
            projectID: "project", defaults: legacy, keychain: local, username: "org", shared: source,
            migrationDefaults: standard, legacyDeviceID: { [backend] in
                try IdentityStore.legacyDeviceID(bundleID: "app", keychain: backend)
            })
    }

    func register(
        group: Bool, device: String = "new-device", bundle: String = "app", build: String = "1",
        isExtension: Bool = false
    ) throws {
        let scope = try IdentityStorageScope(bundleID: bundle, projectID: "project", username: "org") { _ in
            group ? self.container : nil
        }
        NotiflyStore.register(
            projectId: "project", org: "org", isExtension: isExtension, defaults: legacy,
            keychain: backend, newDeviceID: device, scope: scope,
            host: IdentityHost(bundleID: bundle, version: "1.0", build: build), standard: standard)
    }

    func clear() {
        try? FileManager.default.removeItem(at: container)
        legacy.removePersistentDomain(forName: name + ".legacy")
        standard.removePersistentDomain(forName: name + ".standard")
    }
}
