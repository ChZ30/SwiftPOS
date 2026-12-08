import XCTest
@testable import SwiftPOS

final class PasswordRulesTests: XCTestCase {
    func testShortPasswordsAreRejectedWithAMessage() {
        XCTAssertEqual(PasswordRules.problem(""), "Password must be at least 8 characters")
        XCTAssertEqual(PasswordRules.problem("1234567"), "Password must be at least 8 characters")
    }

    func testEightCharactersOrMoreIsFine() {
        XCTAssertNil(PasswordRules.problem("12345678"))
        XCTAssertNil(PasswordRules.problem("a much longer passphrase"))
    }
}
