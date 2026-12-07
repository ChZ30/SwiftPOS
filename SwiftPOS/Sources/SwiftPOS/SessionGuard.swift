import Vapor
import Foundation

/// Rules for keeping sessions honest.
enum SessionPolicy {
    /// Seconds of silence after which a signed-in person must sign in again.
    /// SESSION_IDLE_MINUTES sets it (default 120). 0 turns the timeout off.
    static func idleSeconds() -> Int {
        let minutes = Environment.get("SESSION_IDLE_MINUTES").flatMap(Int.init) ?? 120
        return max(minutes, 0) * 60
    }

    static func isExpired(lastSeen: Int?, now: Int, idleSeconds: Int) -> Bool {
        guard idleSeconds > 0, let last = lastSeen else { return false }
        return now - last > idleSeconds
    }

    /// A short fingerprint of a password hash. It changes whenever the password is reset, which is how
    /// an old session notices. It cannot be turned back into the hash, so it is safe to keep in the session.
    static func fingerprint(_ passwordHash: String) -> String {
        var h: UInt64 = 14_695_981_039_346_656_037
        for byte in passwordHash.utf8 {
            h ^= UInt64(byte)
            h = h &* 1_099_511_628_211
        }
        return String(h, radix: 16)
    }
}

struct AccountState {
    let role: String
    let stamp: String
}

extension Store {
    /// What the database says about an account right now, or nil when it no longer exists.
    func accountState(id: Int) async throws -> AccountState? {
        let rows = try await q("SELECT role, password_hash FROM pos_users WHERE id = ?", [.i(id)])
        guard let r = rows.first else { return nil }
        return AccountState(role: r.stringValue("role"),
                            stamp: SessionPolicy.fingerprint(r.stringValue("password_hash")))
    }
}
