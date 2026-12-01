import Foundation

/// Text for the status bar and title bar, in IrfanView's layout:
/// `1920 x 1080 x 24 BPP | 3/45 | 100 % | 1.23 MB / 5.93 MB | 29.11.2025 / 14:05:33`.
public enum StatusFormatter {
    public static func dimensions(width: Int, height: Int, bitsPerPixel: Int) -> String {
        "\(width) x \(height) x \(bitsPerPixel) BPP"
    }

    public static func zoom(percent: Int) -> String {
        "\(percent) %"
    }

    public static func bytes(_ count: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(count)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return unit == 0 ? "\(count) B" : String(format: "%.2f %@", value, units[unit])
    }

    public static func sizes(file: Int64, memory: Int64) -> String {
        "\(bytes(file)) / \(bytes(memory))"
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy / HH:mm:ss"
        return f
    }()

    public static func date(_ date: Date?) -> String {
        date.map { dateFormatter.string(from: $0) } ?? ""
    }

    /// All status bar fields for an image, in order.
    public static func fields(info: ImageInfo?, position: String, zoomPercent: Int?, current: (width: Int, height: Int)? = nil) -> [String] {
        guard let info = info else { return [position].filter { !$0.isEmpty } }
        let size = current ?? (info.pixelWidth, info.pixelHeight)
        return [
            dimensions(width: size.width, height: size.height, bitsPerPixel: info.bitsPerPixel),
            position,
            zoomPercent.map(zoom) ?? "",
            sizes(file: info.fileSize, memory: Int64(size.width * size.height * max(info.bitsPerPixel, 8) / 8)),
            date(info.modificationDate)
        ].filter { !$0.isEmpty }
    }

    /// Window title: `name - IrfanView for Mac`, with the zoom when it is not 100% and `*` when modified.
    public static func title(fileName: String?, zoomPercent: Int?, modified: Bool) -> String {
        guard let name = fileName else { return AppConfig.appName }
        let mark = modified ? "*" : ""
        let zoomPart = zoomPercent.flatMap { $0 == 100 ? nil : " - \($0)%" } ?? ""
        return "\(name)\(mark)\(zoomPart) - \(AppConfig.appName)"
    }
}
