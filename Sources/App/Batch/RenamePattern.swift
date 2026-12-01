import Foundation
import ImageIO

/// What a rename pattern can refer to for one file. Image facts are loaded only when the pattern needs them.
public struct RenameSource {
    public let url: URL
    public let counter: Int
    public let now: Date
    let imageInfo: () -> ImageInfo?

    public init(url: URL, counter: Int, now: Date = Date(), imageInfo: @escaping () -> ImageInfo? = { nil }) {
        self.url = url
        self.counter = counter
        self.now = now
        self.imageInfo = imageInfo
    }
}

/// IrfanView-style rename patterns.
///
/// `#` digits of the counter (`image_###` → image_001) · `$C` counter · `$N` name without extension
/// (`$N[1-3]` = characters 1…3) · `$F` name with extension · `$O` extension · `$d` folder name · `$D` folder path ·
/// `$W` `$H` width/height · `$T(fmt)` file date · `$U(fmt)` current date · `$E<tag>(fmt)` EXIF tag (e.g. `$E36867` date taken) ·
/// `$$` a dollar sign. Date formats use %Y %y %m %d %H %M %S %b %B %a %A; default `%Y%m%d_%H%M%S`.
public struct RenamePattern {
    public let pattern: String
    public var padding: Int

    public init(_ pattern: String, padding: Int = 3) {
        self.pattern = pattern
        self.padding = padding
    }

    public static let help = "# counter digits · $C counter · $N name · $N[1-3] part of name · $F name.ext · $O extension · $d folder · "
        + "$W $H size · $T(%Y-%m-%d) file date · $U(…) today · $E36867(…) date taken · $$ dollar"

    /// The new base name (without extension) for `source`.
    public func render(_ source: RenameSource) -> String {
        var scanner = PatternScanner(pattern)
        var out = ""
        while let c = scanner.next() {
            out += token(c, &scanner, source)
        }
        return out
    }

    func token(_ c: Character, _ scanner: inout PatternScanner, _ source: RenameSource) -> String {
        if c == "#" { return counter(source.counter, digits: 1 + scanner.skip("#")) }
        guard c == "$", let code = scanner.next() else { return String(c) }
        return placeholder(code, &scanner, source)
    }

    func placeholder(_ code: Character, _ scanner: inout PatternScanner, _ source: RenameSource) -> String {
        if let simple = RenamePattern.simple[code] { return simple(self, source) }
        if code == "N" { return RenamePattern.slice(source.url.deletingPathExtension().lastPathComponent, scanner.range()) }
        if code == "E" { return exif(scanner.digits(), format: scanner.parenthesized(), source) }
        return date(code, format: scanner.parenthesized(), source)
    }

    static let simple: [Character: (RenamePattern, RenameSource) -> String] = [
        "C": { $0.counter($1.counter, digits: $0.padding) },
        "F": { $1.url.lastPathComponent },
        "O": { $1.url.pathExtension },
        "d": { $1.url.deletingLastPathComponent().lastPathComponent },
        "D": { $1.url.deletingLastPathComponent().path },
        "W": { $1.imageInfo().map { String($0.pixelWidth) } ?? "" },
        "H": { $1.imageInfo().map { String($0.pixelHeight) } ?? "" },
        "$": { _, _ in "$" }
    ]

