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
    let small: Bool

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

    func stroke(_ p: CGPath, _ tint: CGColor, _ width: CGFloat) {
        g.addPath(p)
        g.setLineWidth(width)
        g.setStrokeColor(tint)
        g.strokePath()
    }

    func gradient(_ p: CGPath, from: Pt, to: Pt, _ colors: [CGColor], _ stops: [CGFloat]? = nil) {
        layer {
            g.addPath(p)
            g.clip()
            let grad = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
            g.drawLinearGradient(grad, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    func light(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hue: Int, _ strength: CGFloat) {
        let center = Pt(x: x, y: y)
        let stops = [color(hue, strength), color(hue, 0)]
        let gradient = CGGradient(colorsSpace: space, colors: stops as CFArray, locations: nil)!
        g.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                             endCenter: center, endRadius: radius, options: [])
    }

    // The outer edge catches light from above and below. A broader band just
    // inside it simulates refraction through a rounded glass surface.
    func rim(_ p: CGPath, _ width: CGFloat, from: Pt, to: Pt) {
        for (fraction, strength) in [(1.0, 0.14), (0.64, 0.12), (0.32, 0.19), (0.17, 0.66)] {
            let ring = p.copy(strokingWithWidth: width * 2 * fraction, lineCap: .round,
                              lineJoin: .round, miterLimit: 1)
            gradient(ring, from: from, to: to, [
                color(0xffffff, strength), color(0xffffff, strength * 0.85),
                color(0xffffff, strength * 0.05), color(0xe5fff8, strength)
            ], [0, 0.14, 0.53, 0.95])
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
        g.setLineJoin(.round)
        g.setLineCap(.round)
        shadow(tile, color(0x071825, 0.50), 0, 13, 23)
        shadow(tile, color(0x142e38, 0.44), 0, 3, 5)
        layer {
            g.addPath(tile)
            g.clip()
            gradient(tile, from: Pt(x: 328, y: 80), to: Pt(x: 640, y: 980),
                     [color(0x6acfb8), color(0x1da693), color(0x087270), color(0x064d50)])
            light(186, 176, 530, 0xadffed, 0.60)
            light(895, 794, 430, 0x6de3c4, 0.52)
            light(110, 800, 330, 0x004565, 0.49)
            light(806, 123, 275, 0x178692, 0.48)
            rope()
            paper()
            peg()
            let reflection = path(70, 70) { p in
                p.l(965, 70)
                p.l(965, 176)
                p.c(723, 145, 350, 223, 70, 497)
                p.closeSubpath()
            }
            gradient(reflection, from: Pt(x: 197, y: 123), to: Pt(x: 383, y: 363),
                     [color(0xffffff, 0.19), color(0xffffff, 0.04)])
            rim(tile, 24, from: Pt(x: 170, y: 180), to: Pt(x: 850, y: 825))
        }
    }

    func rope() {
        func cable(_ offset: CGFloat) -> CGPath {
            path(40, 235 + offset) { $0.c(324, 351 + offset, 626, 380 + offset, 984, 199 + offset) }
        }
        let width: CGFloat = small ? 34 : 25
        let base = cable(0)
        shadow(base.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1),
               color(0x072f2f, 0.69), 3, 12, 12)
        stroke(base, color(0xa46a30), width + 2)
        stroke(cable(-2), color(0xe8bb76), width - 3)
        stroke(cable(-6), color(0xffe4a3), width * 0.48)
        guard !small else { return }
        // A spiral strand follows the local tangent of the sagging rope.
        for i in 0...62 {
            let t = CGFloat(i) / 62
            let u = 1 - t
            let x = 40*u*u*u + 972*t*u*u + 1878*t*t*u + 984*t*t*t
            let y = 235*u*u*u + 1053*t*u*u + 1140*t*t*u + 199*t*t*t
            let angle = atan2(116*u*u + 58*t*u - 181*t*t, 284*u*u + 604*t*u + 358*t*t)
            layer {
                g.translateBy(x: x, y: y)
                g.rotate(by: angle)
                let seam = path(-6, 12) { $0.c(-4, 1, 4, -8, 7, -11) }
                stroke(seam, color(0x613515, 0.35), 3)
                stroke(path(-3, 8) { $0.c(-1, 0, 6, -7, 10, -9) }, color(0xfff8d3, 0.68), 3)
            }
        }
    }

    func paper() {
        layer {
            g.translateBy(x: 510, y: 542)
            g.rotate(by: 0.097)
            g.translateBy(x: -510, y: -542)
            let sheet = path(264, 305) { p in
                p.c(427, 309, 580, 302, 750, 305)
                p.c(762, 305, 768, 311, 768, 321)
                p.c(763, 451, 767, 574, 758, 677)
                p.c(748, 744, 694, 788, 628, 796)
                p.c(515, 806, 347, 796, 234, 776)
                p.c(221, 774, 218, 767, 222, 755)
                p.c(249, 669, 251, 466, 249, 320)
                p.c(249, 308, 254, 305, 264, 305)
                p.closeSubpath()
            }
            shadow(sheet, color(0x062423, 0.79), 8, 24, 32)
            shadow(sheet, color(0x123633, 0.61), 4, 9, 10)
            layer {
                g.translateBy(x: 0, y: 5)
                fill(sheet, color(0xc79740))
            }
            gradient(sheet, from: Pt(x: 361, y: 305), to: Pt(x: 388, y: 793),
                     [color(0xffedab), color(0xfff4bc), color(0xffeb93), color(0xffd965), color(0xffec88)],
                     [0, 0.17, 0.66, 0.94, 1])
            layer {
                g.addPath(sheet)
                g.clip()
                light(329, 349, 259, 0xfffdf4, 0.40)
                light(729, 522, 190, 0xfff6ed, 0.23)
                rim(sheet, 17, from: Pt(x: 246, y: 324), to: Pt(x: 723, y: 737))
                let curl = path(622, 797) { p in
                    p.c(670, 781, 668, 750, 665, 710)
                    p.c(663, 694, 671, 687, 685, 687)
                    p.c(727, 688, 745, 685, 759, 666)
                    p.c(753, 736, 693, 795, 622, 797)
                    p.closeSubpath()
                }
                shadow(curl, color(0xa85b15, 0.72), -6, -4, 14)
                gradient(curl, from: Pt(x: 663, y: 687), to: Pt(x: 731, y: 753),
                         [color(0xfffdf1), color(0xfff3c1), color(0xe5a53b)], [0, 0.56, 1])
                stroke(curl, color(0xfffdf0, 0.64), 3)
            }
            let width: CGFloat = small ? 34 : 24
            let lines = [
                path(350, 484) { $0.c(459, 474, 545, 477, 653, 474) },
                path(343, 566) { $0.c(439, 557, 528, 558, 626, 553) },
                path(337, 649) { $0.c(393, 643, 429, 644, 486, 642) }
            ]
            for line in lines {
                layer {
                    g.translateBy(x: 0, y: 4)
                    stroke(line, color(0xfffdf0, 0.75), width)
                }
                stroke(line, color(0x663c18, 0.96), width)
                layer {
                    g.translateBy(x: 0, y: 2)
                    stroke(line, color(0x9a602f, 0.95), width - 3)
                }
            }
        }
    }

    func peg() {
        layer {
            g.translateBy(x: 513, y: 296)
            g.rotate(by: -0.106)
            let thickness = rect(-51, -139, 104, 267, 15)
            shadow(thickness, color(0x623509, 0.66), 9, 14, 16)
            shadow(thickness, color(0x3f270e, 0.52), 3, 6, 5)
            gradient(thickness, from: Pt(x: -37, y: -130), to: Pt(x: 52, y: 119),
                     [color(0xea9e52), color(0xa0571d), color(0x804014)])
            let face = rect(-52, -143, 98, 261, 12)
            gradient(face, from: Pt(x: -49, y: -140), to: Pt(x: -42, y: 112),
                     [color(0xffdfa1), color(0xf5ad59), color(0xce772d), color(0xf5a550), color(0xe48b36)],
                     [0, 0.32, 0.50, 0.68, 1])
            layer {
                g.addPath(face)
                g.clip()
                if !small {
                    for i in 0..<12 {
                        let x = CGFloat(i) * 8 - 47
                        let grain = path(x, -145) { $0.c(x + 9, -50, x - 5, 57, x + 4, 126) }
                        stroke(grain, color(i % 2 == 0 ? 0xad602b : 0xffdb8e, 0.27), i % 3 == 0 ? 4 : 2)
                    }
                }
                stroke(face, color(0xffecbb, 0.7), 7)
                rim(face, 9, from: Pt(x: -46, y: -140), to: Pt(x: 43, y: 86))
            }
            // Two turns of the steel hinge, highlighted along their curved upper edges.
            for y in [-23.0, -6.0] {
                let metal = rect(-56, y, 112, 16, 6)
                shadow(metal, color(0x633008, 0.85), 2, 4, 5)
                gradient(metal, from: Pt(x: 0, y: y), to: Pt(x: 0, y: y + 16),
                         [color(0x786a57), color(0xfff9e6), color(0xb8aea2), color(0x615951)],
                         [0, 0.27, 0.62, 1])
            }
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
    Artwork(g: context, small: size <= 32).render()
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
