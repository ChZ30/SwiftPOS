import Vapor

/// The money rules for a sale, kept free of database code so they can be unit tested.
enum Pricing {
    /// Discount in centavos. Throws the same messages the register shows.
    /// - type: "none", "percent" (value is 0-100) or "fixed" (value is centavos)
    /// - maxPercent: the most the signed-in role may give (cashier 10, admin 100)
    static func discount(type: String, value: Int, subtotal: Int, maxPercent: Int) throws -> Int {
        switch type {
        case "none":
            return 0
        case "percent":
            guard value >= 0, value <= 100 else {
                throw Abort(.badRequest, reason: "Invalid discount")
            }
            guard value <= maxPercent else {
                throw Abort(.forbidden, reason: "Your role can give at most \(maxPercent)% discount")
            }
            return (subtotal * value + 50) / 100
        case "fixed":
            guard value >= 0, value <= subtotal else {
                throw Abort(.badRequest, reason: "Discount can't exceed the subtotal")
            }
            guard maxPercent >= 100 || value * 100 <= subtotal * maxPercent else {
                throw Abort(.forbidden, reason: "Your role can give at most \(maxPercent)% discount")
            }
            return value
        default:
            throw Abort(.badRequest, reason: "Invalid discount type")
        }
    }

    /// VAT inside a VAT-inclusive total: the part above the net amount.
    static func tax(total: Int, rate: Int) -> Int {
        let net = (total * 100 + (100 + rate) / 2) / (100 + rate)
        return total - net
    }
}
