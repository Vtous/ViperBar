import Cocoa

let outIcnsPath = CommandLine.arguments[1]

let entries: [(type: String, px: Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024),
]

func renderPNG(px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let inset = s * 0.08
    let bgRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: s * 0.22, yRadius: s * 0.22)
    let grad = NSGradient(
        starting: NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.15, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.07, alpha: 1.0)
    )!
    grad.draw(in: bgPath, angle: -90)

    NSColor(calibratedRed: 0.27, green: 0.84, blue: 0.17, alpha: 0.65).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.025)
    bgPath.stroke()

    let mw = s * 0.36
    let mh = s * 0.52
    let mx = (s - mw) / 2.0
    let my = (s - mh) / 2.0
    let mouseRect = NSRect(x: mx, y: my, width: mw, height: mh)
    let mousePath = NSBezierPath(roundedRect: mouseRect, xRadius: mw * 0.48, yRadius: mw * 0.48)
    NSColor(calibratedRed: 0.27, green: 0.84, blue: 0.17, alpha: 1.0).setStroke()
    mousePath.lineWidth = max(1.5, s * 0.045)
    mousePath.stroke()

    let ww = max(1.5, s * 0.055)
    let wh = s * 0.13
    let wheelRect = NSRect(x: (s - ww) / 2.0, y: my + mh * 0.62, width: ww, height: wh)
    let wheelPath = NSBezierPath(roundedRect: wheelRect, xRadius: ww / 2.0, yRadius: ww / 2.0)
    NSColor(calibratedRed: 0.27, green: 0.84, blue: 0.17, alpha: 1.0).setFill()
    wheelPath.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var body = Data()
for entry in entries {
    let png = renderPNG(px: entry.px)
    let chunkSize = UInt32(8 + png.count).bigEndian
    body.append(contentsOf: entry.type.utf8)
    withUnsafeBytes(of: chunkSize) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
let totalSize = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: totalSize) { icns.append(contentsOf: $0) }
icns.append(body)

try! icns.write(to: URL(fileURLWithPath: outIcnsPath), options: .atomic)
