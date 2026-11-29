import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments[1]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
let lime = color(0.776, 1.0, 0.282)

// Background: deep charcoal radial gradient (full bleed; iOS applies the rounded mask).
let bg = CGGradient(colorsSpace: rgb, colors: [color(0.13, 0.15, 0.16), color(0.035, 0.04, 0.045)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(bg, startCenter: CGPoint(x: size * 0.42, y: size * 0.62), startRadius: 0,
                       endCenter: CGPoint(x: size / 2, y: size / 2), endRadius: size * 0.75, options: [.drawsAfterEndLocation])

let center = CGPoint(x: size / 2, y: size / 2)
let radius: CGFloat = 335
let line: CGFloat = 64

// Ring track
ctx.setLineCap(.round)
ctx.setLineWidth(line)
ctx.setStrokeColor(color(0.776, 1.0, 0.282, 0.14))
ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()

// Ring progress (~75%), starting at 12 o'clock going clockwise, with a soft glow.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 40, color: color(0.776, 1.0, 0.282, 0.55))
ctx.setStrokeColor(lime)
let start = CGFloat.pi / 2
ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: start - .pi * 1.5, clockwise: true)
ctx.strokePath()
ctx.restoreGState()

// Dumbbell, rotated for energy.
ctx.saveGState()
ctx.translateBy(x: center.x, y: center.y)
ctx.rotate(by: -.pi / 5)
let white = color(0.96, 0.97, 0.94)
func rr(_ r: CGRect, _ c: CGFloat) { ctx.addPath(CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)) }
ctx.setFillColor(white)
rr(CGRect(x: -150, y: -24, width: 300, height: 48), 24)                   // handle
for sign in [-1.0, 1.0] as [CGFloat] {
    rr(CGRect(x: sign > 0 ? 120 : -120 - 62, y: -125, width: 62, height: 250), 26)   // inner plate
    rr(CGRect(x: sign > 0 ? 194 : -194 - 46, y: -88, width: 46, height: 176), 20)     // outer plate
}
ctx.fillPath()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote", out)
