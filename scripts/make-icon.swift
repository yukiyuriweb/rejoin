// Draws a 1024x1024 icon. Usage: swift scripts/make-icon.swift <out.png> [variant]
import AppKit

enum Variant: String {
    case mac, android, foreground, background, monochrome

    var artworkScale: CGFloat {
        switch self {
        case .mac, .background: 1
        case .android: 0.95
        case .foreground, .monochrome: 0.78
        }
    }
}

let variant = CommandLine.arguments.count > 2 ? Variant(rawValue: CommandLine.arguments[2])! : .mac
let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
    // macOS icon grid: an 824-point rounded square on a 1024 canvas
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    if variant == .mac {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 24
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    if variant == .mac || variant == .android || variant == .background {
        NSGradient(colors: [
            NSColor(red: 0.13, green: 0.16, blue: 0.32, alpha: 1),
            NSColor(red: 0.05, green: 0.06, blue: 0.12, alpha: 1),
        ])!.draw(in: variant == .mac ? shape : NSBezierPath(rect: bounds), angle: -90)
    }
    if variant == .background { return true }

    // Center the artwork inside the adaptive icon's mask-safe area.
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let transform = NSAffineTransform()
    let inset = (size - size * variant.artworkScale) / 2
    transform.translateX(by: inset, yBy: inset)
    transform.scale(by: variant.artworkScale)
    transform.concat()

    // Three cards for the session list, fainter toward the bottom
    let accent = NSColor(red: 0.36, green: 0.85, blue: 0.75, alpha: 1)
    let cardX: CGFloat = 200, cardW: CGFloat = 624, cardH: CGFloat = 150
    for (i, y) in [CGFloat(600), 410, 220].enumerated() {
        let card = NSBezierPath(roundedRect: NSRect(x: cardX, y: y, width: cardW, height: cardH), xRadius: 40, yRadius: 40)
        let opacity: [CGFloat] = variant == .monochrome ? [1, 0.68, 0.42] : [0.95, 0.28, 0.14]
        NSColor.white.withAlphaComponent(opacity[i]).setFill()
        card.fill()
        if i > 0 {
            // A bar standing in for the title
            let line = NSBezierPath(roundedRect: NSRect(x: cardX + 60, y: y + 60, width: [380, 280][i - 1], height: 30), xRadius: 15, yRadius: 15)
            NSColor.white.withAlphaComponent(0.35).setFill()
            line.fill()
        }
    }

    // A ">_" prompt on the top card
    if variant == .monochrome {
        NSGraphicsContext.current?.cgContext.setBlendMode(.destinationOut)
    }
    let font = NSFont.monospacedSystemFont(ofSize: 120, weight: .heavy)
    let prompt = NSAttributedString(string: ">_", attributes: [
        .font: font,
        .foregroundColor: NSColor(red: 0.09, green: 0.11, blue: 0.22, alpha: 1),
    ])
    let ps = prompt.size()
    prompt.draw(at: NSPoint(x: cardX + 60, y: 600 + (cardH - ps.height) / 2))

    // An accent dot on the right for the copy button
    let dot = NSBezierPath(ovalIn: NSRect(x: cardX + cardW - 60 - 70, y: 600 + (cardH - 70) / 2, width: 70, height: 70))
    accent.setFill()
    dot.fill()
    return true
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
