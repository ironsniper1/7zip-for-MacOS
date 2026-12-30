// MakeIcon.swift - usage: MakeIcon <folder.iconset>

import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let pixels = points * scale, s = CGFloat(pixels)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(white: 0.24, alpha: 1), ending: NSColor(white: 0.06, alpha: 1))!.draw(in: shape, angle: -90)
    let text = NSAttributedString(string: "7z", attributes: [
        .font: NSFont.systemFont(ofSize: s * 0.44, weight: .heavy), .foregroundColor: NSColor.white
    ])
    let size = text.size()
    text.draw(at: NSPoint(x: (s - size.width) / 2, y: (s - size.height) / 2 + s * 0.01))
    NSGraphicsContext.current!.flushGraphics()
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
