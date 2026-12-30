// AppDelegate.swift

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let temporaryFolder = FileManager.default.temporaryDirectory.appendingPathComponent("7-Zip-" + UUID().uuidString)
    private(set) lazy var engine = Engine(tool: tool)
    private(set) var windows: [ArchiveWindow] = []
    private let tool: URL

    init(tool: URL) {
        self.tool = tool
        super.init()
        NSApp.mainMenu = makeMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if windows.isEmpty { newWindow() }
        NSApp.activate(ignoringOtherApps: true)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.isFileURL { open(url) }
    }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if windows.isEmpty { newWindow() }
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard windows.contains(where: { $0.busy }) else { return .terminateNow }
        NSSound.beep() // the progress sheet has a Cancel button
        return .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: temporaryFolder)
    }

    @discardableResult
    func newWindow() -> ArchiveWindow {
        let w = ArchiveWindow(engine: engine, temporaryFolder: temporaryFolder)
        w.onClose = { [weak self] closed in self?.windows.removeAll { $0 === closed } }
        w.openInNewWindow = { [weak self] url, isTemporary in self?.open(url, isTemporary: isTemporary) }
        if let last = windows.last?.window {
            w.window!.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
        }
        windows.append(w)
        w.showWindow(nil)
        return w
    }

    func open(_ url: URL, isTemporary: Bool = false) {
        if let w = windows.first(where: { $0.archive == url }) { w.window?.makeKeyAndOrderFront(nil); return }
        let w = windows.first { $0.isStartScreen && $0.window?.attachedSheet == nil } ?? newWindow()
        w.window?.makeKeyAndOrderFront(nil)
        w.open(url, isTemporary: isTemporary)
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = "Choose archives to open"
        if panel.runModal() == .OK { panel.urls.forEach { open($0) } }
    }

    @objc func newDocument(_ sender: Any?) {
        let w = windows.first { $0.isStartScreen && $0.window?.attachedSheet == nil } ?? newWindow()
        w.window?.makeKeyAndOrderFront(nil)
        w.newArchive()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { true }

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector?, String)]) -> NSMenu {
            let menu = NSMenu(title: title)
            for (name, action, key) in items {
                menu.addItem(name.isEmpty ? .separator() : NSMenuItem(title: name, action: action, keyEquivalent: key))
            }
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        let app = add("7-Zip", [
            ("About 7-Zip", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("", nil, ""),
            ("Hide 7-Zip", #selector(NSApplication.hide(_:)), "h"),
            ("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h"),
            ("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""), ("", nil, ""),
            ("Quit 7-Zip", #selector(NSApplication.terminate(_:)), "q")
        ])
        app.items[3].keyEquivalentModifierMask = [.command, .option]
        _ = add("File", [
            ("New Archive…", #selector(newDocument(_:)), "n"), ("Open Archive…", #selector(openDocument(_:)), "o"),
            ("", nil, ""), ("Close", #selector(NSWindow.performClose(_:)), "w")
        ])
        _ = add("Edit", [
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")
        ])
        let archive = add("Archive", [
            ("Open Selected", #selector(ArchiveWindow.openSelected), "\u{F701}"),
            ("Enclosing Folder", #selector(ArchiveWindow.goUp), "\u{F700}"), ("", nil, ""),
            ("Extract Selected…", #selector(ArchiveWindow.extractSelected), "e"),
            ("Extract All…", #selector(ArchiveWindow.extractAll), "E"), ("", nil, ""),
            ("Add Files…", #selector(ArchiveWindow.addFiles), "d"),
            ("Delete Selected…", #selector(ArchiveWindow.deleteSelected), "\u{8}"), ("", nil, ""),
            ("Test Archive", #selector(ArchiveWindow.testArchive), "t"),
            ("Archive Info", #selector(ArchiveWindow.showInfo), "i")
        ])
        _ = archive
        NSApp.windowsMenu = add("Window", [
            ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), ("Zoom", #selector(NSWindow.performZoom(_:)), "")
        ])
        return bar
    }
}
