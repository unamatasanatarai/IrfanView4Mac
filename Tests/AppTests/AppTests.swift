import Cocoa

enum AppTests {
    static func run(_ t: TestRunner) {
        t("AppConfig values are present") {
            try expect(!AppConfig.appName.isEmpty)
            try expect(AppConfig.bundleIdentifier.contains("."))
            try expect(!AppConfig.version.isEmpty && !AppConfig.buildNumber.isEmpty)
        }
        t("AppConfig.firstNonEmpty skips nil and empty values") {
            try expectEqual(AppConfig.firstNonEmpty([nil, "", "a", "b"]), "a")
            try expectEqual(AppConfig.firstNonEmpty([nil, ""]), nil)
        }
        t("AppConfig.trimmedContents trims and handles missing resources") {
            try expect(AppConfig.trimmedContents(ofResource: "MISSING_\(UUID().uuidString)") == nil)
            let dir = try tempDirectory()
            try "  1.2.3\n".write(to: dir.appendingPathComponent("VERSION"), atomically: true, encoding: .utf8)
            try expectEqual(AppConfig.trimmedContents(ofResource: "VERSION", in: Bundle(path: dir.path)!), "1.2.3")
        }
        t("About credits link to the repository") {
            let credits = AppDelegate.aboutCreditsAttributedString()
            try expectEqual(credits.string, AppConfig.repositoryURL)
            try expect((credits.attribute(.link, at: 0, effectiveRange: nil) as? URL)?.absoluteString == AppConfig.repositoryURL)
        }
        t("Launch options parse paths and developer flags") {
            let o = LaunchOptions.parse(["app", "/a.jpg", "-NSFoo", "--perform", "showThumbnails:", "--snapshot", "/tmp/x.png", "--delay", "2", "/b", "--window", "Info"])
            try expectEqual(o.paths, ["/a.jpg", "/b"])
            try expectEqual(o.actions, ["showThumbnails:"])
            try expectEqual(o.snapshotPath, "/tmp/x.png")
            try expectEqual(o.delay, 2)
            try expectEqual(o.snapshotWindow, "Info")
            try expectEqual(LaunchOptions.parse(["app", "--tree-root", "/tmp"]).browserRoots.first?.children.first?.title, "tmp")
            try expectEqual(o.browserRoots.count, 2)
            try expectEqual(o.urls.count, 2)
            try expectEqual(LaunchOptions.parse(["app", "--delay", "x"]).delay, 1.5)
        }
        t("Window registry reuses the frontmost viewer when asked") {
            let registry = WindowRegistry()
            let a = registry.newViewer()
            try expect(registry.viewerForOpening(reuse: true) === a)
            try expect(registry.viewerForOpening(reuse: false) !== a)
            try expectEqual(registry.viewers.count, 2)
            a.onClose?()
            try expectEqual(registry.viewers.count, 1)
        }
        t("Recent files menu lists URLs and a Clear item") {
            let menu = NSMenu()
            RecentFilesMenu.populate(menu, urls: [URL(fileURLWithPath: "/x/a.jpg")], target: NSObject())
            try expectEqual(menu.items.map(\.title), ["a.jpg", "", "Clear Menu"])
            RecentFilesMenu.populate(menu, urls: [], target: NSObject())
            try expectEqual(menu.items.count, 1)
        }
        t("Main menu has IrfanView menus and installs on the app") {
            let delegate = AppDelegate()
            delegate.installMainMenu()
            let titles = NSApp.mainMenu?.items.map(\.title) ?? []
            try expectEqual(Array(titles.dropFirst()), ["File", "Edit", "Image", "View", "Window", "Help"])
            try expect(NSApp.windowsMenu != nil)
            let recent = MenuBuilder.findItem(id: CommandCatalog.openRecentID, in: NSApp.mainMenu!)
            try expect(recent?.submenu != nil)
            delegate.menuNeedsUpdate(recent!.submenu!)
            try expect(recent!.submenu!.items.last?.title == "Clear Menu")
            try expect(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
        }
        t("Preferences store typed values and colors") {
            let prefs = Preferences(defaults: testDefaults())
            try expectEqual(prefs.value(PrefKeys.wrapAround), true)
            prefs.set(false, for: PrefKeys.wrapAround)
            try expectEqual(prefs.value(PrefKeys.wrapAround), false)
            prefs.reset(PrefKeys.wrapAround)
            try expectEqual(prefs.value(PrefKeys.wrapAround), true)
            try expectEqual(prefs.choice(PrefKeys.sortOrder, as: FileSortOrder.self, fallback: .size), .name)
            prefs.set("#FF8000", for: PrefKeys.backgroundColor)
            try expectEqual(prefs.color(PrefKeys.backgroundColor).hexString, "#FF8000")
            prefs.set("junk", for: PrefKeys.backgroundColor)
            try expectEqual(prefs.color(PrefKeys.backgroundColor).hexString, "#404040")
            try expect(NSColor(hexString: "12") == nil)
        }
        t("Preferences window builds every pane and writes values") {
            let prefs = Preferences(defaults: testDefaults())
            let controller = PreferencesWindowController(prefs: prefs)
            let tabs = controller.contentViewController as! NSTabViewController
            try expectEqual(tabs.tabViewItems.count, PreferencePanes.all.count + 1)
            controller.select(tab: "Shortcuts")
            try expectEqual(tabs.selectedTabViewItemIndex, PreferencePanes.all.count)
            let builder = PreferenceFormBuilder(prefs: prefs)
            let toggle = builder.control(for: .toggle("x", PrefKeys.wrapAround)) as! NSButton
            toggle.state = .off
            builder.controlChanged(toggle)
            try expectEqual(prefs.value(PrefKeys.wrapAround), false)
            let popup = builder.control(for: .choice("x", PrefKeys.sortOrder, PreferencePanes.sortOrders)) as! NSPopUpButton
            popup.selectItem(at: 2)
            builder.controlChanged(popup)
            try expectEqual(prefs.value(PrefKeys.sortOrder), "modified")
            let number = builder.control(for: .number("x", PrefKeys.slideshowInterval, 1...10, unit: "seconds")) as! NSTextField
            number.stringValue = "99"
            builder.controlChanged(number)
            try expectEqual(prefs.value(PrefKeys.slideshowInterval), 10)
            try expectEqual(number.stringValue, "10", "the field shows the clamped value")
            let slider = builder.control(for: .slider("x", PrefKeys.jpegQuality, 0.05...1) { "\(Int($0 * 100)) %" }) as! NSSlider
            slider.doubleValue = 0.5
            builder.controlChanged(slider)
            try expectEqual(prefs.value(PrefKeys.jpegQuality), 0.5)
            let valueLabel = slider.superview?.subviews.compactMap { $0 as? NSTextField }.first
            try expectEqual(valueLabel?.stringValue, "50 %", "value label follows the slider")
            prefs.set(3, for: PrefKeys.batchThreads)
            let menu = builder.control(for: .integerChoice("x", PrefKeys.batchThreads, [(0, "Automatic"), (2, "2")])) as! NSPopUpButton
            try expectEqual(menu.titleOfSelectedItem, "3", "a stored value outside the list is still shown")
            menu.selectItem(at: 0)
            builder.controlChanged(menu)
            try expectEqual(prefs.value(PrefKeys.batchThreads), 0)
            let well = builder.control(for: .color("x", PrefKeys.backgroundColor)) as! NSColorWell
            well.color = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
            builder.controlChanged(well)
            try expectEqual(prefs.value(PrefKeys.backgroundColor), "#0000FF")
            let text = builder.control(for: .text("x", PrefKeys.lastOpenedPath)) as! NSTextField
            text.stringValue = "/a"
            builder.controlChanged(text)
            try expectEqual(prefs.value(PrefKeys.lastOpenedPath), "/a")
            try expectEqual(PreferenceFormBuilder.format(2), "2")
            try expectEqual(PreferenceFormBuilder.format(2.5), "2.5")
            try expectEqual(builder.label(for: .text("Lbl", PrefKeys.lastOpenedPath)).stringValue, "Lbl")
            try expectEqual(builder.label(for: .toggle("T", PrefKeys.wrapAround)).stringValue, "")
        }
        t("Startup restores the last image only when enabled and present") {
            let prefs = Preferences(defaults: testDefaults())
            let dir = try Fixtures.folder(count: 1)
            prefs.set(dir.appendingPathComponent("img1.png").path, for: PrefKeys.lastOpenedPath)
            try expect(AppDelegate.restoredFiles(prefs).isEmpty)
            prefs.set(true, for: PrefKeys.restoreLastFile)
            try expectEqual(AppDelegate.restoredFiles(prefs).count, 1)
            prefs.set("/nope.png", for: PrefKeys.lastOpenedPath)
            try expect(AppDelegate.restoredFiles(prefs).isEmpty)
            let builder = PreferenceFormBuilder(prefs: prefs)
            var clicked = false
            let button = builder.control(for: .action("Go") { clicked = true }) as! NSButton
            button.sendAction(button.action, to: button.target)
            try expect(clicked)
            let viewer = makeViewer { $0.set(true, for: PrefKeys.fitWindowToImage) }
            viewer.open([dir.appendingPathComponent("img1.png")])
            waitUntil { viewer.imageDocument != nil }
            try expect(viewer.window!.contentLayoutRect.width >= 360)
        }
        t("Supported formats text lists open and save formats") {
            let text = SupportedFormatsPanel.text()
            try expect(text.contains("JPEG") && text.contains("Save:"))
        }
    }
}

enum AppDelegateTests {
    static func key(_ chars: String, _ flags: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 12)!
    }

