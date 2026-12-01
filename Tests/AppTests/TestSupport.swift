import AppKit

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

typealias TestRunner = (String, () throws -> Void) -> Void

func expect(_ condition: @autoclosure () -> Bool, _ message: String = "", line: UInt = #line) throws {
    if !condition() { throw TestFailure(description: "\(message) (line \(line))") }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", line: UInt = #line) throws {
    if actual != expected { throw TestFailure(description: "\(message) expected \(expected), got \(actual) (line \(line))") }
}

/// Isolated UserDefaults for a test.
func testDefaults() -> UserDefaults {
    let name = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

func tempDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("IVTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

enum Fixtures {
    /// Image whose pixel (x, y) is (x*20, y*20, 100, 255), so geometry can be verified.
    static func gradient(width: Int = 4, height: Int = 3, alpha: UInt8 = 255) -> CGImage {
        var bytes: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                bytes += [UInt8((x * 20) % 256), UInt8((y * 20) % 256), 100, alpha]
            }
        }
        return ImageOps.image(fromRGBA: bytes, width: width, height: height)!
    }

    static func solid(width: Int, height: Int, rgba: [UInt8]) -> CGImage {
        let bytes = Array((0..<(width * height)).map { _ in rgba }.joined())
        return ImageOps.image(fromRGBA: bytes, width: width, height: height)!
    }

    static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let bytes = ImageOps.rgba(image)
        let i = (y * image.width + x) * 4
        return Array(bytes[i..<i + 4])
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL, format: OutputFormat = .png, properties: [String: Any] = [:]) throws -> URL {
        try ImageEncoder.write(image, to: url, format: format, options: EncodeOptions(quality: 0.95), sourceProperties: properties)
        return url
    }

    /// A folder with n PNGs named img1.png ... imgN.png.
    static func folder(count: Int) throws -> URL {
        let dir = try tempDirectory()
        for i in 1...count {
            try write(gradient(width: 4 + i, height: 3), to: dir.appendingPathComponent("img\(i).png"))
        }
        return dir
    }
}

func expectThrows(_ message: String = "", line: UInt = #line, _ work: () throws -> Void) throws {
    do {
        try work()
    } catch {
        return
    }
    throw TestFailure(description: "\(message) expected an error (line \(line))")
}
