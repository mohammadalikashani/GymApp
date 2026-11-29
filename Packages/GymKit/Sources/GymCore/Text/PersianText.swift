import Foundation

/// Persian/Arabic text and number normalisation used by input fields, search and PDF import.
public enum PersianText {
    private static let persianDigits: [Character] = ["۰", "۱", "۲", "۳", "۴", "۵", "۶", "۷", "۸", "۹"]
    private static let arabicDigits: [Character] = ["٠", "١", "٢", "٣", "٤", "٥", "٦", "٧", "٨", "٩"]

    /// Converts Persian (۰–۹) and Arabic-Indic (٠–٩) digits to ASCII, and Persian separators to ASCII.
    public static func asciiDigits(_ s: String) -> String {
        var out = String()
        out.reserveCapacity(s.count)
        for ch in s {
            if let i = persianDigits.firstIndex(of: ch) ?? arabicDigits.firstIndex(of: ch) {
                out.append(Character(String(i)))
            } else if ch == "٫" {
                out.append(".")        // Persian decimal separator
            } else if ch == "٬" {
                continue               // Persian thousands separator
            } else {
                out.append(ch)
            }
        }
        return out
    }

    /// Converts ASCII digits to Persian digits (for display in strings not produced by a formatter).
    public static func persianDigits(_ s: String) -> String {
        String(s.map { ch in
            if let d = ch.wholeNumberValue, ch.isASCII { return persianDigits[d] }
            return ch
        })
    }

    /// Parses user input like "12.5", "۱۲٫۵", "12,5" or "١٢". Returns nil for empty/invalid input.
    public static func parseDecimal(_ s: String) -> Double? {
        let t = asciiDigits(s).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, t.filter({ $0 == "." }).count <= 1, t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else {
            return nil
        }
        return Double(t)
    }

    public static func parseInt(_ s: String) -> Int? {
        let t = asciiDigits(s).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(t)
    }

    /// Canonical form for search and fuzzy matching:
    /// presentation forms → base letters, Arabic ي/ك/ة → Persian ی/ک/ه, no diacritics/tatweel, ZWNJ → space,
    /// ASCII digits, lowercase, single spaces.
    public static func searchKey(_ s: String) -> String {
        var t = s.precomposedStringWithCompatibilityMapping   // NFKC: folds Arabic presentation forms
        let replacements: [String: String] = [
            "ي": "ی", "ى": "ی", "ك": "ک", "ة": "ه", "ۀ": "ه", "أ": "ا", "إ": "ا", "آ": "ا", "ؤ": "و",
            "\u{200C}": " ", "\u{200F}": "", "\u{200E}": "", "ـ": "",
        ]
        for (k, v) in replacements { t = t.replacingOccurrences(of: k, with: v) }
        // Strip Arabic diacritics (harakat) U+064B–U+065F, U+0670.
        t = String(t.unicodeScalars.filter { !(0x064B...0x065F).contains($0.value) && $0.value != 0x0670 }.map(Character.init))
        t = asciiDigits(t).lowercased()
        return t.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Wraps text in Unicode first-strong isolates so mixed Persian/Latin fragments keep their order.
    public static func isolated(_ s: String) -> String { "\u{2068}\(s)\u{2069}" }
}
