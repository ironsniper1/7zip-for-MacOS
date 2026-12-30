// ProgressSheet.swift

import AppKit

final class ProgressSheet: NSObject {
    private let job: Job
    private let bar = NSProgressIndicator()
    private let button = NSButton(title: "Cancel", target: nil, action: nil)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 110), styleMask: [.titled],
                          backing: .buffered, defer: false)

    init(title: String, job: Job) {
        self.job = job
        super.init()
        window.isReleasedWhenClosed = false
        let label = NSTextField(labelWithString: title)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.isIndeterminate = true
        bar.maxValue = 100
        bar.startAnimation(nil)
        button.target = self
        button.action = #selector(cancel)
        button.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [label, bar, button])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        window.contentView = stack
        for v in [label, bar] as [NSView] { v.widthAnchor.constraint(equalToConstant: 340).isActive = true }
        job.onProgress = { [weak self] percent in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.bar.isIndeterminate = false
                self.bar.doubleValue = Double(percent)
            }
        }
    }

    @objc private func cancel() {
        button.isEnabled = false
        button.title = "Cancelling…"
        job.cancel()
    }
}
