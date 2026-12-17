import XCTest
import notifly_sdk

final class InitializationAPITests: XCTestCase {

    func testBothInitializerSelectorsAreAvailableToObjectiveC() {
        XCTAssertTrue(Notifly.responds(to: NSSelectorFromString("initializeWithProjectId:username:")))
        XCTAssertTrue(Notifly.responds(to: NSSelectorFromString("initializeWithProjectId:username:password:")))
    }
}
