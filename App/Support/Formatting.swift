import Foundation

/// Number formatting for the report. Times to 0.01 s, as the brief specifies.
enum Format {
    static func seconds(_ value: Double?) -> String {
        guard let value else {
            return "–"
        }
        return String(format: "%.2f s", value)
    }

    static func speed(_ value: Double?) -> String {
        guard let value else {
            return "–"
        }
        return String(format: "%.1f m/s", value)
    }

    static func metres(_ value: Double?) -> String {
        guard let value else {
            return "–"
        }
        return String(format: "%.2f m", value)
    }

    static func centimetres(_ metres: Double?) -> String {
        guard let metres else {
            return "–"
        }
        return String(format: "%.1f cm", metres * 100)
    }

    /// A body height, to the whole centimetre.
    static func height(_ metres: Double?) -> String {
        guard let metres else {
            return "–"
        }
        return String(format: "%.0f cm", metres * 100)
    }

    static func percent(_ value: Double?) -> String {
        guard let value else {
            return "–"
        }
        return String(format: "%+.1f%%", value)
    }

    static func decimal(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}
