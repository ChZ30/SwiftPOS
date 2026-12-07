import Foundation

/// Why the app stopped while starting up.
struct StartupError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

/// Rules for the passwords of the accounts created on the very first start.
enum SecretsPolicy {
    /// Passwords that appear in the public source code or are too obvious to count.
    static let wellKnown: Set<String> = ["admin123", "cashier123", "secret", "password", "12345678"]

    /// True for a password that is safe to use in production: at least 8 characters and not a well-known one.
    static func isAcceptable(_ password: String?) -> Bool {
        guard let p = password else { return false }
        return p.count >= 8 && !wellKnown.contains(p.lowercased())
    }
}
