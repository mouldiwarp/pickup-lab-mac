// Renders Resources/AppIcon.png (1024 px): gold line-art humbucker on an obsidian rounded tile,
// with a glowing resonant response curve above it. build-app.sh turns it into AppIcon.icns.
// Usage: swift scripts/make-icon.swift [output.png] [size]
import AppKit

let gold = NSColor(srgbRed: 0xC5 / 255, green: 0xA0 / 255, blue: 0x59 / 255, alpha: 1)
let haze = NSColor(srgbRed: 0x86 / 255, green: 0xA2 / 255, blue: 0xBD / 255, alpha: 1)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), inset = s * 0.09
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let tile = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(white: 0.17, alpha: 1), ending: NSColor(white: 0.06, alpha: 1))!.draw(in: tile, angle: -90)
    gold.withAlphaComponent(0.45).setStroke()
    tile.lineWidth = max(1, s * 0.008)
    tile.stroke()

    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    let w = body.width, h = body.height

    // Faint graph grid behind the curve.
    let grid = NSBezierPath()
    for i in 1...3 {
        let y = body.minY + h * (0.52 + 0.1 * CGFloat(i))
        grid.move(to: NSPoint(x: body.minX + w * 0.1, y: y)); grid.line(to: NSPoint(x: body.maxX - w * 0.1, y: y))
    }
    grid.lineWidth = max(1, s * 0.004)
    NSColor(white: 1, alpha: 0.07).setStroke()
    grid.stroke()

    // Response curve: flat, resonant peak, then roll-off (like a loaded Bode plot).
    let x0 = body.minX + w * 0.1, x1 = body.maxX - w * 0.1
    let base = body.minY + h * 0.64
    let curve = NSBezierPath()
    let n = 160
    for i in 0...n {
        let t = CGFloat(i) / CGFloat(n)
        let peak = 0.16 * exp(-pow((t - 0.62) / 0.085, 2))
        let roll = t > 0.62 ? -0.17 * pow((t - 0.62) / 0.38, 1.3) : 0
        let y = base + h * (peak + roll + 0.015 * t)
        let p = NSPoint(x: x0 + (x1 - x0) * t, y: y)
        i == 0 ? curve.move(to: p) : curve.line(to: p)
    }
    curve.lineWidth = s * 0.016
    curve.lineCapStyle = .round
    curve.lineJoinStyle = .round
    NSGraphicsContext.saveGraphicsState()
    let g2 = NSShadow(); g2.shadowColor = haze.withAlphaComponent(0.9); g2.shadowBlurRadius = s * 0.035; g2.set()
    haze.setStroke()
    curve.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // Humbucker from above: outer cover, two coils, slug and screw poles.
    let glow = NSShadow()
    glow.shadowColor = gold.withAlphaComponent(0.8)
    glow.shadowBlurRadius = s * 0.04
    glow.set()
    let pw = w * 0.70, ph = h * 0.34
    let pr = NSRect(x: body.midX - pw / 2, y: body.minY + h * 0.09, width: pw, height: ph)
    let outer = NSBezierPath(roundedRect: pr, xRadius: s * 0.04, yRadius: s * 0.04)
    outer.lineWidth = s * 0.018
    gold.setStroke()
    outer.stroke()

    // Mounting ears.
    for x in [pr.minX - s * 0.045, pr.maxX] {
        let ear = NSBezierPath(roundedRect: NSRect(x: x, y: pr.midY - s * 0.035, width: s * 0.045, height: s * 0.07),
                               xRadius: s * 0.02, yRadius: s * 0.02)
        ear.lineWidth = s * 0.012
        ear.stroke()
    }

    let coilH = ph * 0.36, coilW = pw * 0.86, gap = ph * 0.08
    let r = s * 0.022
    for (k, slotted) in [(0, false), (1, true)] {
        let cy = pr.midY + (k == 0 ? gap / 2 + coilH / 2 : -(gap / 2 + coilH / 2))
        let coil = NSBezierPath(roundedRect: NSRect(x: pr.midX - coilW / 2, y: cy - coilH / 2, width: coilW, height: coilH),
                                xRadius: coilH / 2, yRadius: coilH / 2)
        coil.lineWidth = s * 0.010
        gold.withAlphaComponent(0.85).setStroke()
        coil.stroke()
        for i in 0..<6 {
            let cx = pr.midX - coilW / 2 + coilW * (CGFloat(i) + 0.75) / 6.5
            let pole = NSRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)
            if slotted {
                gold.setStroke()
                let ring = NSBezierPath(ovalIn: pole); ring.lineWidth = s * 0.009; ring.stroke()
                let slot = NSBezierPath()
                slot.move(to: NSPoint(x: cx - r * 0.6, y: cy)); slot.line(to: NSPoint(x: cx + r * 0.6, y: cy))
                slot.lineWidth = s * 0.008; slot.lineCapStyle = .round; slot.stroke()
            } else {
                gold.setFill()
                NSBezierPath(ovalIn: pole).fill()
            }
        }
    }

    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "Resources/AppIcon.png"
let size = args.count > 2 ? Int(args[2]) ?? 1024 : 1024
try render(size).write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
