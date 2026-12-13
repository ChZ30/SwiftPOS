import Vapor
import Foundation

/// Protection against forged requests (CSRF).
///
/// The problem: while you are signed in, your browser sends your session cookie with every request to
/// this site, even requests started by ANOTHER website (a hidden form that posts to /logout, for example).
/// The fix: every page carries a secret token that only this site's own pages know. A request that changes
/// something must send the token back (in a hidden form field, or in the X-CSRF-Token header for scripts).
/// Another website cannot read our pages, so it cannot supply the token.
enum CSRF {
    static let sessionKey = "csrf"
    static let fieldName = "_csrf"
    static let headerName = "X-CSRF-Token"

    /// This visitor's token. It is created the first time it is needed and kept in their session.
    static func token(for req: Request) -> String {
        if let existing = req.session.data[sessionKey], !existing.isEmpty { return existing }
        let fresh = makeToken()
        req.session.data[sessionKey] = fresh
        return fresh
    }

    /// 32 random bytes, written with letters, digits, "-" and "_" only.
    static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: UInt8.min...UInt8.max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Compares two tokens without stopping at the first difference, so the time it takes
    /// gives nothing away about how much of a guess was right.
    static func matches(_ expected: String?, _ given: String?) -> Bool {
        guard let expected = expected, !expected.isEmpty, let given = given,
              expected.utf8.count == given.utf8.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(expected.utf8, given.utf8) {
            difference |= a ^ b
        }
        return difference == 0
    }

    /// The page to go back to after a refused form: just the path of the Referer address.
    /// Only the path is used, so a forged request can never send anyone to another website.
    static func pathOnly(referer: String?) -> String {
        guard let referer = referer, let url = URL(string: referer) else { return "/" }
        let path = url.path
        if path.isEmpty || !path.hasPrefix("/") || path.hasPrefix("//") { return "/" }
        return path
    }
}

/// Refuses any request that changes something (POST and friends) unless it carries this visitor's token.
struct CSRFMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: AsyncResponder) async throws -> Response {
        switch request.method {
        case .GET, .HEAD, .OPTIONS:
            return try await next.respond(to: request)
        default:
            break
        }

        let given = request.headers.first(name: CSRF.headerName)
            ?? (try? request.content.get(String.self, at: CSRF.fieldName))
        if CSRF.matches(request.session.data[CSRF.sessionKey], given) {
            return try await next.respond(to: request)
        }

        if request.url.path.hasPrefix("/api/") {
            throw Abort(.forbidden, reason: "Security check failed. Reload the page and try again.")
        }
        // A page that was open for a long time, or from before the server restarted: go back with a note.
        return request.back(
            CSRF.pathOnly(referer: request.headers.first(name: .referer)),
            err: "Your page was out of date, so nothing was changed. Please try again."
        )
    }
}
