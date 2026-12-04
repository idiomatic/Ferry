import Foundation

/// Byte counts as every app's views say them, as Finder does (decimal, KB
/// and up), but zero as a numeral with its unit ("0 KB", never "Zero KB"
/// or "0 bytes"), so it lines up and compares with the others; in the
/// person's own numerals and separators, by `ByteCountFormatter`.
public enum ByteCount {
    /// A count alone, in the unit that suits it: "2.1 GB", "0 KB".
    public static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB, .usePB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    public static func string(_ bytes: Int) -> String { string(Int64(bytes)) }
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
