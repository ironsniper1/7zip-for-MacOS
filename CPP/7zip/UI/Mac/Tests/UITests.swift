// UITests.swift - drives the real window. usage: UITests <path to 7zz> <folder for pictures>

import AppKit

@main struct UITests {
    static var failures = 0
    static func check(_ ok: Bool, _ name: String) {
        print((ok ? "PASS " : "FAIL ") + name)
        if !ok { failures += 1 }
    }
    static func wait(_ seconds: Double = 20, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            }
        }
        return done()
    }
    static func picture(_ window: NSWindow, _ name: String) {
        _ = wait(0.4) { false }
        let view = window.contentView!.superview ?? window.contentView!
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent(name + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    static func views<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let v = view else { return [] }
        return (v as? T).map { [$0] } ?? v.subviews.flatMap { views(type, in: $0) }
    }
    static func press(_ title: String, in window: NSWindow?) -> Bool {
        guard let b = views(NSButton.self, in: window?.contentView).first(where: { $0.title == title }) else { return false }
        b.performClick(nil)
        return true
    }

    static func main() throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ui-tests-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let project = root.appendingPathComponent("Project")
        try fm.createDirectory(at: project.appendingPathComponent("Photos/Été"), withIntermediateDirectories: true)
        try fm.createDirectory(at: project.appendingPathComponent("Docs"), withIntermediateDirectories: true)
        for (n, size) in [("readme.txt", 1200), ("budget.pdf", 340_000), ("Photos/beach.jpg", 2_400_000),
                          ("Photos/Été/sunset.png", 900_000), ("Docs/notes.md", 5000), ("song.mp3", 3_100_000)] {
            try Data(repeating: 65, count: size).write(to: project.appendingPathComponent(n))
        }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let delegate = AppDelegate(tool: URL(fileURLWithPath: CommandLine.arguments[1]))
        NSApp.finishLaunching()
        let w = delegate.newWindow(), window = w.window!
        picture(window, "1-start")

        let panel = CreatePanel()
        let host = NSWindow(contentRect: panel.view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = panel.view
        picture(host, "2-options")
        check(panel.options().0?.format == .sevenZip && panel.options().0?.password == nil, "default options")

        let arc = root.appendingPathComponent("Project.7z")
        var o = CreateOptions(); o.password = "secret"; o.encryptNames = true
        w.create(arc, from: [project], options: o)
        check(wait { window.attachedSheet != nil && !w.busy }, "asks for password")
        picture(window.attachedSheet!, "3-password")
        views(NSSecureTextField.self, in: window.attachedSheet?.contentView)[0].stringValue = "wrong"
        check(press("OK", in: window.attachedSheet), "OK button")
        check(wait { !w.busy && window.attachedSheet.map { s in views(NSTextField.self, in: s.contentView).contains { $0.stringValue.contains("not correct") } } == true }, "wrong password is reported")
        views(NSSecureTextField.self, in: window.attachedSheet?.contentView)[0].stringValue = "secret"
        _ = press("OK", in: window.attachedSheet)
        check(wait { w.archive != nil && window.attachedSheet == nil }, "opens with right password")
        check(w.rows.map { $0.name } == ["Project"], "top level")
        w.table.selectRowIndexes([0], byExtendingSelection: false)
        w.openSelected()
        check(w.rows.map { $0.name } == ["Docs", "Photos", "budget.pdf", "readme.txt", "song.mp3"], "folders first, sorted")
        check(w.rows[1].size == 3_300_000, "folder size")
        w.table.selectRowIndexes([1, 2], byExtendingSelection: false)
        picture(window, "4-archive")

        let dest = root.appendingPathComponent("out")
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        var got: [URL] = []
        w.extract(["Project/Photos", "Project/readme.txt"], to: dest) { got = $0 }
        check(wait { got.count == 2 } && fm.fileExists(atPath: dest.path + "/Photos/beach.jpg"), "extract selected")

        w.enter("Project/Docs")
        w.add([project.appendingPathComponent("readme.txt")])
        check(wait { !w.busy && w.rows.count == 2 }, "add to the open folder")
        w.delete(["Project/Docs/notes.md"])
        check(wait { !w.busy && w.rows.count == 1 }, "delete")
        w.goUp()
        check(w.folder == "Project" && w.table.selectedRow == 0, "up selects the folder")

        w.testArchive()
        check(wait { !w.busy && window.attachedSheet != nil }, "test finishes")
        picture(window.attachedSheet!, "5-test")
        _ = press("OK", in: window.attachedSheet)
        _ = wait { window.attachedSheet == nil }

        let tgz = root.appendingPathComponent("Project.tar.gz")
        var t = CreateOptions(); t.format = .tarGz
        w.create(tgz, from: [project], options: t)
        check(wait { delegate.windows.count == 2 && delegate.windows[1].archive == tgz }, "second archive has its own window")
        let w2 = delegate.windows[1]
        check(w2.rows.map { $0.name } == ["Project"], "tar.gz shows its files")
        check(!w2.validateMenuItem(NSMenuItem(title: "", action: #selector(ArchiveWindow.addFiles), keyEquivalent: "")), "tar.gz is read-only")

        // ZIP without folder items
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.arguments = ["-qrD", root.path + "/nodirs.zip", "Project"]
        p.currentDirectoryURL = root
        try p.run(); p.waitUntilExit()
        delegate.open(root.appendingPathComponent("nodirs.zip"))
        let w3 = delegate.windows[2]
        check(wait { w3.archive != nil && !w3.busy }, "opens ZIP without folders")
        var one: [URL] = []
        w3.extract(["Project/Photos"], to: dest) { one = $0 }
        check(wait { one.count == 1 } && fm.fileExists(atPath: dest.path + "/Photos 2/beach.jpg"), "extracts such folder")

        // dragging a file out
        w3.enter("Project")
        let row = w3.rows.firstIndex { $0.name == "readme.txt" }!
        if let provider = w3.tableView(w3.table, pasteboardWriterForRow: row) as? NSFilePromiseProvider {
            let name = w3.filePromiseProvider(provider, fileNameForType: provider.fileType)
            let target = dest.appendingPathComponent("dragged " + name)
            var problem: Error? = SevenZipError.cancelled
            w3.filePromiseProvider(provider, writePromiseTo: target) { problem = $0 }
            check(problem == nil && fm.fileExists(atPath: target.path), "drag out")
        } else { check(false, "drag out") }
        w3.table.selectRowIndexes([row], byExtendingSelection: false)
        for id in ["up", "extract", "add", "delete", "test", "info"] {
            let item = w3.window!.toolbar!.items.first { $0.itemIdentifier.rawValue == id }!
            check(w3.validateToolbarItem(item), "toolbar: " + id)
        }

        // opening from Finder
        w3.close()
        check(delegate.windows.count == 2, "closed window is released")
        delegate.application(NSApp, open: [root.appendingPathComponent("nodirs.zip")])
        check(wait { delegate.windows.count == 3 && delegate.windows[2].archive != nil }, "open from Finder")

        try Data("junk".utf8).write(to: root.appendingPathComponent("bad.7z"))
        delegate.open(root.appendingPathComponent("bad.7z"))
        let w4 = delegate.windows[3]
        check(wait { !w4.busy && w4.window!.attachedSheet != nil }, "damaged archive shows an error")
        picture(w4.window!.attachedSheet!, "6-error")

        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        check(!fm.fileExists(atPath: delegate.temporaryFolder.path), "temporary files are removed")
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        try? fm.removeItem(at: root)
        exit(failures == 0 ? 0 : 1)
    }
}
