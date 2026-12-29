// Run "swift Tools/MakeIcon.swift" from the project folder to regenerate the app icon.
// Optional arguments: path to AppIcon.icns, directory to keep the intermediate iconset in.
import AppKit

private typealias Pt = CGPoint
private let space = CGColorSpace(name: CGColorSpace.sRGB)!

private func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let rgb = [hex >> 16, hex >> 8, hex].map { CGFloat($0 & 255) / 255 }
    return CGColor(colorSpace: space, components: rgb + [alpha])!
}

private func path(_ x: CGFloat, _ y: CGFloat, _ draw: (CGMutablePath) -> Void) -> CGPath {
    let p = CGMutablePath()
    p.move(to: Pt(x: x, y: y))
    draw(p)
    return p
}

private extension CGMutablePath {
    func l(_ x: CGFloat, _ y: CGFloat) { addLine(to: Pt(x: x, y: y)) }
    func c(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: Pt(x: x, y: y), control1: Pt(x: x1, y: y1), control2: Pt(x: x2, y: y2))
    }
}

private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

private struct Artwork {
    let g: CGContext
    let size: Int

    func layer(_ work: () -> Void) {
        g.saveGState()
        work()
        g.restoreGState()
    }

    func fill(_ p: CGPath, _ tint: CGColor) {
        g.addPath(p)
        g.setFillColor(tint)
        g.fillPath()
    }

    func gradient(_ p: CGPath, _ top: Int, _ bottom: Int) {
        layer {
            g.addPath(p)
            g.clip()
            let bounds = p.boundingBoxOfPath
            let colors = [color(top), color(bottom)] as CFArray
            let grad = CGGradient(colorsSpace: space, colors: colors, locations: nil)!
            g.drawLinearGradient(grad, start: Pt(x: bounds.midX, y: bounds.minY),
                                 end: Pt(x: bounds.midX, y: bounds.maxY), options: [])
        }
    }

    // Shadows are specified in artwork units; CGContext measures these in device pixels.
    func shadow(_ p: CGPath, _ tint: CGColor, _ x: CGFloat, _ y: CGFloat, _ blur: CGFloat) {
        layer {
            let scale = hypot(g.ctm.a, g.ctm.b)
            g.setShadow(offset: CGSize(width: x * scale, height: -y * scale), blur: blur * scale, color: tint)
            fill(p, tint)
        }
    }

    var tile: CGPath {
        path(512, 100) { p in
            p.l(616, 100)
            p.c(722, 100, 775, 100, 830, 130)
            p.c(858, 145, 879, 166, 894, 194)
            p.c(924, 249, 924, 302, 924, 408)
            p.l(924, 616)
            p.c(924, 722, 924, 775, 894, 830)
            p.c(879, 858, 858, 879, 830, 894)
            p.c(775, 924, 722, 924, 616, 924)
            p.l(408, 924)
            p.c(302, 924, 249, 924, 194, 894)
            p.c(166, 879, 145, 858, 130, 830)
            p.c(100, 775, 100, 722, 100, 616)
            p.l(100, 408)
            p.c(100, 302, 100, 249, 130, 194)
            p.c(145, 166, 166, 145, 194, 130)
            p.c(249, 100, 302, 100, 408, 100)
            p.closeSubpath()
        }
    }

    func render() {
        let base = tile
        shadow(base, color(0x172238, 0.32), 0, 14, 26)
        shadow(base, color(0x172238, 0.23), 0, 3, 5)
        gradient(base, 0xf8f8f9, 0xf4f4f5)

        layer {
            g.addPath(base)
            g.clip()

            // Keep the horizontal cord on one pixel row in the smallest representations.
            let pixel = 1024 / CGFloat(size)
            let y = size <= 64 ? (floor(330 / pixel) + 0.5) * pixel : 330
            let weight = max(10, pixel)
            fill(rect(100, y - weight / 2, 824, weight), color(0x7d7d7e))

            let note = rect(250, y, 524, 780 - y, 9)
            shadow(note, color(0x493920, 0.41), 0, 21, 35)
            shadow(note, color(0x795219, 0.30), 0, 3, 5)
            gradient(note, 0xfee087, 0xfedf82)

            let height = max(56, 1.5 * pixel)
            let clip = rect(418, y - height / 2, 188, height, 3)
            shadow(clip, color(0x403a30, 0.43), 0, 6, 9)
            gradient(clip, 0xbebebf, 0xb9b9b8)
        }
    }
}

private func png(size: Int) throws -> Data {
    let pixels = max(size * 2, 256)
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(pixels))
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: -scale)
    Artwork(g: context, size: size).render()
    let result = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                           space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    result.interpolationQuality = .high
    result.draw(context.makeImage()!, in: CGRect(x: 0, y: 0, width: size, height: size))
    let rep = NSBitmapImageRep(cgImage: result.makeImage()!)
    guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

private func build() throws {
    let fm = FileManager.default
    let args = CommandLine.arguments
    let dest = URL(fileURLWithPath: args.count > 1 ? args[1] : "Resources/AppIcon.icns")
    let temp = args.count > 2 ? URL(fileURLWithPath: args[2], isDirectory: true) :
        fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let iconset = temp.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { if args.count < 3 { try? fm.removeItem(at: temp) } }
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
            try png(size: size * scale).write(to: iconset.appendingPathComponent(name))
        }
    }
    if args.contains("--preview") { return }
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", "-o", dest.path, iconset.path]
    try tool.run()
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    print("Generated \(dest.path)")
}

try build()
