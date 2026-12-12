import Vapor
import Foundation

/// Slows down password guessing. After a few wrong passwords for an account, sign-in for that
/// account is refused for a while, even with the right password. A good sign-in starts the count again.
///
/// The counts live in the server's memory, so a restart clears them. They are kept per username
/// (not per visitor address) because behind a hosting proxy the visitor address cannot be trusted.
actor LoginThrottle {
    private struct Entry {
        var failures: Int
        var windowStart: Date
        var lockedUntil: Date?
    }

    private var entries: [String: Entry] = [:]
    let maxFailures: Int
    let lockSeconds: TimeInterval
    let windowSeconds: TimeInterval

    init(maxFailures: Int = 5, lockSeconds: TimeInterval = 600, windowSeconds: TimeInterval = 900) {
        self.maxFailures = maxFailures
        self.lockSeconds = lockSeconds
        self.windowSeconds = windowSeconds
    }

    /// Whole seconds still to wait before this account may try again. 0 means it may try now.
    func secondsLocked(_ key: String, now: Date = Date()) -> Int {
        guard let until = entries[key]?.lockedUntil, until > now else { return 0 }
        return Int(until.timeIntervalSince(now).rounded(.up))
    }

    func recordFailure(_ key: String, now: Date = Date()) {
        forgetOldEntries(now)
        var entry = entries[key] ?? Entry(failures: 0, windowStart: now, lockedUntil: nil)
        if now.timeIntervalSince(entry.windowStart) > windowSeconds {
            entry = Entry(failures: 0, windowStart: now, lockedUntil: nil)
        }
        entry.failures += 1
        if entry.failures >= maxFailures {
            entry.lockedUntil = now.addingTimeInterval(lockSeconds)
            entry.failures = 0
            entry.windowStart = now
        }
        entries[key] = entry
    }

    func recordSuccess(_ key: String) {
        entries[key] = nil
    }

    /// Keeps the memory use small when many different names are tried.
    private func forgetOldEntries(_ now: Date) {
        guard entries.count > 5000 else { return }
        entries = entries.filter { _, entry in
            if let until = entry.lockedUntil, until > now { return true }
            return now.timeIntervalSince(entry.windowStart) <= windowSeconds
        }
    }

    /// "Too many failed attempts. Try again in 10 minutes."
    static func lockedMessage(seconds: Int) -> String {
        let minutes = max(1, (seconds + 59) / 60)
        return "Too many failed attempts. Try again in \(minutes) minute\(minutes == 1 ? "" : "s")."
    }
}

struct LoginThrottleKey: StorageKey {
    typealias Value = LoginThrottle
}

extension Application {
    var loginThrottle: LoginThrottle {
        get {
            guard let throttle = storage[LoginThrottleKey.self] else { fatalError("LoginThrottle not configured") }
            return throttle
        }
        set { storage[LoginThrottleKey.self] = newValue }
    }
}
