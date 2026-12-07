import XCTest
@testable import SwiftPOS

final class SessionTests: XCTestCase {
    func testFingerprintChangesWhenThePasswordHashChanges() {
        let a = SessionPolicy.fingerprint("$2b$12$abcdefghijklmnopqrstuv")
        let b = SessionPolicy.fingerprint("$2b$12$abcdefghijklmnopqrstuw")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a, SessionPolicy.fingerprint("$2b$12$abcdefghijklmnopqrstuv"))
        XCTAssertFalse(a.isEmpty)
    }

    func testIdleTimeout() {
        // Exactly at the limit is still fine, one second more is not.
        XCTAssertFalse(SessionPolicy.isExpired(lastSeen: 1000, now: 1000 + 7200, idleSeconds: 7200))
        XCTAssertTrue(SessionPolicy.isExpired(lastSeen: 1000, now: 1000 + 7201, idleSeconds: 7200))
        // No timestamp yet counts as brand new, and 0 turns the timeout off.
        XCTAssertFalse(SessionPolicy.isExpired(lastSeen: nil, now: 5000, idleSeconds: 7200))
        XCTAssertFalse(SessionPolicy.isExpired(lastSeen: 1, now: 999_999, idleSeconds: 0))
    }
}
