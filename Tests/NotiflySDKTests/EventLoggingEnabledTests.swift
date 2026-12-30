import Combine
import Security
import XCTest
@testable import notifly_sdk

@available(iOSApplicationExtension, unavailable)
final class EventLoggingEnabledTests: XCTestCase {
    private var subscriptions = Set<AnyCancellable>()
    private var customNames: [String] = []
    private var internalNames: [String] = []
    private var uploads: [TrackingData] = []
    private var uploadExpectation: XCTestExpectation?

    override func tearDown() {
        Notifly.setEventLoggingEnabled(true)
        subscriptions.removeAll()
        URLProtocol.unregisterClass(EventLoggingURLProtocol.self)
        EventLoggingURLProtocol.handleRecord = nil
        super.tearDown()
    }

    func testSetterIsAvailableToObjectiveC() {
        XCTAssertTrue(Notifly.responds(to: NSSelectorFromString("setEventLoggingEnabled:")))
    }

    func testDefaultUploadsCustomEvents() throws {
        _ = try setupSDK()
        Notifly.trackEvent(eventName: "default")
        drainWorker()
        XCTAssertEqual(uploads.map(\.name), ["default"])
        XCTAssertEqual(uploads.map(\.is_internal_event), [false])
    }

    func testDisabledBeforeSetupSurvivesUserChange() throws {
        Notifly.setEventLoggingEnabled(false)
        let sdk = try setupSDK()
        sdk.invalidateSSE()
        Notifly.trackEvent(eventName: "anonymous")
        Notifly.setUserId(userId: "member")
        drainWorker()
        XCTAssertEqual(sdk.userManager.externalUserID, "member")
        Notifly.trackEvent(eventName: "signed_in")
        drainWorker()

        XCTAssertTrue(customNames.isEmpty)
        XCTAssertEqual(internalNames, ["set_user_properties"])
        XCTAssertEqual(uploads.map(\.name), ["set_user_properties"])
    }

    func testPolicyIsCapturedBeforeWorkerRuns() throws {
        try verifyQueuedEvents(enabledAtRelease: false)
    }

    func testPolicyIsCapturedBeforeWorkerRunsAfterReenabling() throws {
        try verifyQueuedEvents(enabledAtRelease: true)
    }

    private func verifyQueuedEvents(enabledAtRelease: Bool) throws {
        let sdk = try setupSDK()
        let started = expectation(description: "Worker is paused")
        var releaseWorker: (() -> Void)?
        Notifly.asyncWorker.addTask { finish in
            releaseWorker = finish
            started.fulfill()
        }
        wait(for: [started], timeout: 2)
        Notifly.trackEvent(eventName: "A")
        Notifly.setEventLoggingEnabled(false)
        Notifly.trackEvent(eventName: "B")
        Notifly.setEventLoggingEnabled(true)
        Notifly.trackEvent(eventName: "C")
        Notifly.setEventLoggingEnabled(enabledAtRelease)
        try XCTUnwrap(releaseWorker)()
        drainWorker()

        XCTAssertEqual(customNames, ["A", "C"])
        let counts = sdk.inAppMessageManager.userStateManager.eventData.eventCounts.values
        XCTAssertEqual(counts.map(\.name).sorted(), ["A", "B", "C"])
        XCTAssertEqual(counts.map(\.count), [1, 1, 1])

        Notifly.setEventLoggingEnabled(false)
        sdk.trackingManager.trackInternalEvent(eventName: "session_start", eventParams: nil)
        drainWorker()
        XCTAssertEqual(internalNames, ["session_start"])
        XCTAssertEqual(uploads.filter { !$0.is_internal_event }.map(\.name).sorted(), ["A", "C"])
        XCTAssertEqual(uploads.filter(\.is_internal_event).map(\.name), ["session_start"])
    }

    func testDisabledEventFinishesWorkerAfterLocalEvaluation() throws {
        let sdk = try setupSDK()
        let manager = sdk.inAppMessageManager
        manager.userStateManager.campaignData = CampaignData(from: [[
            "id": "english-popup", "channel": "in-app-message", "status": 1, "testing": false,
            "updated_at": "2026-11-30T00:00:00Z", "delay": 60,
            "segment_type": "condition", "segment_info": ["groups": []],
            "message": [
                "html_url": "https://example.com/popup",
                "modal_properties": ["template_name": "popup"]
            ],
            "triggering_conditions": [[["type": "event_name", "operator": "=", "operand": "content_viewed"]]],
            "triggering_event_filters": [[[
                "key": "category", "operator": "=", "value_type": "TEXT", "value": "english"
            ]]],
            "cancellation_conditions": [[["type": "event_name", "operator": "=", "operand": "cancel"]]]
        ]])
        defer { manager.descheduleInAppMessage(campaignId: "english-popup") }
        Notifly.setEventLoggingEnabled(false)
        for category in ["math", "english"] {
            Notifly.trackEvent(
                eventName: "content_viewed",
                eventParams: ["category": category],
                segmentationEventParamKeys: ["category"]
            )
            drainWorker()
            XCTAssertEqual(manager.getScheduledCampaignIds(), category == "english" ? ["english-popup"] : [])
        }
        Notifly.trackEvent(eventName: "cancel")
        drainWorker()
        XCTAssertTrue(manager.getScheduledCampaignIds().isEmpty)
        let counts = manager.userStateManager.eventData.eventCounts.values
        XCTAssertEqual(counts.map(\.name).sorted(), ["cancel", "content_viewed", "content_viewed"])
        XCTAssertEqual(counts.compactMap { $0.eventParams["category"] as? String }.sorted(), ["english", "math"])
        XCTAssertEqual(counts.map(\.count), [1, 1, 1])
        XCTAssertTrue(customNames.isEmpty)
        XCTAssertTrue(uploads.isEmpty)
    }

