// CreatePanel.swift - save panel with compression options.

import AppKit

final class CreatePanel: NSObject {
    private let format = NSPopUpButton()
    private let level = NSPopUpButton()
    private let password = NSSecureTextField()
    private let repeated = NSSecureTextField()
    private let hideNames = NSButton(checkboxWithTitle: "Also hide file names", target: nil, action: nil)
    private let skipDSStore = NSButton(checkboxWithTitle: "Leave out .DS_Store files", target: nil, action: nil)
    private let volume = NSTextField()
    private let panel = NSSavePanel()
    private static let levels: [(String, Int)] = [
        ("Store (no compression)", 0), ("Fastest", 1), ("Fast", 3), ("Normal", 5), ("Maximum", 7), ("Ultra", 9)
    ]
    private(set) var view = NSView()

    override init() {
        super.init()
        format.addItems(withTitles: ArchiveFormat.allCases.map { $0.title })
        format.target = self
        format.action = #selector(formatChanged)
        level.addItems(withTitles: CreatePanel.levels.map { $0.0 })
        level.selectItem(at: 3)
        skipDSStore.state = .on
        password.placeholderString = "Optional"
        volume.placeholderString = "Optional, in MB"

        func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }
        let grid = NSGridView(views: [
            [label("Format:"), format], [label("Compression:"), level],
            [label("Password:"), password], [label("Repeat password:"), repeated],
            [NSGridCell.emptyContentView, hideNames],
            [label("Split into parts of:"), volume],
            [NSGridCell.emptyContentView, skipDSStore]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.translatesAutoresizingMaskIntoConstraints = false
        view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 230))
        view.addSubview(grid)
        for field in [password, repeated, volume] { field.widthAnchor.constraint(equalToConstant: 200).isActive = true }
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        formatChanged()
    }

    private var selectedFormat: ArchiveFormat { ArchiveFormat(rawValue: format.indexOfSelectedItem) ?? .sevenZip }

    @objc private func formatChanged() {
        let f = selectedFormat
        for control in [password, repeated] as [NSControl] { control.isEnabled = f.supportsPassword }
        hideNames.isEnabled = f == .sevenZip
        level.isEnabled = f.supportsLevel
        panel.nameFieldStringValue = CreatePanel.stripped(panel.nameFieldStringValue) + "." + f.fileExtension
    }

    private static func stripped(_ name: String) -> String {
        for f in ArchiveFormat.allCases where name.lowercased().hasSuffix("." + f.fileExtension) {
            return String(name.dropLast(f.fileExtension.count + 1))
        }
        return name
    }

    /// Returns nil and an explanation, if the fields are not correct.
    func options() -> (CreateOptions?, String) {
        var o = CreateOptions()
        o.format = selectedFormat
        o.level = CreatePanel.levels[level.indexOfSelectedItem].1
        o.skipDSStore = skipDSStore.state == .on
        if o.format.supportsPassword && !(password.stringValue.isEmpty && repeated.stringValue.isEmpty) {
            if password.stringValue != repeated.stringValue { return (nil, "The two passwords are different.") }
            o.password = password.stringValue
            o.encryptNames = o.format == .sevenZip && hideNames.state == .on
        }
        let size = volume.stringValue.trimmingCharacters(in: .whitespaces)
        if !size.isEmpty {
            guard let mb = Int(size), mb > 0, mb < 1_000_000 else { return (nil, "Enter the part size as a whole number of megabytes.") }
            o.volumeSizeMB = mb
        }
        return (o, "")
    }

    func begin(for sources: [URL], in window: NSWindow, completion: @escaping (URL, CreateOptions) -> Void) {
        let first = sources[0]
        let name = sources.count == 1 ? first.deletingPathExtension().lastPathComponent
            : first.deletingLastPathComponent().lastPathComponent
        panel.title = "New Archive"
        panel.prompt = "Create"
        panel.message = sources.count == 1 ? "Compress “\(first.lastPathComponent)”" : "Compress \(sources.count) items"
        panel.directoryURL = first.deletingLastPathComponent()
        panel.nameFieldStringValue = (name.isEmpty || name == "/" ? "Archive" : name)
        panel.accessoryView = view
        formatChanged()
        show(in: window, completion: completion)
    }

    private func show(in window: NSWindow, completion: @escaping (URL, CreateOptions) -> Void) {
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, var url = self.panel.url else { return }
            let (options, message) = self.options()
            guard let o = options else {
                let alert = NSAlert()
                alert.messageText = message
                alert.beginSheetModal(for: window) { _ in self.show(in: window, completion: completion) }
                return
            }
            // A name without the extension was not checked by the panel, so don't replace such file.
            if !url.lastPathComponent.lowercased().hasSuffix("." + o.format.fileExtension) {
                url = url.deletingLastPathComponent()
                    .appendingPathComponent(url.lastPathComponent + "." + o.format.fileExtension)
                if FileManager.default.fileExists(atPath: url.path) {
                    let alert = NSAlert()
                    alert.messageText = "“\(url.lastPathComponent)” already exists. Choose another name."
                    alert.beginSheetModal(for: window) { _ in self.show(in: window, completion: completion) }
                    return
                }
            }
            completion(url, o)
        }
    }
}
