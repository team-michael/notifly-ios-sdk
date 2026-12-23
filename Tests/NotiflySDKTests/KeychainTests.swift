import Foundation
import Security
import XCTest
@testable import notifly_sdk

final class KeychainTests: XCTestCase {

    func testMissingItemIsDistinctFromAccessFailure() throws {
        let backend = StubKeychain()
        let store = try makeStore(backend)
        XCTAssertNil(try store.load())

        for status in [errSecInteractionNotAllowed, errSecMissingEntitlement] {
            backend.readResult = (status, nil)
            XCTAssertThrowsError(try store.load()) { error in
                XCTAssertEqual(error as? KeychainError, .status(status))
            }
        }
    }

    func testLoadDecodesCallerDefinedModelAndUsesExactNamespace() throws {
        let backend = StubKeychain()
        let expected = SampleValue(name: "한글", count: 3)
        backend.readResult = (errSecSuccess, try JSONEncoder().encode(expected) as NSData)
        let store = try makeStore(backend)

        XCTAssertEqual(try store.load(), expected)
        let query = try XCTUnwrap(backend.queries.last)
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "test.service")
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, "test.account")
        XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, "group.test")
        XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(query[kSecReturnData as String] as? Bool, true)
        XCTAssertEqual(query[kSecMatchLimit as String] as? String, kSecMatchLimitOne as String)
    }

    func testInvalidDataDoesNotBecomeMissing() throws {
        let backend = StubKeychain()
        let store = try makeStore(backend)
        backend.readResult = (errSecSuccess, nil)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? KeychainError, .invalidData)
        }

        backend.readResult = (errSecSuccess, Data("invalid JSON".utf8) as NSData)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertTrue(error is DecodingError)
        }
        XCTAssertEqual(backend.operations, ["read", "read"])
    }

    func testSaveEncodesBeforeAddingWithDeviceOnlyProtection() throws {
        let backend = StubKeychain()
        let store = try makeStore(backend)
        let expected = SampleValue(name: "new", count: 1)
        try store.save(expected)

        XCTAssertEqual(backend.operations, ["update", "add"])
        let item = try XCTUnwrap(backend.addedItem)
        let data = try XCTUnwrap(item[kSecValueData as String] as? Data)
        XCTAssertEqual(try JSONDecoder().decode(SampleValue.self, from: data), expected)
        XCTAssertEqual(
            item[kSecAttrAccessible as String] as? String,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
        XCTAssertEqual(item[kSecAttrAccessGroup as String] as? String, "group.test")
        XCTAssertEqual(item[kSecAttrSynchronizable as String] as? Bool, false)
    }

    func testSaveUpdatesExistingItemWithoutDeletingIt() throws {
        let backend = StubKeychain()
        backend.updateResults = [errSecSuccess]
        try makeStore(backend).save(SampleValue(name: "updated", count: 2))

        XCTAssertEqual(backend.operations, ["update"])
        let data = try XCTUnwrap(backend.updatedAttributes?[kSecValueData as String] as? Data)
        XCTAssertEqual(
            try JSONDecoder().decode(SampleValue.self, from: data),
            SampleValue(name: "updated", count: 2)
        )
    }

    func testDuplicateCreationRetriesUpdateOnceAndPropagatesFailure() throws {
        for finalStatus in [errSecSuccess, errSecInteractionNotAllowed] {
            let backend = StubKeychain()
            backend.updateResults = [errSecItemNotFound, finalStatus]
            backend.addResult = errSecDuplicateItem
            let store = try makeStore(backend)

            if finalStatus == errSecSuccess {
                XCTAssertNoThrow(try store.save(SampleValue(name: "value", count: 1)))
            } else {
                XCTAssertThrowsError(try store.save(SampleValue(name: "value", count: 1))) { error in
                    XCTAssertEqual(error as? KeychainError, .status(finalStatus))
                }
            }
            XCTAssertEqual(backend.operations, ["update", "add", "update"])
        }
    }

    func testWriteFailuresArePropagatedWithoutDeletingItems() throws {
        let backend = StubKeychain()
        let store = try makeStore(backend)
        backend.updateResults = [errSecInteractionNotAllowed]
        XCTAssertThrowsError(try store.save(SampleValue(name: "value", count: 1))) { error in
            XCTAssertEqual(error as? KeychainError, .status(errSecInteractionNotAllowed))
        }
        XCTAssertEqual(backend.operations, ["update"])

        backend.addResult = errSecMissingEntitlement
        XCTAssertThrowsError(try store.save(SampleValue(name: "value", count: 1))) { error in
            XCTAssertEqual(error as? KeychainError, .status(errSecMissingEntitlement))
        }
        XCTAssertEqual(backend.operations, ["update", "update", "add"])
    }

    func testEncodingFailureDoesNotTouchKeychain() throws {
        let backend = StubKeychain()
        let store = try Keychain<FailingValue>(
            service: "test", account: "test", accessGroup: "group.test", keychain: backend
        )
        XCTAssertThrowsError(try store.save(FailingValue())) { error in
            XCTAssertTrue(error is EncodingError)
        }
        XCTAssertTrue(backend.operations.isEmpty)
    }

    func testDeleteAcceptsMissingItemAndPropagatesAccessFailure() throws {
        let backend = StubKeychain()
        let store = try makeStore(backend)
        for status in [errSecSuccess, errSecItemNotFound] {
            backend.deleteResult = status
            XCTAssertNoThrow(try store.delete())
        }
        backend.deleteResult = errSecMissingEntitlement
        XCTAssertThrowsError(try store.delete()) { error in
            XCTAssertEqual(error as? KeychainError, .status(errSecMissingEntitlement))
        }
        let query = try XCTUnwrap(backend.queries.last)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "test.service")
        XCTAssertEqual(query[kSecAttrAccount as String] as? String, "test.account")
        XCTAssertEqual(query[kSecAttrAccessGroup as String] as? String, "group.test")
    }

    func testEmptyNamespaceIsRejectedBeforeAccessingKeychain() throws {
        let backend = StubKeychain()
        XCTAssertThrowsError(
            try Keychain<SampleValue>(
                service: " ", account: "test", accessGroup: "group.test", keychain: backend
            )
        )
        XCTAssertThrowsError(
            try Keychain<SampleValue>(
                service: "test", account: "", accessGroup: "group.test", keychain: backend
            )
        )
        XCTAssertThrowsError(
            try Keychain<SampleValue>(
                service: "test", account: "test", accessGroup: " ", keychain: backend
            )
        )
        XCTAssertTrue(backend.operations.isEmpty)
    }


    func testDefaultAndSharedItemsAreIndependent() throws {
        let backend = ScopedKeychainStub()
        backend.defaultGroup = "TEAM.shared"
        let scope = try IdentityStorageScope(bundleID: "com.example.app", projectID: "project", username: "org") {
            XCTAssertEqual($0, "group.notifly.org")
            return nil
        }
        XCTAssertNil(scope.sharedGroup)
        let local = try Keychain<String>(
            service: scope.localService, account: scope.account, accessGroup: nil, keychain: backend)
        let shared = try Keychain<String>(
            service: "tech.notifly.identity", account: "project", accessGroup: "group.notifly.org", keychain: backend)
        try shared.save("A")
        XCTAssertNil(try local.load())
        try local.save("B")
        try local.save("C")
        XCTAssertEqual(try local.load(), "C")
        XCTAssertEqual(try shared.load(), "A")
        XCTAssertNotNil(backend.items[.init(
            group: "TEAM.shared", service: "tech.notifly.identity.local.v1.com.example.app.org", account: "project")])
        try local.delete()
        XCTAssertNil(try local.load())
        XCTAssertEqual(try shared.load(), "A")
    }

    func testAmbiguousDefaultLookupDoesNotMutate() throws {
        let backend = ScopedKeychainStub()
        for group in ["TEAM.one", "TEAM.two"] {
            backend.items[.init(group: group, service: "local", account: "p")] = Data()
        }
        let local = try Keychain<String>(service: "local", account: "p", accessGroup: nil, keychain: backend)
        XCTAssertThrowsError(try local.load())
        XCTAssertThrowsError(try local.save("B"))
        XCTAssertThrowsError(try local.delete())
        XCTAssertEqual(backend.writeCount, 0)
        XCTAssertEqual(backend.items.count, 2)
    }

    func testScopeSeparatesDottedOrganizationsAndApplications() throws {
        let a = try IdentityStorageScope(bundleID: "app.one", projectID: "p", username: "org") { _ in nil }
        let b = try IdentityStorageScope(bundleID: "app", projectID: "p", username: "one.org") {
            $0 == "group.notifly.one.org" ? URL(fileURLWithPath: "/test") : nil
        }
        XCTAssertNotEqual(a.localService, b.localService)
        XCTAssertEqual(b.sharedGroup, "group.notifly.one.org")
    }

    private func makeStore(_ backend: StubKeychain) throws -> Keychain<SampleValue> {
        try Keychain(
            service: "test.service",
            account: "test.account",
            accessGroup: "group.test",
            keychain: backend
        )
    }
}

private struct SampleValue: Codable, Equatable {

    let name: String
    let count: Int
}

private struct FailingValue: Codable {

    func encode(to encoder: Encoder) throws {
        throw EncodingError.invalidValue(
            self,
            EncodingError.Context(codingPath: encoder.codingPath, debugDescription: "Test failure")
        )
    }
}

private final class StubKeychain: KeychainProcessing {

    var readResult: (OSStatus, AnyObject?) = (errSecItemNotFound, nil)
    var updateResults: [OSStatus] = []
    var addResult = errSecSuccess
    var deleteResult = errSecSuccess
    var operations: [String] = []
    var queries: [[String: Any]] = []
    var addedItem: [String: Any]?
    var updatedAttributes: [String: Any]?

    func copyMatching(_ query: [String: Any]) -> (OSStatus, AnyObject?) {
        operations.append("read")
        queries.append(query)
        return readResult
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        operations.append("add")
        addedItem = attributes
        return addResult
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        operations.append("update")
        queries.append(query)
        updatedAttributes = attributes
        return updateResults.isEmpty ? errSecItemNotFound : updateResults.removeFirst()
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        operations.append("delete")
        queries.append(query)
        return deleteResult
    }
}