    func testInternalUploadsDoNotIncludeDisabledCustomEvent() throws {
        let sdk = try setupSDK()
        let tracker = sdk.trackingManager
        Notifly.setEventLoggingEnabled(false)
        Notifly.trackEvent(eventName: "content_viewed", eventParams: ["category": "english"])
        Notifly.setUserProperties(userProperties: ["tier": "gold"])
        tracker.trackSetDevicePropertiesInternalEvent(properties: ["device": "test"])
        tracker.trackPushClickInternalEvent(pushData: ["campaign_id": "push"], clickStatus: "clicked")
        tracker.trackInternalEvent(eventName: "in_app_message_show", eventParams: ["campaign_id": "popup"])
        tracker.trackInternalEvent(eventName: "main_button_click", eventParams: ["campaign_id": "popup"])
        drainWorker()

        XCTAssertTrue(customNames.isEmpty)
        XCTAssertEqual(uploads.map(\.name).sorted(), [
            "in_app_message_show", "main_button_click", "push_click", "set_device_properties", "set_user_properties"
        ])
        XCTAssertTrue(uploads.allSatisfy(\.is_internal_event))
        let body = try XCTUnwrap(String(data: JSONEncoder().encode(uploads), encoding: .utf8))
        XCTAssertFalse(body.contains("content_viewed"))
        XCTAssertFalse(body.contains("english"))
    }

    func testReenablingOnlyUploadsNewEventsAndPreservesRetries() throws {
        _ = try setupSDK()
        Notifly.setEventLoggingEnabled(false)
        Notifly.trackEvent(eventName: "blocked")
        drainWorker()
        XCTAssertTrue(customNames.isEmpty)
        XCTAssertTrue(uploads.isEmpty)

        Notifly.setEventLoggingEnabled(true)
        Notifly.trackEvent(eventName: "offline")
        drainWorker()
        Notifly.trackEvent(eventName: "expired")
        Notifly.setEventLoggingEnabled(false)
        drainWorker(retries: 1)
        Notifly.setEventLoggingEnabled(true)
        Notifly.trackEvent(eventName: "purchase")
        drainWorker(retries: 1)
        XCTAssertEqual(customNames, ["offline", "expired", "purchase"])
        XCTAssertEqual(uploads.map(\.name), ["offline", "expired", "expired", "purchase"])
        XCTAssertEqual(Set(uploads.filter { $0.name == "expired" }.map(\.id)).count, 1)
    }


    func testCoreEventsWithNoAppGroup() throws {
        let backend = ScopedKeychainStub()
        backend.readErrors["group.notifly.sdk-user"] = errSecMissingEntitlement
        backend.writeErrors["group.notifly.sdk-user"] = errSecMissingEntitlement
        let sdk = try setupSDK(keychain: backend)
        sdk.invalidateSSE()
        var syncURL: URL?
        EventLoggingURLProtocol.handleSync = { syncURL = $0 }
        defer { EventLoggingURLProtocol.handleSync = nil }
        Notifly.setUserId(userId: "B")
        drainWorker()
        let userID = try XCTUnwrap(Notifly.getNotiflyUserId())
        XCTAssertEqual(sdk.userManager.externalUserID, "B")
        let deviceID = try XCTUnwrap(AppHelper.getNotiflyDeviceID())
        XCTAssertEqual(syncURL?.lastPathComponent, userID)
        XCTAssertTrue(syncURL?.query?.contains("deviceId=\(deviceID)") == true)
        let stream = ProviderBuilder()
        stream.enqueueOpen()
        let opened = expectation(description: "SSE uses the migrated identity")
        let client = SSEClient(
            projectId: sdk.projectId, notiflyUserId: userID, deviceId: deviceID,
            tokenProvider: { "test-token" }, streamLineProvider: stream.makeProvider())
        client.onState = { if $0 == .open { opened.fulfill() } }
        client.connect()
        wait(for: [opened], timeout: 3)
        client.disconnect()
        let request = try XCTUnwrap(stream.capturedRequestsSnapshot.first?.url)
        XCTAssertTrue(request.path.hasSuffix("/users/\(userID)/streams"))
        XCTAssertEqual(request.query, "deviceId=\(deviceID)")
        uploads.removeAll()
        internalNames.removeAll()
        customNames.removeAll()
        sdk.notificationsManager.registerFCMToken(token: "test-fcm")
        Notifly.trackEvent(eventName: "custom_test")
        sdk.trackingManager.trackPushClickInternalEvent(pushData: ["campaign_id": "test"], clickStatus: "clicked")
        sdk.trackingManager.trackInternalEvent(eventName: "session_start", eventParams: nil)
        Notifly.setUserProperties(userProperties: ["tier": "gold"])
        drainWorker()
        XCTAssertEqual(uploads.map(\.name).sorted(), [
            "custom_test", "push_click", "session_start", "set_device_properties", "set_user_properties"
        ])
        XCTAssertTrue(uploads.allSatisfy { $0.external_user_id == "B" && $0.notifly_user_id == userID })
        XCTAssertEqual(uploads.first { $0.name == "set_device_properties" }?.device_token, "test-fcm")
    }

