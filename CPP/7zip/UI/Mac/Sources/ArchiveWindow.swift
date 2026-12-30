// ArchiveWindow.swift - shows one archive, or the start screen if no archive is open.

import AppKit
import UniformTypeIdentifiers

final class DropView: NSView {
    var onDrop: (([URL]) -> Void)?
    var canDrop: (() -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        canDrop?() == false ? [] : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty { return false }
        DispatchQueue.main.async { self.onDrop?(urls) }
        return true
    }
}

final class ArchiveTable: NSTableView {
    var onOpen: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onOpen?() } else { super.keyDown(with: event) }
    }
}

final class ArchiveWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
    NSToolbarDelegate, NSSearchFieldDelegate, NSMenuItemValidation, NSToolbarItemValidation, NSFilePromiseProviderDelegate {

    private let engine: Engine
    private let session: URL            // folder for temporary files of this window
    private(set) var archive: URL?      // the file that user has opened
    private var working: URL?           // the file for 7zz: archive, or tar from tar.gz
    private var isNested = false
    private var password: String?
    private var namesAreEncrypted = false
    private(set) var listing = ArchiveListing()
    private(set) var tree = ArchiveTree([])
    private(set) var folder = ""
    private(set) var rows: [ArchiveRow] = []
    private(set) var busy = false
    private var progress: ProgressSheet?
    private var createPanel: CreatePanel?

    let table = ArchiveTable()
    private let scroll = NSScrollView()
    private let start = NSStackView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let search = NSSearchField()
    private let promiseQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        return q
    }()

    var onClose: ((ArchiveWindow) -> Void)?
    var openInNewWindow: ((URL, Bool) -> Void)?
    var isStartScreen: Bool { archive == nil && !busy }

    init(engine: Engine, temporaryFolder: URL) {
        self.engine = engine
        session = temporaryFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.title = "7-Zip"
        w.minSize = NSSize(width: 560, height: 320)
        w.tabbingMode = .disallowed
        w.center()
        buildContent()
        let toolbar = NSToolbar(identifier: "Archive")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        w.toolbar = toolbar
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Layout

    private static let columns: [(id: String, title: String, width: CGFloat)] = [
        ("name", "Name", 270), ("size", "Size", 80), ("packed", "Compressed", 90),
        ("modified", "Modified", 125), ("method", "Method", 110), ("crc", "CRC", 72)
    ]

    private func buildContent() {
        for c in ArchiveWindow.columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.id))
            column.title = c.title
            column.width = c.width
            column.sortDescriptorPrototype = NSSortDescriptor(key: c.id, ascending: true)
            if c.id == "size" || c.id == "packed" { column.headerCell.alignment = .right }
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.target = self
        table.doubleAction = #selector(openSelected)
        table.onOpen = { [weak self] in self?.openSelected() }
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        table.setAccessibilityLabel("Archive contents")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(openSelected), keyEquivalent: "")
        menu.addItem(withTitle: "Extract…", action: #selector(extractSelected), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Delete from Archive…", action: #selector(deleteSelected), keyEquivalent: "")
        table.menu = menu
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true

        let title = NSTextField(labelWithString: "Drop an archive here to open it")
        title.font = .systemFont(ofSize: 20, weight: .medium)
        let text = NSTextField(labelWithString: "Drop other files or folders to compress them.")
        text.textColor = .secondaryLabelColor
        let open = NSButton(title: "Open Archive…", target: nil, action: #selector(AppDelegate.openDocument(_:)))
        let create = NSButton(title: "New Archive…", target: self, action: #selector(newArchive))
        let buttons = NSStackView(views: [open, create])
        buttons.spacing = 12
        for v in [title, text, buttons] as [NSView] { start.addArrangedSubview(v) }
        start.orientation = .vertical
        start.spacing = 12
        start.setCustomSpacing(22, after: text)

        for l in [pathLabel, status] {
            l.textColor = .secondaryLabelColor
            l.lineBreakMode = .byTruncatingMiddle
            l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let content = DropView()
        content.canDrop = { [weak self] in self?.busy == false }
        content.onDrop = { [weak self] in self?.dropped($0) }
        for v in [scroll, start, pathLabel, status] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        window!.contentView = content
        NSLayoutConstraint.activate([
            pathLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 6),
            pathLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            pathLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 6),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            start.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            start.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
    }

    private static let toolbarItems: [(id: String, title: String, symbol: String, action: Selector)] = [
        ("up", "Up", "chevron.up", #selector(goUp)),
        ("extract", "Extract", "square.and.arrow.down", #selector(extractChosen)),
        ("add", "Add", "plus", #selector(addFiles)),
        ("delete", "Delete", "trash", #selector(deleteSelected)),
        ("test", "Test", "checkmark.shield", #selector(testArchive)),
        ("info", "Info", "info.circle", #selector(showInfo))
    ]

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        ArchiveWindow.toolbarItems.map { NSToolbarItem.Identifier($0.id) } + [.flexibleSpace, NSToolbarItem.Identifier("search")]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        if id.rawValue == "search" {
            item.label = "Search"
            search.placeholderString = "Search archive"
            search.delegate = self
            search.widthAnchor.constraint(equalToConstant: 170).isActive = true
            item.view = search
            return item
        }
        guard let t = ArchiveWindow.toolbarItems.first(where: { $0.id == id.rawValue }) else { return nil }
        item.label = t.title
        item.toolTip = t.title
        item.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
        item.target = self
        item.action = t.action
        item.isBordered = true
        return item
    }

    // MARK: State

    private var canEdit: Bool {
        guard let a = archive, !isNested else { return false }
        return ["7z", "zip", "tar", "wim"].contains(listing.type.lowercased())
            && !listing.properties.contains { $0.name == "Type" && $0.value == "Split" }
            && !listing.properties.contains { $0.name == "Volumes" || $0.name == "Multivolume" && $0.value == "+" }
            && FileManager.default.isWritableFile(atPath: a.path)
    }

    private func isEnabled(_ action: Selector?) -> Bool {
        if busy || window?.attachedSheet != nil { return false }
        switch action {
        case #selector(goUp): return !folder.isEmpty && archive != nil && search.stringValue.isEmpty
        case #selector(extractChosen), #selector(extractAll), #selector(testArchive), #selector(showInfo): return archive != nil
        case #selector(extractSelected), #selector(openSelected): return !table.selectedRowIndexes.isEmpty
        case #selector(deleteSelected): return canEdit && !table.selectedRowIndexes.isEmpty
        case #selector(addFiles): return canEdit
        default: return true
        }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { isEnabled(item.action) }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { isEnabled(item.action) }

    private func refresh() {
        let isOpen = archive != nil
        start.isHidden = isOpen
        for v in [scroll, pathLabel, status] as [NSView] { v.isHidden = !isOpen }
        search.isEnabled = isOpen
        let query = search.stringValue
        rows = query.isEmpty ? tree.folders[folder] ?? []
            : tree.all.filter { $0.name.localizedCaseInsensitiveContains(query) }
        sortRows()
        table.reloadData()
        table.deselectAll(nil)
        guard let a = archive else { return }
        pathLabel.stringValue = query.isEmpty ? ([a.lastPathComponent] + folder.split(separator: "/").map(String.init)).joined(separator: " ▸ ")
            : "Search results for “\(query)”"
        updateStatus()
        window?.toolbar?.validateVisibleItems()
    }

    private func sortRows() {
        guard let d = table.sortDescriptors.first, let key = d.key else { return }
        func before(_ a: ArchiveRow, _ b: ArchiveRow) -> Bool? {
            func compare<T: Comparable>(_ x: T, _ y: T) -> Bool? { x == y ? nil : (x < y) == d.ascending }
            switch key {
            case "size": return compare(a.size, b.size)
            case "packed": return compare(a.packedSize ?? 0, b.packedSize ?? 0)
            case "modified": return compare(a.modified, b.modified)
            case "method": return compare(a.method, b.method)
            case "crc": return compare(a.crc, b.crc)
            default:
                let r = a.name.localizedStandardCompare(b.name)
                return r == .orderedSame ? nil : (r == .orderedAscending) == d.ascending
            }
        }
        rows.sort {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            return before($0, $1) ?? ($0.path.localizedStandardCompare($1.path) == .orderedAscending)
        }
    }

    private static func bytes(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .file)
    }

    private func updateStatus() {
        let selected = selectedRows
        let shown = selected.isEmpty ? rows : selected
        let total = shown.reduce(UInt64(0)) { $0 &+ $1.size }
        status.stringValue = (selected.isEmpty ? "\(rows.count) items" : "\(selected.count) of \(rows.count) selected")
            + ", " + ArchiveWindow.bytes(total) + (canEdit ? "" : ", read-only")
    }

    private var selectedRows: [ArchiveRow] { table.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0] } }

    // MARK: Running operations

    private func showError(_ title: String, _ text: String, then: (() -> Void)? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        alert.beginSheetModal(for: window!) { _ in then?() }
    }

    private func askPassword(wrong: Bool, completion: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = wrong ? "That password is not correct. Try again." : "Enter the password for this archive."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.setAccessibilityLabel("Password")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window!) { response in
            completion(response == .alertFirstButtonReturn && !field.stringValue.isEmpty ? field.stringValue : nil)
        }
    }

    /// Runs `work` in background with progress sheet. Asks for password if it is required.
    private func perform<T>(_ title: String, failure: String, work: @escaping (Job, String?) throws -> T,
                            stopped: (() -> Void)? = nil, done: @escaping (T) -> Void) {
        busy = true
        let job = Job()
        let sheet = ProgressSheet(title: title, job: job)
        progress = sheet
        window!.beginSheet(sheet.window)
        let password = self.password
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work(job, password) }
            DispatchQueue.main.async {
                self.window!.endSheet(sheet.window)
                self.progress = nil
                self.busy = false
                switch result {
                case .success(let value): done(value)
                case .failure(let error):
                    var wrong = false
                    switch error {
                    case SevenZipError.cancelled: stopped?(); return
                    case SevenZipError.wrongPassword: wrong = true; self.password = nil
                    case SevenZipError.passwordRequired: break
                    default: self.showError(failure, error.localizedDescription) { stopped?() }; return
                    }
                    self.askPassword(wrong: wrong) { text in
                        guard let text = text else { stopped?(); return }
                        self.password = text
                        self.perform(title, failure: failure, work: work, stopped: stopped, done: done)
                    }
                }
            }
        }
    }

    // MARK: Opening

    func open(_ url: URL, isTemporary: Bool = false) {
        password = nil
        let engine = self.engine, session = self.session
        typealias Opened = (listing: ArchiveListing, working: URL, nested: Bool, encrypted: Bool)
        perform("Opening “\(url.lastPathComponent)”…", failure: "“\(url.lastPathComponent)” could not be opened.",
                work: { job, password -> Opened in
            let outer = try engine.list(url, password: password, job: job)
            // show files of tar.gz and similar archives at once
            if outer.items.count == 1, ["gzip", "bzip2", "xz", "zstd", "lzma", "Z"].contains(outer.type),
               outer.items[0].path.lowercased().hasSuffix(".tar") {
                try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
                let r = try engine.extract(url, paths: nil, to: session, password: password, job: job)
                if let tar = r.urls.first, let inner = try? engine.list(tar, password: nil, job: job) {
                    return (inner, tar, true, false)
                }
            }
            return (outer, url, false, password != nil)
        }, done: { r in
            self.archive = url
            self.working = r.working
            self.isNested = r.nested || isTemporary
            self.namesAreEncrypted = r.encrypted
            self.folder = ""
            self.search.stringValue = ""
            self.window!.title = url.lastPathComponent
            self.window!.representedURL = isTemporary ? nil : url
            if !isTemporary { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
            self.show(r.listing)
        })
    }

    private func show(_ new: ArchiveListing) {
        listing = new
        tree = ArchiveTree(new.items)
        while !folder.isEmpty && tree.folders[folder] == nil {
            folder = folder.lastIndex(of: "/").map { String(folder[..<$0]) } ?? ""
        }
        refresh()
        window!.makeFirstResponder(table)
        if let w = new.warning { showError("The archive was opened, but it has problems.", w) }
    }

    private func reload() {
        guard let url = working else { return }
        let engine = self.engine
        perform("Reading archive…", failure: "The archive could not be read.",
                work: { try engine.list(url, password: $1, job: $0) }, done: { self.show($0) })
    }

    func enter(_ path: String) {
        search.stringValue = ""
        folder = path
        refresh()
    }

    @objc func goUp() {
        guard !folder.isEmpty else { return }
        let old = folder
        enter(folder.lastIndex(of: "/").map { String(folder[..<$0]) } ?? "")
        if let n = rows.firstIndex(where: { $0.path == old }) {
            table.selectRowIndexes([n], byExtendingSelection: false)
            table.scrollRowToVisible(n)
        }
    }

    @objc func openSelected() {
        guard !busy, let row = selectedRows.first else { return }
        if row.isFolder { enter(row.path); return }
        guard let url = working else { return }
        let engine = self.engine
        let target = session.appendingPathComponent(UUID().uuidString, isDirectory: true)
        perform("Opening “\(row.name)”…", failure: "“\(row.name)” could not be opened.", work: { job, password -> URL in
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let r = try engine.extract(url, paths: [row.path], to: target, password: password, job: job)
            guard let file = r.urls.first else { throw SevenZipError.failed(r.warning ?? "The file is not available.") }
            return file
        }, done: { file in
            if Engine.looksLikeArchive(file) { self.openInNewWindow?(file, true); return }
            // it is a copy: changes would not be saved to the archive
            try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
            if !NSWorkspace.shared.open(file) {
                self.showError("There is no app to open “\(row.name)”.", "Extract the file to use it.")
            }
        })
    }

    // MARK: Extracting

    @objc func extractChosen() { runExtract(selectedRows) }
    @objc func extractSelected() { runExtract(selectedRows) }
    @objc func extractAll() { runExtract([]) }

    private func runExtract(_ selected: [ArchiveRow]) {
        guard let a = archive else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Extract"
        panel.message = selected.isEmpty ? "Choose where to extract all files"
            : "Choose where to extract \(selected.count == 1 ? "“\(selected[0].name)”" : "\(selected.count) items")"
        if !isNested { panel.directoryURL = a.deletingLastPathComponent() }
        panel.beginSheetModal(for: window!) { response in
            guard response == .OK, let destination = panel.url else { return }
            self.extract(selected.isEmpty ? nil : selected.map { $0.path }, to: destination) {
                NSWorkspace.shared.activateFileViewerSelecting($0)
            }
        }
    }

    func extract(_ paths: [String]?, to destination: URL, done: @escaping ([URL]) -> Void) {
        guard let url = working else { return }
        let engine = self.engine
        perform("Extracting “\(archive!.lastPathComponent)”…", failure: "The files could not be extracted.",
                work: { try engine.extract(url, paths: paths, to: destination, password: $1, job: $0) },
                done: { (r: Engine.ExtractResult) in
            guard let w = r.warning else { done(r.urls); return }
            self.showError("Some files were not extracted correctly.", w) { done(r.urls) }
        })
    }

    @objc func testArchive() {
        guard let url = archive else { return }
        let engine = self.engine
        perform("Testing “\(url.lastPathComponent)”…", failure: "The archive is damaged.",
                work: { try engine.test(url, password: $1, job: $0) }, done: { (_: Void) in
            let alert = NSAlert()
            alert.messageText = "No problems found."
            alert.informativeText = "All files in “\(url.lastPathComponent)” passed the test."
            alert.beginSheetModal(for: self.window!)
        })
    }

    @objc func showInfo() {
        guard let url = archive else { return }
        let alert = NSAlert()
        alert.messageText = url.lastPathComponent
        let files = listing.items.filter { !$0.isFolder }
        let size = files.reduce(UInt64(0)) { $0 &+ ($1.size ?? 0) }
        var lines = ["Files = \(files.count)", "Total size = \(ArchiveWindow.bytes(size))"]
        lines += listing.properties.filter { $0.name != "Path" }.prefix(20).map { "\($0.name) = \($0.value.prefix(200))" }
        alert.informativeText = lines.map { $0.replacingOccurrences(of: " = ", with: ": ") }.joined(separator: "\n")
        alert.beginSheetModal(for: window!)
    }

    // MARK: Changing

    @objc func newArchive() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Choose"
        panel.message = "Choose files and folders to compress"
        panel.beginSheetModal(for: window!) { response in
            if response == .OK && !panel.urls.isEmpty { self.compress(panel.urls) }
        }
    }

    func compress(_ sources: [URL]) {
        let panel = CreatePanel()
        createPanel = panel
        panel.begin(for: sources, in: window!) { self.create($0, from: sources, options: $1) }
    }

    func create(_ destination: URL, from sources: [URL], options: CreateOptions) {
        let engine = self.engine
        perform("Creating “\(destination.lastPathComponent)”…", failure: "The archive could not be created.",
                work: { job, _ in try engine.create(destination, from: sources, options: options, job: job) },
                done: { (warning: String?) in
            let result = options.volumeSizeMB == nil ? destination : URL(fileURLWithPath: destination.path + ".001")
            let finish: () -> Void = {
                if self.archive == nil { self.open(result) } else { self.openInNewWindow?(result, false) }
            }
            if let w = warning { self.showError("Some files were not added.", w, then: finish) } else { finish() }
        })
    }

    private func dropped(_ urls: [URL]) {
        guard !busy, window?.attachedSheet == nil else { return }
        let isArchive = urls.count == 1 && Engine.looksLikeArchive(urls[0])
        if archive == nil {
            if isArchive { open(urls[0]) } else { compress(urls) }
            return
        }
        if !canEdit {
            if isArchive { openInNewWindow?(urls[0], false) }
            else { showError("Files can't be added to this archive.", "It is read-only, or its format can't be changed.") }
            return
        }
        let what = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items"
        let alert = NSAlert()
        alert.messageText = "Add \(what) to “\(archive!.lastPathComponent)”?"
        alert.informativeText = "Files with the same names in the archive will be replaced."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        if isArchive { alert.addButton(withTitle: "Open Instead") }
        alert.beginSheetModal(for: window!) { response in
            if response == .alertFirstButtonReturn { self.add(urls) }
            if response == .alertThirdButtonReturn { self.openInNewWindow?(urls[0], false) }
        }
    }

    @objc func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Files with the same names in the archive will be replaced."
        panel.beginSheetModal(for: window!) { response in
            if response == .OK && !panel.urls.isEmpty { self.add(panel.urls) }
        }
    }

    func add(_ urls: [URL]) {
        guard let a = archive else { return }
        let engine = self.engine, folder = self.folder, encryptNames = namesAreEncrypted
        // New files must be encrypted with the same password as the old ones, so check it first.
        let probe = listing.items.filter { $0.isEncrypted && !$0.isFolder && ($0.size ?? 0) > 0 }
            .min { ($0.size ?? 0) < ($1.size ?? 0) }
        perform("Adding files…", failure: "The files could not be added.", work: { job, password in
            if let p = probe {
                guard password != nil else { throw SevenZipError.passwordRequired }
                try engine.test(a, paths: [p.path], password: password, job: job)
            }
            // The password that the user typed for an archive without encryption is not used.
            let key = probe != nil || encryptNames ? password : nil
            try engine.add(urls, to: a, folder: folder, password: key, encryptNames: encryptNames, job: job)
        }, done: { (_: Void) in self.reload() })
    }

    @objc func deleteSelected() {
        let selected = selectedRows
        guard canEdit, !selected.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete \(selected.count == 1 ? "“\(selected[0].name)”" : "\(selected.count) items") from the archive?"
        alert.informativeText = "You can't undo this."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if #available(macOS 11.0, *) { alert.buttons[0].hasDestructiveAction = true }
        alert.beginSheetModal(for: window!) { response in
            if response == .alertFirstButtonReturn { self.delete(selected.map { $0.path }) }
        }
    }

    func delete(_ paths: [String]) {
        guard let a = archive else { return }
        let engine = self.engine, encryptNames = namesAreEncrypted
        perform("Deleting…", failure: "The files could not be deleted.", work: { job, password in
            try engine.delete(paths, from: a, password: password, encryptNames: encryptNames, job: job)
        }, done: { (_: Void) in self.reload() })
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row n: Int) -> NSView? {
        guard let id = column?.identifier, n < rows.count else { return nil }
        let row = rows[n]
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? makeCell(id)
        switch id.rawValue {
        case "name":
            cell.textField?.stringValue = search.stringValue.isEmpty ? row.name : row.path
            cell.imageView?.image = row.isFolder ? NSWorkspace.shared.icon(for: .folder)
                : NSWorkspace.shared.icon(for: UTType(filenameExtension: (row.name as NSString).pathExtension) ?? .data)
        case "size": cell.textField?.stringValue = ArchiveWindow.bytes(row.size)
        case "packed": cell.textField?.stringValue = row.isFolder ? "" : row.packedSize.map(ArchiveWindow.bytes) ?? ""
        case "modified": cell.textField?.stringValue = String(row.modified.prefix(16))
        case "method": cell.textField?.stringValue = row.method
        default: cell.textField?.stringValue = row.crc
        }
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        var leading = cell.leadingAnchor
        if id.rawValue == "name" {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16), image.heightAnchor.constraint(equalToConstant: 16)
            ])
            leading = image.trailingAnchor
        } else {
            text.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            text.textColor = .secondaryLabelColor
        }
        if id.rawValue == "size" || id.rawValue == "packed" { text.alignment = .right }
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leading, constant: 5),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateStatus()
        window?.toolbar?.validateVisibleItems()
    }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        sortRows()
        tableView.reloadData()
    }
    func controlTextDidChange(_ notification: Notification) { refresh() }

    // MARK: Dragging files out

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow n: Int) -> NSPasteboardWriting? {
        // the password can't be asked during dragging
        if busy || n >= rows.count || (tree.hasEncryptedItems && password == nil) { return nil }
        let row = rows[n]
        let type = row.isFolder ? UTType.folder : UTType(filenameExtension: (row.name as NSString).pathExtension) ?? .data
        let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        provider.userInfo = [row.path, row.name, working!.path, password ?? ""]
        return provider
    }
    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider.userInfo as! [String])[1]
    }
    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { promiseQueue }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        let info = provider.userInfo as! [String]
        do {
            let r = try engine.extract(URL(fileURLWithPath: info[2]), paths: [info[0]], to: url.deletingLastPathComponent(),
                                       password: info[3].isEmpty ? nil : info[3], job: Job())
            if let file = r.urls.first, file.path != url.path, !FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.moveItem(at: file, to: url)
            }
            completionHandler(nil)
            if let w = r.warning {
                DispatchQueue.main.async {
                    if self.window?.attachedSheet == nil { self.showError("Some files were not extracted correctly.", w) }
                }
            }
        } catch {
            completionHandler(error)
            DispatchQueue.main.async {
                if self.window?.attachedSheet == nil {
                    self.showError("“\(info[1])” could not be extracted.", error.localizedDescription)
                }
            }
        }
    }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool { !busy && promiseQueue.operationCount == 0 }
    func windowWillClose(_ notification: Notification) { onClose?(self) }
}
