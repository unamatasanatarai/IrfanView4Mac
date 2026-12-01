import Cocoa

@main
struct TestMain {
    static let suites: [(String, (TestRunner) -> Void)] = [
        ("App", AppTests.run),
        ("App Delegate", AppDelegateTests.run),
        ("Commands & Shortcuts", CommandTests.run),
        ("Core Image I/O", CoreImageTests.run),
        ("Viewer", ViewerTests.run),
        ("Presentation & Metadata", PresentationTests.run),
        ("Editing", EditTests.run),
        ("Browser & Files", BrowserTests.run),
        ("Folder watching", WatcherTests.run),
        ("Batch", BatchTests.run),
        ("Metadata editing", MetadataEditTests.run),
        ("Duplicates", DuplicateTests.run),
        ("Finder integration", IntegrationTests.run),
        ("Printing & scanning", PrintScanTests.run),
        ("Theme & settings UI", ThemeTests.run),
        ("Esc & Finder hooks", EscapeTests.run),
        ("Settings backup", SettingsArchiveTests.run)
    ]

    static var revealed: [URL] = []
    static var opened: [URL] = []

    static func main() {
        _ = NSApplication.shared
        Dialogs.confirmOverride = { _ in true }
        let fakeTrash = try! tempDirectory()
        FileOperations.trashHandler = { url in
            let target = FileOperations.uniqueURL(for: url.lastPathComponent, in: fakeTrash)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
        // Never touch Finder or other apps from tests: record instead of revealing or opening.
        FileOperations.revealHandler = { TestMain.revealed += $0 }
        FileOperations.openHandler = { TestMain.opened.append($0) }
        Dialogs.errorOverride = { print("    (dialog) \($0.localizedDescription)") }
        print("==================================================")
        print("         Running Swift Native Test Suite          ")
        print("==================================================")
        var passed = 0, failed = 0
        let totalStart = CFAbsoluteTimeGetCurrent()
        let runTest: TestRunner = { name, block in
            let start = CFAbsoluteTimeGetCurrent()
            do {
                try block()
                print(String(format: "  ✔ PASS: %@ (%.2fms)", name, (CFAbsoluteTimeGetCurrent() - start) * 1000))
                passed += 1
            } catch {
                print("  ❌ FAIL: \(name) - \(error)")
                failed += 1
            }
        }
        for (title, run) in suites {
            print("\n--- \(title) ---")
            run(runTest)
        }
        print("\n--------------------------------------------------")
        print(String(format: "  Summary: %d Passed | %d Failed (Total: %.2fms)", passed, failed, (CFAbsoluteTimeGetCurrent() - totalStart) * 1000))
        print("==================================================")
        if failed > 0 { exit(1) }
    }
}