    func counter(_ value: Int, digits: Int) -> String {
        let text = String(abs(value))
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    func date(_ code: Character, format: String?, _ source: RenameSource) -> String {
        let dates: [Character: () -> Date?] = [
            "T": { FileAttributes(url: source.url).modified },
            "U": { source.now }
        ]
        guard let date = dates[code]?() else { return "$\(code)" }
        return StrftimeFormatter.format(date, format ?? "%Y%m%d_%H%M%S")
    }

    /// EXIF tag by number; date tags ("2025:01:02 03:04:05") can be reformatted.
    func exif(_ tag: String, format: String?, _ source: RenameSource) -> String {
        let value = source.imageInfo().flatMap { ExifTags.value(tag: Int(tag) ?? 0, in: $0.properties) } ?? ""
        guard let format = format, let date = ExifTags.date(value) else { return RenamePattern.safe(value) }
        return StrftimeFormatter.format(date, format)
    }

    /// 1-based inclusive character range, clamped.
    static func slice(_ text: String, _ range: ClosedRange<Int>?) -> String {
        guard let r = range else { return text }
        let chars = Array(text)
        let lower = max(1, r.lowerBound) - 1, upper = min(chars.count, r.upperBound)
        return lower < upper ? String(chars[lower..<upper]) : ""
    }

    /// Characters that cannot appear in file names become "-".
    static func safe(_ text: String) -> String {
        text.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
    }
}

/// Character cursor over a pattern with helpers for `#…`, `[a-b]`, digits and `(…)`.
struct PatternScanner {
    private let chars: [Character]
    private var index = 0

    init(_ text: String) {
        chars = Array(text)
    }

    var peek: Character? { index < chars.count ? chars[index] : nil }

    mutating func next() -> Character? {
        defer { index += 1 }
        return peek
    }

    /// Skips repeated `c`, returning how many were skipped.
    mutating func skip(_ c: Character) -> Int {
        var count = 0
        while peek == c {
            index += 1
            count += 1
        }
        return count
    }

    mutating func digits() -> String {
        var out = ""
        while let c = peek, c.isNumber {
            out.append(c)
            index += 1
        }
        return out
    }

    /// Text inside `open…close` when it starts here; otherwise nil (and nothing is consumed).
    mutating func enclosed(_ open: Character, _ close: Character) -> String? {
        guard peek == open, let end = chars[index...].firstIndex(of: close) else { return nil }
        defer { index = end + 1 }
        return String(chars[(index + 1)..<end])
    }

    mutating func parenthesized() -> String? {
        enclosed("(", ")")
    }

    /// `[a-b]` as a closed range.
    mutating func range() -> ClosedRange<Int>? {
        guard let body = enclosed("[", "]") else { return nil }
        let parts = body.split(separator: "-").compactMap { Int($0) }
        return parts.count == 2 && parts[0] <= parts[1] ? parts[0]...parts[1] : nil
    }
}

/// strftime-style date formatting with the codes IrfanView supports.
public enum StrftimeFormatter {
    static let codes: [Character: String] = [
        "Y": "yyyy", "y": "yy", "m": "MM", "d": "dd", "H": "HH", "M": "mm", "S": "ss",
        "b": "MMM", "B": "MMMM", "a": "EEE", "A": "EEEE"
    ]

    public static func format(_ date: Date, _ format: String) -> String {
        var scanner = PatternScanner(format)
        var out = ""
        while let c = scanner.next() {
            out += c == "%" ? expand(scanner.next(), date) : String(c)
        }
        return out
    }

    static func expand(_ code: Character?, _ date: Date) -> String {
        guard let code = code, let pattern = codes[code] else { return code.map { String($0) } ?? "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// EXIF tags by number, as IrfanView's `$E<number>` uses them.
public enum ExifTags {
    static let keys: [Int: (CFString, CFString)] = [
        36867: (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeOriginal),
        36868: (kCGImagePropertyExifDictionary, kCGImagePropertyExifDateTimeDigitized),
        271: (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFMake),
        272: (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFModel),
        306: (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFDateTime),
        315: (kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFArtist),
        33434: (kCGImagePropertyExifDictionary, kCGImagePropertyExifExposureTime),
        33437: (kCGImagePropertyExifDictionary, kCGImagePropertyExifFNumber),
        34855: (kCGImagePropertyExifDictionary, kCGImagePropertyExifISOSpeedRatings),
        37386: (kCGImagePropertyExifDictionary, kCGImagePropertyExifFocalLength)
    ]

    public static func value(tag: Int, in properties: [String: Any]) -> String? {
        guard let (dict, key) = keys[tag] else { return nil }
        let value = MetadataReader.dictionary(properties, dict)[key as String]
        return value.map(MetadataFormat.describe)
    }

    /// Parses EXIF "yyyy:MM:dd HH:mm:ss".
    public static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }
}
