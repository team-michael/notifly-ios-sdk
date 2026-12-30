import Security
import UIKit
import UserNotifications
import XCTest
@testable import notifly_sdk

final class NotificationIdentityTests: XCTestCase {
    private var fixture: MigrationFixture!
    private var records = [TrackingData]()

    override func setUpWithError() throws {
        fixture = try MigrationFixture()
        try fixture.register(group: true)
        NotiflyStore.password = "org"
        // Exercise delivery without queuing background authorization on a busy simulator.
        NotiflyStore.authToken = "test-token"
        try NotiflyStore.setExternalUserID("B")
        XCTAssertTrue(URLProtocol.registerClass(EventLoggingURLProtocol.self))
    }

    override func tearDown() {
        URLProtocol.unregisterClass(EventLoggingURLProtocol.self)
        EventLoggingURLProtocol.handleRecord = nil
        fixture?.clear()
    }

    func testReadySnapshotTracksOnce() throws {
        try fixture.register(group: true, isExtension: true)
        try receive(user: "7111a1723db95d2dae29057423f39ed1", tracks: true)
        XCTAssertEqual(records.map(\.name), ["push_delivered"])
        XCTAssertEqual(records.first?.external_user_id, "B")
        XCTAssertEqual(records.first?.notifly_user_id, "7111a1723db95d2dae29057423f39ed1")
    }

    func testLegacyExtensionHashIsPreservedWhenPayloadHasNoUser() throws {
        try fixture.register(group: true, isExtension: true)
        try receive(tracks: true)
        XCTAssertEqual(records.first?.notifly_user_id, "3002522EF35A5EA9B07D075980A9AE4F")
    }

    func testPayloadCannotPairUserAWithExternalB() throws {
        try fixture.register(group: true, isExtension: true)
        try receive(user: "4c92bbe31a2559cc9220e8668ed66ceb", tracks: false)
    }

    func testMalformedRecipientCannotFallBackToCurrentUser() throws {
        try fixture.register(group: true, isExtension: true)
        try receive(user: 123, tracks: false)
        try receive(user: NSNull(), tracks: false)
    }

    func testOldBuildAndForeignHostCannotTrack() throws {
        try fixture.register(group: true, build: "2", isExtension: true)
        try receive(tracks: false)
        try fixture.register(group: true, bundle: "other.app", isExtension: true)
        try receive(tracks: false)
    }

    func testMissingOrPendingSnapshotStillReturnsAttachment() throws {
        fixture.backend.afterWrite = { [weak self] group in
            if group == "TEAM.app" { self?.fixture.backend.writeErrors["group.notifly.org"] = errSecInteractionNotAllowed }
        }
        try NotiflyStore.setExternalUserID(nil)
        XCTAssertNil(try XCTUnwrap(fixture.local.load()).externalUserID)
        try fixture.register(group: true, isExtension: true)
        try receive(tracks: false)
        try fixture.register(group: false, isExtension: true)
        try receive(tracks: false)
    }

    func testFailedInvalidationAndPublicationCannotTrackPreviousUser() throws {
        fixture.backend.writeErrors["group.notifly.org"] = errSecInteractionNotAllowed
        try NotiflyStore.setExternalUserID("A")
        XCTAssertEqual(try fixture.local.load()?.externalUserID, "A")
        XCTAssertEqual(try fixture.shared.load()?.externalUserID, "B")

        fixture.backend.writeErrors.removeAll()
        try fixture.register(group: true, isExtension: true)
        try receive(user: "7111a1723db95d2dae29057423f39ed1", tracks: false)
        try receive(tracks: false)

        try fixture.register(group: true)
        XCTAssertEqual(try NotiflyStore.loadIdentity().externalUserID, "A")
        try fixture.register(group: true, isExtension: true)
        try receive(user: "4c92bbe31a2559cc9220e8668ed66ceb", tracks: true)
        XCTAssertEqual(records.map(\.external_user_id), ["A"])
    }

