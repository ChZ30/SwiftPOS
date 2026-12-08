import Foundation

/// The rule for a password an admin sets for someone else.
enum PasswordRules {
    static let minLength = 8

    /// A message to show, or nil when the password is fine.
    static func problem(_ password: String) -> String? {
        password.count >= minLength ? nil : "Password must be at least \(minLength) characters"
    }
}
