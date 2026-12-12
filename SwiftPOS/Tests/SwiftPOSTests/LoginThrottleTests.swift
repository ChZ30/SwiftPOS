import XCTest
@testable import SwiftPOS

final class LoginThrottleTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testTheFifthWrongPasswordLocksTheAccount() async {
        let throttle = LoginThrottle(maxFailures: 5, lockSeconds: 600, windowSeconds: 900)
        for i in 0..<4 {
            await throttle.recordFailure("admin", now: start.addingTimeInterval(Double(i)))
        }
        let before = await throttle.secondsLocked("admin", now: start.addingTimeInterval(4))
        XCTAssertEqual(before, 0, "four wrong tries do not lock yet")

        await throttle.recordFailure("admin", now: start.addingTimeInterval(4))
        let locked = await throttle.secondsLocked("admin", now: start.addingTimeInterval(5))
        XCTAssertEqual(locked, 599)
    }

    func testTheLockEndsAfterTheLockTime() async {
        let throttle = LoginThrottle(maxFailures: 3, lockSeconds: 600, windowSeconds: 900)
        for _ in 0..<3 {
            await throttle.recordFailure("admin", now: start)
        }
        let during = await throttle.secondsLocked("admin", now: start.addingTimeInterval(599))
        XCTAssertEqual(during, 1)
        let after = await throttle.secondsLocked("admin", now: start.addingTimeInterval(600))
        XCTAssertEqual(after, 0)

        // After the lock, one wrong password does not lock again.
        await throttle.recordFailure("admin", now: start.addingTimeInterval(601))
        let again = await throttle.secondsLocked("admin", now: start.addingTimeInterval(602))
        XCTAssertEqual(again, 0)
    }

    func testASuccessfulSignInClearsTheCount() async {
        let throttle = LoginThrottle(maxFailures: 5, lockSeconds: 600, windowSeconds: 900)
        for _ in 0..<4 {
            await throttle.recordFailure("admin", now: start)
        }
        await throttle.recordSuccess("admin")
        for _ in 0..<4 {
            await throttle.recordFailure("admin", now: start)
        }
        let wait = await throttle.secondsLocked("admin", now: start)
        XCTAssertEqual(wait, 0)
    }

    func testOldFailuresStopCounting() async {
        let throttle = LoginThrottle(maxFailures: 5, lockSeconds: 600, windowSeconds: 900)
        for _ in 0..<4 {
            await throttle.recordFailure("admin", now: start)
        }
        // A long time later, the old failures no longer count.
        await throttle.recordFailure("admin", now: start.addingTimeInterval(1000))
        let wait = await throttle.secondsLocked("admin", now: start.addingTimeInterval(1001))
        XCTAssertEqual(wait, 0)
    }

    func testAccountsAreCountedSeparately() async {
        let throttle = LoginThrottle(maxFailures: 3, lockSeconds: 600, windowSeconds: 900)
        for _ in 0..<3 {
            await throttle.recordFailure("admin", now: start)
        }
        let admin = await throttle.secondsLocked("admin", now: start)
        let cashier = await throttle.secondsLocked("cashier", now: start)
        XCTAssertGreaterThan(admin, 0)
        XCTAssertEqual(cashier, 0)
    }

    func testTheLockedMessageRoundsUpToWholeMinutes() {
        XCTAssertEqual(LoginThrottle.lockedMessage(seconds: 600), "Too many failed attempts. Try again in 10 minutes.")
        XCTAssertEqual(LoginThrottle.lockedMessage(seconds: 61), "Too many failed attempts. Try again in 2 minutes.")
        XCTAssertEqual(LoginThrottle.lockedMessage(seconds: 60), "Too many failed attempts. Try again in 1 minute.")
        XCTAssertEqual(LoginThrottle.lockedMessage(seconds: 1), "Too many failed attempts. Try again in 1 minute.")
    }
}