    private func setupSDK(keychain: KeychainProcessing = IdentityTestKeychain()) throws -> Notifly {
        let suite = "tech.notifly.event-logging-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let project = "0123456789abcdef0123456789abcdef"
        NotiflyStore.register(
            projectId: project,
            org: "sdk-user",
            defaults: defaults,
            keychain: keychain,
            newDeviceID: "test-device",
            scope: try IdentityStorageScope(bundleID: "test.app", projectID: project, username: "sdk-user") { _ in nil }
        )
        EventLoggingURLProtocol.handleRecord = { [weak self] record in
            guard let self else { throw URLError(.cancelled) }
            let firstAttempt = !uploads.contains { $0.id == record.id }
            uploads.append(record)
            uploadExpectation?.fulfill()
            if record.name == "offline" || record.name == "blocked" {
                throw URLError(.notConnectedToInternet)
            }
            if record.name == "expired" && firstAttempt {
                return #"{"message":"The incoming token has expired"}"#
            }
            return "{}"
        }
        XCTAssertTrue(URLProtocol.registerClass(EventLoggingURLProtocol.self))
        // SwiftPM runs without a host app. Skip system push registration and APNs retries.
        Notifly.setup(projectId: project, username: "sdk-user", password: "test", configureNotifications: { _ in })
        addTeardownBlock { Notifly.replaceMain { nil } }
        let sdk = try Notifly.main
        let ready = expectation(description: "Stub authorization completed")
        sdk.auth.authorizationPub.sink(receiveCompletion: { _ in }, receiveValue: { _ in ready.fulfill() })
            .store(in: &subscriptions)
        wait(for: [ready], timeout: 2)

        let tracker = sdk.trackingManager
        tracker.eventRequestPayloadPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in self?.customNames.append(contentsOf: Self.names(event)) }
            .store(in: &subscriptions)
        tracker.internalEventRequestPayloadPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in self?.internalNames.append(contentsOf: Self.names(event)) }
            .store(in: &subscriptions)
        return sdk
    }

    private static func names(_ event: TrackingEvent) -> [String] {
        event.records.map { record in
            NotiflyAnyCodable.parseJsonString(record.data ?? "")?["name"] as? String ?? "<invalid>"
        }
    }

    private func drainWorker(retries: Int = 0) {
        let finished = expectation(description: "Next worker task completed")
        Notifly.asyncWorker.addTask { finish in
            finish()
            DispatchQueue.main.async { finished.fulfill() }
        }
        wait(for: [finished], timeout: 2)

        // Wait for every published record, including unexpected ones, before switching fixtures.
        let pending = customNames.count + internalNames.count + retries - uploads.count
        guard pending > 0 else { return }
        let received = expectation(description: "Receive outstanding tracking requests")
        received.expectedFulfillmentCount = pending
        received.assertForOverFulfill = false
        uploadExpectation = received
        wait(for: [received], timeout: 2)
        uploadExpectation = nil
    }
}

final class EventLoggingURLProtocol: URLProtocol {
    static var handleSync: ((URL) -> Void)?
    static var handleRecord: ((TrackingData) throws -> String)?

    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".notifly.tech") == true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        DispatchQueue.main.async { [self] in
            do {
                let url = try XCTUnwrap(request.url)
                let body: String
                switch url.path {
                case "/authorize":
                    body = #"{"data":"test-token"}"#
                case "/records":
                    let stream = try XCTUnwrap(request.httpBodyStream ?? request.httpBody.map(InputStream.init(data:)))
                    stream.open()
                    defer { stream.close() }
                    let payload = try JSONSerialization.jsonObject(with: stream) as? [String: Any]
                    let records = try XCTUnwrap(payload?["records"] as? [[String: String]])
                    XCTAssertEqual(records.count, 1)
                    let raw = try XCTUnwrap(records.first?["data"])
                    let record = try JSONDecoder().decode(TrackingData.self, from: Data(raw.utf8))
                    body = try XCTUnwrap(Self.handleRecord)(record)
                default:
                    XCTAssertTrue(url.path.hasPrefix("/user-state/"))
                    Self.handleSync?(url)
                    body = "{}"
                }
                let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() {}
}
