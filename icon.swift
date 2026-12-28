// Draws the app icon: swift icon.swift out.png
import AppKit

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let g = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = g; g.imageInterpolation = .high

// A dark tile with the pin. Everything stays inside it, or macOS 26 puts the icon on a grey plate.
let t = NSAffineTransform(); t.translateX(by: 100, yBy: 100); t.concat()
let orange = NSColor(red: 1.0, green: 0.55, blue: 0.1, alpha: 1), dark = NSColor(white: 0.14, alpha: 1)
let badge = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(white: 0.10, alpha: 1), ending: NSColor(white: 0.23, alpha: 1))!.draw(in: badge, angle: 90)

// The ground: a flat ring under the pin's tip, open behind the pin
orange.setStroke()
let ground = NSBezierPath(); let flat = NSAffineTransform(); flat.translateX(by: 412, yBy: 208); flat.scaleX(by: 1, yBy: 0.36)
ground.appendArc(withCenter: .zero, radius: 235, startAngle: 128, endAngle: 52)
ground.transform(using: flat as AffineTransform); ground.lineWidth = 58; ground.lineCapStyle = .round; ground.stroke()

// The pin: a circle drawn down to a point
let c = NSPoint(x: 412, y: 500), r: CGFloat = 180, tip = NSPoint(x: 412, y: 200)
let pin = NSBezierPath()
pin.move(to: tip)
pin.curve(to: NSPoint(x: c.x - r, y: c.y), controlPoint1: NSPoint(x: c.x - 40, y: tip.y + 90), controlPoint2: NSPoint(x: c.x - r, y: c.y - 110))
pin.appendArc(withCenter: c, radius: r, startAngle: 180, endAngle: 0, clockwise: true)
pin.curve(to: tip, controlPoint1: NSPoint(x: c.x + r, y: c.y - 110), controlPoint2: NSPoint(x: c.x + 40, y: tip.y + 90))
pin.close(); pin.lineJoinStyle = .round
orange.setFill(); pin.fill()
dark.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - 74, y: c.y - 74, width: 148, height: 148)).fill()

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
