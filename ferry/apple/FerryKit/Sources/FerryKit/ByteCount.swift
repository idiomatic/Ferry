import Foundation

/// Byte counts as every app's views say them, as Finder does (decimal, KB
/// and up), but zero as a numeral with its unit ("0 KB", never "Zero KB"
/// or "0 bytes"), so it lines up and compares with the others; in the
/// numerals and separators of `locale` (the person's own by default), its
/// units as written, as `ByteCountFormatter` (`.file`, KB to PB,
/// `allowsNonnumericFormatting` off) says them, which takes no locale.
public enum ByteCount {
    /// Each unit, its scale, and its most fraction digits, trailing zeros
    /// dropped ("2.1 GB").
    private static let units: [(String, Double, Int)] = [
        ("KB", 1e3, 0),
        ("MB", 1e6, 1),
        ("GB", 1e9, 2),
        ("TB", 1e12, 2),
        ("PB", 1e15, 2),
    ]

    /// A count alone, in the unit that suits its magnitude: "2.1 GB",
    /// "0 KB"; the
    /// next unit once it rounds to 1,000 of one ("1 MB" for 999,999
    /// bytes, "999 KB" for 999,499), halves rounded up ("1 KB" for 500).
    public static func string(_ bytes: Int64, locale: Locale = .current) -> String {
        var index = 0
        while index < units.count - 1, rounded(bytes, units[index]) >= 1_000 { index += 1 }
        let (unit, scale, digits) = units[index]
        let shown = (Double(bytes) / scale).formatted(
            .number.precision(.fractionLength(0...digits)).rounded(rule: .toNearestOrAwayFromZero).locale(locale))
        return "\(shown) \(unit)"
    }

    public static func string(_ bytes: Int, locale: Locale = .current) -> String { string(Int64(bytes), locale: locale) }

    /// `bytes`' magnitude in `unit`, rounded to its fraction digits.
    private static func rounded(_ bytes: Int64, _ unit: (String, Double, Int)) -> Double {
        let factor = pow(10, Double(unit.2))
        return (Double(bytes.magnitude) / unit.1 * factor).rounded(.toNearestOrAwayFromZero) / factor
    }
}

/// A column of byte counts, as Settings' lists show sizes: one unit (its
/// SI scale chosen by the largest) and one precision throughout (none for
/// KB, one for MB, two for GB and up), so right-aligned values line up on
/// the decimal point and compare at a glance; the heading names the unit.
/// In `locale`'s numerals and separators, the person's own by default.
public struct ByteColumn: Sendable {
    public let unit: String
    let scale: Double
    let digits: Int
    let locale: Locale

    public init(largest: Int64, locale: Locale = .current) {
        let units: [(String, Double, Int)] = [
            ("KB", 1e3, 0),
            ("MB", 1e6, 1),
            ("GB", 1e9, 2),
            ("TB", 1e12, 2),
        ]
        let pick = units.last { Double(largest) >= $0.1 } ?? units[0]
        (unit, scale, digits) = pick
        self.locale = locale
    }

    /// The column's heading, naming the unit: "Size (GB)".
    public var heading: String { "Size (\(unit))" }

    /// A count in the column's unit, without it: "2.12"; none, "0".
    public func shown(_ bytes: Int64) -> String {
        (Double(bytes) / scale).formatted(.number.precision(.fractionLength(digits)).locale(locale))
    }

    /// What's here of a whole: "0.99 of 2.20".
    public func shown(_ here: Int64, of total: Int64) -> String { "\(shown(here)) of \(shown(total))" }
}
