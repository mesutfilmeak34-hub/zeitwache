// Zeichnet das App-Symbol (dunkle Kachel mit oranger Sanduhr) als 1024er PNG.
// Aufruf: swift symbol.swift ausgabe.png

import Cocoa

let seite: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(seite), pixelsHigh: Int(seite), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Kachel im macOS-Raster (824 von 1024, Rand für den Schatten)
let kachel = CGRect(x: 100, y: 100, width: 824, height: 824)
let form = CGPath(roundedRect: kachel, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor(white: 0, alpha: 0.3).cgColor)
ctx.addPath(form)
ctx.setFillColor(NSColor(srgbRed: 0.09, green: 0.094, blue: 0.114, alpha: 1).cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(form)
ctx.clip()
let verlauf = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [
    NSColor(srgbRed: 0.16, green: 0.165, blue: 0.2, alpha: 1).cgColor,
    NSColor(srgbRed: 0.075, green: 0.078, blue: 0.094, alpha: 1).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(verlauf, start: CGPoint(x: 0, y: kachel.maxY), end: CGPoint(x: 0, y: kachel.minY), options: [])
ctx.restoreGState()

// Sanduhr, entworfen auf 128er Raster (y von oben), hier auf die Kachel umgerechnet
let s = kachel.width / 128
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: kachel.minX + x * s, y: kachel.maxY - y * s) }
let orange = NSColor(srgbRed: 0.961, green: 0.647, blue: 0.141, alpha: 1)

for y in [18.0, 97.0] {
    let balken = CGPath(roundedRect: CGRect(x: kachel.minX + 30 * s, y: kachel.maxY - (y + 13) * s, width: 68 * s, height: 13 * s),
                        cornerWidth: 6.5 * s, cornerHeight: 6.5 * s, transform: nil)
    ctx.addPath(balken)
    ctx.setFillColor(orange.cgColor)
    ctx.fillPath()
}

func dreieck(_ punkte: [CGPoint], _ deckkraft: CGFloat) {
    let pfad = CGMutablePath()
    pfad.addLines(between: punkte)
    pfad.closeSubpath()
    ctx.addPath(pfad)
    ctx.setFillColor(orange.withAlphaComponent(deckkraft).cgColor)
    ctx.setStrokeColor(orange.withAlphaComponent(deckkraft).cgColor)
    ctx.setLineWidth(6 * s)
    ctx.setLineJoin(.round)
    ctx.drawPath(using: .fillStroke)
}
dreieck([p(40, 31), p(88, 31), p(64, 63)], 0.38)
dreieck([p(64, 65.5), p(88, 97), p(40, 97)], 1)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