    static func run(_ t: TestRunner) {
        t("Image commands reach the front viewer even when no window is key (e.g. after the Open panel)") {
            let dir = try Fixtures.folder(count: 3)
            let delegate = AppDelegate()
            let previous = NSApp.delegate
            NSApp.delegate = delegate
            defer { NSApp.delegate = previous }
            delegate.applicationDidFinishLaunching(Notification(name: .init("x")))
            delegate.open([dir.appendingPathComponent("img2.png")])
            let viewer = delegate.windows.viewers.last!
            waitUntil { viewer.imageDocument != nil }
            viewer.window?.resignKey()
            let menu = NSApp.mainMenu!.item(withTitle: "Image")!.submenu!
            menu.update()
            let rotate = menu.items.first { $0.action == #selector(ViewerWindowController.rotateLeft(_:)) }!
            try expect(rotate.isEnabled, "Rotate Left is enabled")
            let width = viewer.imageDocument!.image.width
            try expect(NSApp.sendAction(#selector(ViewerWindowController.rotateLeft(_:)), to: nil, from: rotate))
            try expectEqual(viewer.imageDocument!.image.height, width, "the command rotated the image")
            try expect(delegate.validateMenuItem(NSMenuItem(title: "Open", action: #selector(AppDelegate.openDocument(_:)), keyEquivalent: "")))
            try expect(delegate.viewerHandling(#selector(NSApplicationDelegate.applicationWillTerminate(_:))) == nil, "only menu commands are forwarded")
            viewer.showEmpty()
            menu.update()
            try expect(!rotate.isEnabled, "still disabled when there is no image")
        }
        t("Quit shortcut needs a second press; menu, Dock and other keys quit at once") {
            var clock = Date(timeIntervalSince1970: 0)
            let guardian = QuitGuard(interval: 1.5, now: { clock }, quitShortcut: { KeyShortcut("q", .command) })
            try expect(guardian.allowsQuit(for: nil), "Dock / Apple Event")
            let click = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 0)
            try expect(guardian.allowsQuit(for: click), "menu click")
            try expect(guardian.allowsQuit(for: key("w")), "closing the last window with ⌘W")
            try expect(!guardian.allowsQuit(for: key("q")))
            try expect(guardian.hint.label.stringValue.contains("⌘Q"))
            clock += 1
            try expect(guardian.allowsQuit(for: key("q")))
            try expect(!guardian.allowsQuit(for: key("q")), "a confirmed pair starts over")
            clock += 5
            try expect(!guardian.allowsQuit(for: key("q")), "too slow: counts as a new first press")
            guardian.hint.hide("other text")
            guardian.hint.hide(guardian.hint.label.stringValue)
            try expect(QuitGuard(quitShortcut: { nil }).allowsQuit(for: key("q")), "no quit shortcut assigned")
            try expect(QuitGuard.currentShortcut() != nil)
            try expectEqual(AppDelegate().applicationShouldTerminate(NSApp), .terminateNow)
        }
        t("App delegate opens launch files, runs launch actions and snapshots") {
            let dir = try Fixtures.folder(count: 1)
            let delegate = AppDelegate()
            delegate.applicationDidFinishLaunching(Notification(name: .init("x")))
            try expect(!delegate.windows.viewers.isEmpty)
            delegate.open([dir.appendingPathComponent("img1.png")])
            delegate.application(NSApp, open: [dir.appendingPathComponent("img1.png")])
            delegate.openInitialWindow()
            delegate.open([])
            delegate.newViewerWindow(nil)
            try expect(delegate.windows.viewers.count >= 2)
            delegate.shortcutsChanged()
            try expect(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
            delegate.runLaunchActions(LaunchOptions(paths: [], actions: ["nonexistentAction:"], snapshotPath: nil, delay: 0))
            delegate.scheduleLaunchActions()
            let out = try tempDirectory().appendingPathComponent("snap.png")
            delegate.windows.viewers.first?.window?.orderFront(nil)
            delegate.saveSnapshot(out.path)
            try expect(delegate.saveSnapshot(out.path, windowTitle: AppConfig.appName))
            try expect(!delegate.saveSnapshot("/nonexistent/dir/x.png"))
            delegate.windows.viewers.forEach { $0.window?.orderOut(nil) }
            try expectEqual(OpenPanels.chosenURL(.OK, dir), dir)
            try expect(OpenPanels.chosenURL(.cancel, dir) == nil)
            let item = NSMenuItem()
            item.representedObject = dir.appendingPathComponent("img1.png")
            delegate.openRecentItem(item)
            delegate.openRecentItem(NSMenuItem())
            try expect((try? WindowSnapshot.capture(nil, to: out)) == nil)
        }
        t("Dialogs report errors through the hook") {
            var seen: Error?
            Dialogs.errorOverride = { seen = $0 }
            defer { Dialogs.errorOverride = { _ in } }
            try expect(!Dialogs.attempt(in: nil) { throw ImageError.noImage("x") })
            try expect(seen != nil)
            try expect(Dialogs.attempt(in: nil) {})
            let none: URL? = nil
            try expect((try? none.orThrow()) == nil)
        }
    }
}
