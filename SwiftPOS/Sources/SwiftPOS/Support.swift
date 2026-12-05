import Vapor
import MySQLKit
import Foundation

// MARK: - Errors

/// A user-facing validation problem (shown as a flash message).
struct FormError: Error {
    let message: String
}

// MARK: - MySQL helpers

extension MySQLData {
    static func i(_ value: Int) -> MySQLData { MySQLData(int: value) }
    static func s(_ value: String) -> MySQLData { MySQLData(string: value) }
}

extension MySQLRow {
    func intValue(_ key: String) -> Int { column(key)?.int ?? 0 }
    func stringValue(_ key: String) -> String { column(key)?.string ?? "" }
}

// MARK: - Money (all amounts are stored as integer centavos)

enum Money {
    /// 123456 -> "₱1,234.56"
    static func format(_ cents: Int) -> String {
        let negative = cents < 0
        let value = abs(cents)
        let whole = String(value / 100)
        let frac = value % 100

        var grouped = ""
        var count = 0
        for ch in whole.reversed() {
            if count > 0 && count % 3 == 0 { grouped.append(",") }
            grouped.append(ch)
            count += 1
        }
        let wholeText = String(grouped.reversed())
        let fracText = frac < 10 ? "0\(frac)" : "\(frac)"
        return (negative ? "-" : "") + "₱" + wholeText + "." + fracText
    }

    /// 1250 -> "12.50" (for <input> values)
    static func plain(_ cents: Int) -> String {
        let frac = cents % 100
        return "\(cents / 100)." + (frac < 10 ? "0\(frac)" : "\(frac)")
    }

    /// "1,234.5" -> 123450. Returns nil when the text isn't a valid amount.
    static func parse(_ text: String?) -> Int? {
        guard let raw = text?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let cleaned = raw.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "₱", with: "")
        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let wholeText = parts[0].isEmpty ? "0" : String(parts[0])
        guard let whole = Int(wholeText), whole >= 0 else { return nil }
        var frac = 0
        if parts.count == 2 {
            var f = String(parts[1])
            guard f.count <= 2, f.allSatisfy({ $0.isNumber }) else { return nil }
            if f.isEmpty { f = "00" }
            if f.count == 1 { f += "0" }
            frac = Int(f) ?? 0
        }
        return whole * 100 + frac
    }
}

// MARK: - Config

struct ShopConfig {
    let businessName: String
    let taxRate: Int          // VAT percent, prices are VAT-inclusive
    let tzOffset: String      // e.g. "+08:00"
    let tzSeconds: Int

    static func load() -> ShopConfig {
        let name = Environment.get("BUSINESS_NAME") ?? "SwiftPOS Café"
        let rate = Environment.get("TAX_RATE").flatMap(Int.init) ?? 12
        var offset = Environment.get("TZ_OFFSET") ?? "+08:00"
        var seconds = 8 * 3600
        if let parsed = parseOffset(offset) {
            seconds = parsed
        } else {
            offset = "+08:00"
        }
        return ShopConfig(businessName: name, taxRate: min(max(rate, 0), 30), tzOffset: offset, tzSeconds: seconds)
    }

    static func parseOffset(_ s: String) -> Int? {
        let chars = Array(s)
        guard chars.count == 6,
              chars[0] == "+" || chars[0] == "-",
              chars[3] == ":",
              let h = Int(String(chars[1...2])),
              let m = Int(String(chars[4...5])),
              h <= 14, m < 60 else { return nil }
        let total = h * 3600 + m * 60
        return chars[0] == "-" ? -total : total
    }
}

// MARK: - Dates

enum DateTools {
    private static func formatter(_ pattern: String, seconds: Int) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: seconds)
        f.dateFormat = pattern
        return f
    }

    static func isValid(_ s: String?) -> Bool {
        guard let s = s else { return false }
        return formatter("yyyy-MM-dd", seconds: 0).date(from: s) != nil
    }

    /// Every yyyy-MM-dd between two dates, inclusive (max 120 days).
    static func range(from: String, to: String) -> [String] {
        let f = formatter("yyyy-MM-dd", seconds: 0)
        guard let a = f.date(from: from), let b = f.date(from: to), a <= b else { return [] }
        var out: [String] = []
        var d = a
        while d <= b && out.count < 120 {
            out.append(f.string(from: d))
            d = d.addingTimeInterval(86_400)
        }
        return out
    }

    /// "2026-12-05" -> "Dec 5"
    static func shortLabel(_ s: String) -> String {
        let parse = formatter("yyyy-MM-dd", seconds: 0)
        guard let d = parse.date(from: s) else { return s }
        return formatter("MMM d", seconds: 0).string(from: d)
    }
}

// MARK: - CSV

enum CSV {
    static func cell(_ value: String) -> String {
        var v = value
        // Stop spreadsheet formula injection.
        if let first = v.first, "=+-@".contains(first) { v = "'" + v }
        if v.contains(",") || v.contains("\"") || v.contains("\n") {
            v = "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return v
    }

    static func row(_ values: [String]) -> String {
        values.map(cell).joined(separator: ",") + "\n"
    }
}

// MARK: - Async helper for startup work

private final class ResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}

/// Runs async work to completion from synchronous startup code.
func blocking<T>(_ operation: @escaping () async throws -> T) throws -> T {
    let box = ResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)
    Task {
        do { box.result = .success(try await operation()) }
        catch { box.result = .failure(error) }
        semaphore.signal()
    }
    semaphore.wait()
    return try box.result!.get()
}
