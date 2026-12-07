import XCTest
@testable import SwiftPOS

final class SecretsTests: XCTestCase {
    func testMissingWeakOrWellKnownPasswordsAreRejected() {
        XCTAssertFalse(SecretsPolicy.isAcceptable(nil))
        XCTAssertFalse(SecretsPolicy.isAcceptable(""))
        XCTAssertFalse(SecretsPolicy.isAcceptable("short1"))
        XCTAssertFalse(SecretsPolicy.isAcceptable("admin123"))
        XCTAssertFalse(SecretsPolicy.isAcceptable("Cashier123"))
    }

    func testGoodPasswordsAreAccepted() {
        XCTAssertTrue(SecretsPolicy.isAcceptable("correct-horse-battery"))
        XCTAssertTrue(SecretsPolicy.isAcceptable("12ab34cd"))
    }
}
