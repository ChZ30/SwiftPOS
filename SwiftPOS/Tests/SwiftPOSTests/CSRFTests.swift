import XCTest
@testable import SwiftPOS

final class CSRFTests: XCTestCase {
    func testMatchingTokensPass() {
        XCTAssertTrue(CSRF.matches("abc123", "abc123"))
    }

    func testMissingEmptyOrDifferentTokensFail() {
        XCTAssertFalse(CSRF.matches(nil, "abc"))
        XCTAssertFalse(CSRF.matches("abc", nil))
        XCTAssertFalse(CSRF.matches("", ""))
        XCTAssertFalse(CSRF.matches("abc123", "abc124"))
        XCTAssertFalse(CSRF.matches("abc123", "abc12"))
    }

    func testNewTokensAreLongUniqueAndSafeInAForm() {
        let a = CSRF.makeToken()
        let b = CSRF.makeToken()
        XCTAssertNotEqual(a, b)
        XCTAssertGreaterThanOrEqual(a.count, 40)
        let unsafe = a.firstIndex(where: { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        XCTAssertNil(unsafe, "token was: \(a)")
    }

    func testTheRedirectPathComesOnlyFromTheRefererPath() {
        XCTAssertEqual(CSRF.pathOnly(referer: "https://example.com/products/5/edit?x=1"), "/products/5/edit")
        XCTAssertEqual(CSRF.pathOnly(referer: "https://example.com"), "/")
        XCTAssertEqual(CSRF.pathOnly(referer: "https://evil.example//steal"), "/")
        XCTAssertEqual(CSRF.pathOnly(referer: nil), "/")
        XCTAssertEqual(CSRF.pathOnly(referer: "not a url"), "/")
    }
}
