import AppKit
// Draws the MacEQ icon (1024px): five equalizer sliders on a dark blue rounded square.
let s = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s, pixelsHigh: s, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(deviceRed: r/255, green: g/255, blue: b/255, alpha: 1) }
func pill(_ r: NSRect, _ c: NSColor) { c.setFill(); let k = min(r.width, r.height) / 2; NSBezierPath(roundedRect: r, xRadius: k, yRadius: k).fill() }
let bg = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: rgb(18, 20, 34), ending: rgb(46, 52, 84))!.draw(in: bg, angle: 90)
for (i, level) in [CGFloat(0.35), 0.68, 0.5, 0.8, 0.42].enumerated() {
    let x = 232 + CGFloat(i) * 140, knob = 250 + 524 * level
    pill(NSRect(x: x - 19, y: 250, width: 38, height: 524), rgb(78, 86, 122))
    pill(NSRect(x: x - 19, y: 250, width: 38, height: knob - 250), rgb(44, 140, 255))
    pill(NSRect(x: x - 52, y: knob - 34, width: 104, height: 68), .white)
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
