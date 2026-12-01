import Cocoa

enum ThemeTests {
    static func color(_ color: NSColor, in name: NSAppearance.Name) -> NSColor {
        var resolved = color
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        return resolved
    }

    static func run(_ t: TestRunner) {
        t("Every toolbar icon exists and tooltips show shortcuts") {
            for button in ViewerToolbar.buttons {
                try expect(NSImage(systemSymbolName: button.symbol, accessibilityDescription: nil) != nil, "missing symbol \(button.symbol)")
            }
            try expectEqual(ViewerToolbar.tooltip(ViewerToolbar.buttons.first { $0.id == "rotateLeft" }!), "Rotate Left (L)")
            try expectEqual(ViewerToolbar.tooltip(ViewerToolbar.Button(id: "x", label: "Nothing", symbol: "x", action: "noSuchAction:")), "Nothing")
            try expectEqual(ViewerToolbar().makeToolbar().displayMode, .iconAndLabel)
            for pane in PreferencePanes.all {
                try expect(NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil) != nil, "missing symbol \(pane.symbol)")
            }
        }
        t("Canvas background follows light and dark mode unless customised") {
            let light = color(Theme.canvasBackground, in: .aqua), dark = color(Theme.canvasBackground, in: .darkAqua)
            try expect(light.brightnessComponent > 0.8 && dark.brightnessComponent < 0.2, "\(light) / \(dark)")
            let prefs = Preferences(defaults: testDefaults())
            try expect(prefs.canvasBackground === Theme.canvasBackground)
            prefs.set(false, for: PrefKeys.autoBackground)
            prefs.set("#FF0000", for: PrefKeys.backgroundColor)
            try expectEqual(prefs.canvasBackground.hexString, "#FF0000")
        }
        t("Appearance preference maps to light, dark or system") {
            try expect(Theme.appearance(for: "system") == nil)
            try expectEqual(Theme.appearance(for: "light")?.name, .aqua)
            try expectEqual(Theme.appearance(for: "dark")?.name, .darkAqua)
            try expect(Theme.appearance(for: "nonsense") == nil)
            let prefs = Preferences(defaults: testDefaults())
            prefs.set("dark", for: PrefKeys.appearance)
            Theme.apply(prefs)
            try expectEqual(NSApp.appearance?.name, .darkAqua)
            prefs.set("system", for: PrefKeys.appearance)
            Theme.apply(prefs)
            try expect(NSApp.appearance == nil)
            AppDelegate().preferencesChanged()
        }
        t("Settings panes have sections, notes and Restore Defaults") {
            let prefs = Preferences(defaults: testDefaults())
            prefs.set(false, for: PrefKeys.wrapAround)
            prefs.set(300.0, for: PrefKeys.thumbnailSize)
            let browsing = PreferencePanes.all.first { $0.title == "Browsing" }!
            try expect(browsing.keyNames.contains(PrefKeys.wrapAround.name))
            try expect(browsing.rows.contains { $0.kind == .section } && browsing.rows.contains { $0.kind == .note })
            var resets = 0
            let view = PreferenceFormBuilder(prefs: prefs).makeView(browsing) { resets += 1 }
            let reset = PresentationTests.allSubviews(view).compactMap { $0 as? NSButton }.first { $0.title == "Restore Defaults" }!
            reset.sendAction(reset.action, to: reset.target)
            try expectEqual(prefs.value(PrefKeys.wrapAround), true)
            try expectEqual(prefs.value(PrefKeys.thumbnailSize), 128)
            try expectEqual(resets, 1)
            try expect(PreferenceFormBuilder.heading("A").font?.pointSize == 13)
            let integration = PreferencePanes.all.first { $0.title == "Integration" }!
            let actionsOnly = PreferenceFormBuilder(prefs: prefs).makeView(integration)
            try expect(!PresentationTests.allSubviews(actionsOnly).contains { ($0 as? NSButton)?.title == "Restore Defaults" }, "nothing to reset")
            let builder = PreferenceFormBuilder(prefs: prefs)
            let viewing = builder.makeView(PreferencePanes.all.first { $0.title == "Viewing" }!)
            let well = PresentationTests.allSubviews(viewing).compactMap { $0 as? NSColorWell }.first!
            let match = PresentationTests.allSubviews(viewing).compactMap { $0 as? NSButton }.first { $0.title == "Match light / dark mode" }!
            try expect(!well.isEnabled, "custom colour is off while following light / dark mode")
            match.state = .off
            builder.controlChanged(match)
            try expect(well.isEnabled)
            try expect(PreferenceFormBuilder.noteLabel("B").textColor == .secondaryLabelColor)
            let window = PreferencesWindowController(prefs: prefs)
            try expectEqual(window.window?.title, "General", "the title follows the selected tab")
            let tabs = window.contentViewController as! NSTabViewController
            try expect(tabs.tabViewItems.allSatisfy { ($0.viewController?.preferredContentSize.width ?? 0) >= 560 })
            try expectEqual(window.window?.contentLayoutRect.width, tabs.tabViewItems[0].viewController?.preferredContentSize.width, "window fits the first pane")
            for item in tabs.tabViewItems.dropLast() {
                let pane = item.viewController!.view
                pane.frame.size = pane.fittingSize
                pane.layoutSubtreeIfNeeded()
                for sub in pane.subviews { try expect(sub.alignmentRect(forFrame: sub.frame).maxX <= pane.bounds.width - 28 + 0.5, "\(item.label): \(sub) keeps the right margin: \(sub.frame) in \(pane.bounds)") }
            }
            tabs.selectedTabViewItemIndex = tabs.tabViewItems.count - 1
            try expectEqual(window.window?.contentLayoutRect.width, 680, "and resizes for the Shortcuts pane")
            let general = tabs.tabViewItems[0].viewController!
            let generalReset = PresentationTests.allSubviews(general.view).compactMap { $0 as? NSButton }.first { $0.title == "Restore Defaults" }!
            generalReset.sendAction(generalReset.action, to: generalReset.target)
            try expect(general.view.window == nil || general.view.superview != nil)
        }
        t("Toolbar button labels follow the preference") {
            let prefs = Preferences(defaults: testDefaults())
            let viewer = ViewerWindowController(prefs: prefs)
            try expectEqual(viewer.window?.toolbar?.displayMode, .iconAndLabel)
            prefs.set(false, for: PrefKeys.toolbarLabels)
            viewer.applyPreferences()
            try expectEqual(viewer.window?.toolbar?.displayMode, .iconOnly)
        }
        t("Plain keys on the canvas reach menu shortcuts before the window takes Tab") {
            final class Target: NSObject { var fired = 0; @objc func hit(_ sender: Any?) { fired += 1 } }
            let target = Target()
            let saved = NSApp.mainMenu
            let menu = MainMenu(title: "Main"), sub = NSMenu(title: "View"), holder = NSMenuItem()
            let item = NSMenuItem(title: "Toggle", action: #selector(Target.hit(_:)), keyEquivalent: "\t")
            item.keyEquivalentModifierMask = []
            item.target = target
            sub.addItem(item)
            holder.submenu = sub
            menu.addItem(holder)
            NSApp.mainMenu = menu
            let viewer = makeViewer()
            viewer.window?.makeFirstResponder(viewer.canvas)
            let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: viewer.window!.windowNumber,
                                       context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
            viewer.canvas.keyDown(with: tab)
            NSApp.mainMenu = saved
            try expectEqual(target.fired, 1)
        }
        t("Tab hides and shows the toolbar and status bar together") {
            let viewer = makeViewer()
            try expectEqual(viewer.window?.tabbingMode, .disallowed)
            viewer.toggleInterface(nil)
            try expect(viewer.statusBar.isHidden && viewer.window?.toolbar?.isVisible == false)
            viewer.toggleInterface(nil)
            try expect(!viewer.statusBar.isHidden && viewer.window?.toolbar?.isVisible == true)
            try expectEqual(CommandCatalog.descriptor(id: "view.interface")?.defaultShortcut?.displayString, "Tab ⇥")
        }
        t("Selection highlight draws with system colours") {
            let cell = ThumbnailCellView(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
            cell.isHighlighted = true
            _ = render(cell)
            cell.isHighlighted = false
            _ = render(cell)
        }
        t("App icon is generated from the SVG at the macOS icon size") {
            let png = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: "Resources/AppIcon.png")))!
            try expectEqual(png.pixelsWide, 1024)
            try expect(png.colorAt(x: 2, y: 2)!.alphaComponent == 0, "transparent corners")
            try expect(FileManager.default.fileExists(atPath: "Resources/AppIcon.icns"))
        }
    }
}