    func testFailedPublicationAfterLocalLossCannotDeliverAsPreviousUser() throws {
        try fixture.local.delete()
        fixture.backend.writeErrors["group.notifly.org"] = errSecInteractionNotAllowed
        try fixture.register(group: true, device: "replacement")
        let current = try NotiflyStore.loadIdentity()
        XCTAssertEqual(current.deviceID, "replacement")
        XCTAssertNil(current.externalUserID)
        fixture.backend.writeErrors.removeAll()

        try fixture.register(group: true, isExtension: true)
        XCTAssertThrowsError(try NotiflyStore.loadIdentity())
        try receive(user: "7111a1723db95d2dae29057423f39ed1", tracks: false)
        try receive(tracks: false)

        try fixture.register(group: true)
        XCTAssertEqual(try NotiflyStore.loadIdentity(), current)
        try fixture.register(group: true, isExtension: true)
        XCTAssertEqual(try NotiflyStore.loadIdentity(), current)
    }

    func testSharedReadFailureDuringLogoutBlocksStaleDeliveryAfterUnlock() throws {
        fixture.backend.readErrors["group.notifly.org"] = errSecInteractionNotAllowed
        try NotiflyStore.setExternalUserID(nil)
        XCTAssertNil(try XCTUnwrap(fixture.local.load()).externalUserID)
        fixture.backend.readErrors.removeAll()

        try fixture.register(group: true, isExtension: true)
        XCTAssertThrowsError(try NotiflyStore.loadIdentity())
        try receive(tracks: false)
        try fixture.register(group: true)
        XCTAssertNil(try NotiflyStore.loadIdentity().externalUserID)
        try fixture.register(group: true, isExtension: true)
        XCTAssertNil(try NotiflyStore.loadIdentity().externalUserID)
    }

    func testFailedLocalAndSharedChangeCanRepublishUnchangedUser() throws {
        fixture.backend.writeErrors = [
            "group.notifly.org": errSecInteractionNotAllowed,
            "TEAM.app": errSecInteractionNotAllowed
        ]
        XCTAssertThrowsError(try NotiflyStore.setExternalUserID("A"))
        fixture.backend.writeErrors.removeAll()
        try fixture.register(group: true)
        XCTAssertEqual(try NotiflyStore.loadIdentity().externalUserID, "B")
        try fixture.register(group: true, isExtension: true)
        XCTAssertEqual(try NotiflyStore.loadIdentity().externalUserID, "B")
    }

    func testLockedSharedStorageAndMissingCredentialsSkipTracking() throws {
        try fixture.register(group: true, isExtension: true)
        fixture.backend.readErrors["group.notifly.org"] = errSecInteractionNotAllowed
        try receive(tracks: false)
        fixture.backend.readErrors.removeAll()
        NotiflyStore.password = nil
        try receive(tracks: false)
    }

    private func receive(user: Any? = nil, tracks: Bool) throws {
        let writes = fixture.backend.writeCount
        let tracking = expectation(description: "delivery request")
        tracking.isInverted = !tracks
        EventLoggingURLProtocol.handleRecord = { [weak self] record in
            self?.records.append(record)
            tracking.fulfill()
            return "{}"
        }
        let content = UNMutableNotificationContent()
        content.body = "test notification"
        content.userInfo = ["notifly_message_type": "push-notification", "campaign_id": "test"]
        content.userInfo["notifly_user_id"] = user
        let image = UIGraphicsImageRenderer(size: CGSize(width: 5, height: 5)).pngData { _ in }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try image.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let attachment = ["attachment_type": "image", "file_extension": "png", "url": file.absoluteString]
        content.userInfo["notifly_attachment"] = String(data: try JSONEncoder().encode(attachment), encoding: .utf8)
        let request = UNNotificationRequest(identifier: "test", content: content, trigger: nil)
        let returned = expectation(description: "notification returned")
        NotiflyNotificationServiceExtension().didReceive(request) { result in
            XCTAssertEqual(result.body, "test notification")
            XCTAssertEqual(result.attachments.count, 1)
            returned.fulfill()
        }
        if tracks {
            wait(for: [returned, tracking], timeout: 30)
        }
        else {
            wait(for: [returned], timeout: 15)
            wait(for: [tracking], timeout: 0.15)
        }
        if !tracks { XCTAssertTrue(records.isEmpty) }
        XCTAssertEqual(fixture.backend.writeCount, writes)
    }
}
