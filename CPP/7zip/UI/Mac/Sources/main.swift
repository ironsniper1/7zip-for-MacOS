// main.swift

import AppKit

guard let tool = Bundle.main.url(forAuxiliaryExecutable: "7zz") else {
    fatalError("7zz is missing from the app")
}
let app = NSApplication.shared
let delegate = AppDelegate(tool: tool)
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
