import XCTest
@testable import notifly_sdk

class PushClickURLHandlerTests: XCTestCase {

    private let url = URL(string: "https://example.invalid/event?country=KR")!
    private var pushData: [AnyHashable: Any] {
        ["url": url.absoluteString, "campaign_id": "campaign"]
    }

    override func tearDown() {
        Notifly.setPushClickURLHandler(handler: nil)
        super.tearDown()
    }

    func testHandledURLSkipsOpeningAndTracksOnce() {
        let callingThread = Thread.current
        var handlerCalls = 0
        var tracks = 0
        Notifly.setPushClickURLHandler { url, pushData in
            XCTAssertTrue(Thread.current === callingThread)
            XCTAssertEqual(url, self.url)
            XCTAssertEqual(pushData["campaign_id"] as? String, "campaign")
            handlerCalls += 1
            return true
        }

        NotificationsManager.handlePushClickURL(
            pushData: pushData,
            track: { tracks += 1 },
            open: { _, _ in XCTFail("The app accepted the URL") }
        )

        XCTAssertEqual(handlerCalls, 1)
        XCTAssertEqual(tracks, 1)
    }

    func testDeclinedAndUnregisteredURLsTrackAfterDefaultOpening() {
        var handlerCalls = 0
        let decline: PushClickURLHandler = { _, _ in
            handlerCalls += 1
            return false
        }
        let handlers: [PushClickURLHandler?] = [decline, nil]
        for handler in handlers {
            Notifly.setPushClickURLHandler(handler: handler)

            var tracks = 0
            var openingCompletion: (() -> Void)?
            NotificationsManager.handlePushClickURL(
                pushData: pushData,
                track: { tracks += 1 },
                open: { url, completion in
                    XCTAssertEqual(url, self.url)
                    openingCompletion = completion
                }
            )

            XCTAssertEqual(tracks, 0)
            XCTAssertNotNil(openingCompletion)
            openingCompletion?()
            XCTAssertEqual(tracks, 1)
        }
        XCTAssertEqual(handlerCalls, 1)
    }

    func testMissingURLTracksWithoutCallingTheHandler() {
        Notifly.setPushClickURLHandler { _, _ in
            XCTFail("The push has no URL")
            return true
        }

        var tracks = 0
        NotificationsManager.handlePushClickURL(
            pushData: [:],
            track: { tracks += 1 },
            open: { _, _ in XCTFail("The push has no URL") }
        )

        XCTAssertEqual(tracks, 1)
    }
}
