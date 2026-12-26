import Foundation
import AppKit
import CoreGraphics
import CoreImage

let root = URL(fileURLWithPath: "/Users/eleshvaishnav/.gemini/antigravity/scratch/backrooms-mac-port")
let assetsDir = root.appendingPathComponent("Resources/Assets.xcassets", isDirectory: true)
let fm = FileManager.default

func ensureDir(_ url: URL) throws {
    try fm.createDirectory(at: url, withIntermediateDirectories: true)
}

func writeJSON(_ obj: Any, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: url)
}

func makeContext(width: Int, height: Int) -> CGContext {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    return ctx
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AssetGen", code: 1)
    }
    try data.write(to: url)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func applyFilmGrainAndVignette(_ cgImage: CGImage, width: Int, height: Int, vignetteIntensity: CGFloat = 0.85, grainAlpha: CGFloat = 0.055) -> CGImage {
    let ci = CIContext()
    var img = CIImage(cgImage: cgImage)

    if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
        let cropped = noise.cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        let mono = cropped.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputGVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputBVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: grainAlpha)
        ])
        img = mono.composited(over: img)
    }

    if let vig = CIFilter(name: "CIVignette", parameters: [
        kCIInputImageKey: img,
        kCIInputIntensityKey: vignetteIntensity,
        kCIInputRadiusKey: 1.65
    ])?.outputImage {
        img = vig
    }

    return ci.createCGImage(img, from: CGRect(x: 0, y: 0, width: width, height: height)) ?? cgImage
}

/// 3D perspective projection for a classic liminal Backrooms Level 0 corridor.
func renderBackroomsBackdrop(width: Int, height: Int, vanishX: CGFloat, vanishY: CGFloat, blurRadius: CGFloat = 0) -> CGImage {
    let ctx = makeContext(width: width, height: height)
    let w = CGFloat(width)
    let h = CGFloat(height)
    let vx = w * vanishX
    let vy = h * vanishY

    func pt(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint {
        let invZ = 1.0 / max(z, 0.2)
        return CGPoint(x: vx + x * invZ * h * 0.62, y: vy + y * invZ * h * 0.62)
    }

    // Deep dark distant hallway end
    ctx.setFillColor(color(0.06, 0.055, 0.025))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

    // Back wall gradient (dim foggy mustard corridor turn)
    let zMax: CGFloat = 14.0
    let zMin: CGFloat = 0.72
    let halfW: CGFloat = 2.45
    let ceilY: CGFloat = 1.38
    let floorY: CGFloat = -1.25

    // Ceiling base gradient
    let ceilGrad = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0.28, 0.24, 0.10), color(0.09, 0.075, 0.03)] as CFArray,
        locations: [0, 1]
    )!
    ctx.saveGState()
    ctx.move(to: pt(-halfW, ceilY, zMin))
    ctx.addLine(to: pt(halfW, ceilY, zMin))
    ctx.addLine(to: pt(halfW, ceilY, zMax))
    ctx.addLine(to: pt(-halfW, ceilY, zMax))
    ctx.closePath()
    ctx.clip()
    ctx.drawLinearGradient(ceilGrad, start: pt(0, ceilY, zMin), end: pt(0, ceilY, zMax), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // Floor base gradient (damp worn brownish-beige carpet)
    let floorGrad = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0.26, 0.21, 0.09), color(0.07, 0.055, 0.022)] as CFArray,
        locations: [0, 1]
    )!
    ctx.saveGState()
    ctx.move(to: pt(-halfW, floorY, zMin))
    ctx.addLine(to: pt(halfW, floorY, zMin))
    ctx.addLine(to: pt(halfW, floorY, zMax))
    ctx.addLine(to: pt(-halfW, floorY, zMax))
    ctx.closePath()
    ctx.clip()
    ctx.drawLinearGradient(floorGrad, start: pt(0, floorY, zMin), end: pt(0, floorY, zMax), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // Left and right mustard wallpaper walls
    func drawWall(x: CGFloat, nearBright: CGFloat, farBright: CGFloat) {
        ctx.saveGState()
        ctx.move(to: pt(x, floorY, zMin))
        ctx.addLine(to: pt(x, ceilY, zMin))
        ctx.addLine(to: pt(x, ceilY, zMax))
        ctx.addLine(to: pt(x, floorY, zMax))
        ctx.closePath()
        ctx.clip()

        let grad = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            colors: [
                color(0.58 * nearBright, 0.49 * nearBright, 0.19 * nearBright),
                color(0.28 * farBright, 0.23 * farBright, 0.08 * farBright),
                color(0.08, 0.065, 0.025)
            ] as CFArray,
            locations: [0, 0.62, 1]
        )!
        ctx.drawLinearGradient(grad, start: pt(x, 0, zMin), end: pt(x, 0, zMax), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        // Subtle wallpaper vertical stripes / seams
        ctx.setLineWidth(1.5)
        var z: CGFloat = 0.85
        while z < zMax {
            let alpha = max(0.02, 0.16 * (1 - z / zMax))
            ctx.setStrokeColor(color(0.20, 0.15, 0.04, alpha))
            ctx.move(to: pt(x, floorY, z))
            ctx.addLine(to: pt(x, ceilY, z))
            ctx.strokePath()
            z += 0.34
        }

        // Subtle horizontal damp stain near bottom
        let dampGrad = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            colors: [color(0.10, 0.07, 0.02, 0.55), color(0.10, 0.07, 0.02, 0.0)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(dampGrad, start: CGPoint(x: vx, y: h * 0.18), end: CGPoint(x: vx, y: h * 0.48), options: [])

        // Baseboard molding
        ctx.setFillColor(color(0.14, 0.11, 0.045, 0.88))
        ctx.move(to: pt(x, floorY, zMin))
        ctx.addLine(to: pt(x, floorY + 0.11, zMin))
        ctx.addLine(to: pt(x, floorY + 0.11, zMax))
        ctx.addLine(to: pt(x, floorY, zMax))
        ctx.closePath()
        ctx.fillPath()

        ctx.restoreGState()
    }

    drawWall(x: -halfW, nearBright: 0.92, farBright: 0.72)
    drawWall(x: halfW, nearBright: 1.05, farBright: 0.78)

    // Acoustic ceiling tile grid
    ctx.setLineWidth(1.4)
    for xi in stride(from: -halfW, through: halfW, by: 0.61) {
        ctx.setStrokeColor(color(0.08, 0.065, 0.025, 0.55))
        ctx.move(to: pt(xi, ceilY, zMin))
        ctx.addLine(to: pt(xi, ceilY, zMax))
        ctx.strokePath()
    }
    for zi in stride(from: zMin, through: zMax, by: 0.85) {
        let a = max(0.06, 0.45 * (1 - zi / zMax))
        ctx.setStrokeColor(color(0.08, 0.065, 0.025, a))
        ctx.move(to: pt(-halfW, ceilY, zi))
        ctx.addLine(to: pt(halfW, ceilY, zi))
        ctx.strokePath()
    }

    // Recessed buzzing fluorescent ceiling panels + soft warm light pools
    let lightZPositions: [CGFloat] = [1.45, 3.1, 4.9, 7.1, 9.8]
    for (idx, lz) in lightZPositions.enumerated() {
        let intensity: CGFloat = idx == 2 ? 0.55 : (idx == 4 ? 0.72 : 1.0) // subtle flickering bulb
        for lx in [-0.95, 0.95] as [CGFloat] {
            let p1 = pt(lx - 0.34, ceilY - 0.004, lz)
            let p2 = pt(lx + 0.34, ceilY - 0.004, lz)
            let p3 = pt(lx + 0.34, ceilY - 0.004, lz + 0.62)
            let p4 = pt(lx - 0.34, ceilY - 0.004, lz + 0.62)

            // Volumetric glow halo
            let center = pt(lx, ceilY - 0.02, lz + 0.31)
            let radius = (h * 0.54) / lz
            let glow = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                colors: [
                    color(1.0, 0.93, 0.60, 0.50 * intensity),
                    color(0.95, 0.76, 0.24, 0.16 * intensity),
                    color(0.95, 0.76, 0.24, 0.0)
                ] as CFArray,
                locations: [0, 0.38, 1]
            )!
            ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])

            // Bright fluorescent tube rectangle + thin dark recessed housing frame
            ctx.setFillColor(color(1.0, 0.97, 0.80, 0.96 * intensity))
            ctx.move(to: p1); ctx.addLine(to: p2); ctx.addLine(to: p3); ctx.addLine(to: p4); ctx.closePath()
            ctx.fillPath()
            ctx.setStrokeColor(color(0.18, 0.14, 0.05, 0.55))
            ctx.setLineWidth(max(1.0, 3.0 / lz))
            ctx.move(to: p1); ctx.addLine(to: p2); ctx.addLine(to: p3); ctx.addLine(to: p4); ctx.closePath()
            ctx.strokePath()

            // Floor reflection pool
            let fc = pt(lx, floorY + 0.01, lz + 0.35)
            let fr = (h * 0.60) / lz
            let fglow = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                colors: [
                    color(0.98, 0.82, 0.34, 0.18 * intensity),
                    color(0.98, 0.82, 0.34, 0.0)
                ] as CFArray,
                locations: [0, 1]
            )!
            ctx.drawRadialGradient(fglow, startCenter: fc, startRadius: 0, endCenter: fc, endRadius: fr, options: [])
        }
    }

    // Distant atmospheric amber haze (drawn before foreground pillars so pillars stay crisp)
    let haze = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [
            color(0.56, 0.45, 0.16, 0.34),
            color(0.08, 0.06, 0.02, 0.0)
        ] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(haze, startCenter: CGPoint(x: vx, y: vy), startRadius: 0, endCenter: CGPoint(x: vx, y: vy), endRadius: h * 0.72, options: [])

    // Back receding pillar & shadowed turn (occludes distant lights properly)
    let pillarZ: CGFloat = 5.4
    let pillarLeft: CGFloat = 0.52
    let pillarRight: CGFloat = 2.45
    let pillarGrad = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0.36, 0.29, 0.11), color(0.22, 0.18, 0.065)] as CFArray,
        locations: [0, 1]
    )!
    ctx.saveGState()
    ctx.move(to: pt(pillarLeft, floorY, pillarZ))
    ctx.addLine(to: pt(pillarRight, floorY, pillarZ))
    ctx.addLine(to: pt(pillarRight, ceilY, pillarZ))
    ctx.addLine(to: pt(pillarLeft, ceilY, pillarZ))
    ctx.closePath()
    ctx.clip()
    ctx.drawLinearGradient(pillarGrad, start: pt(pillarLeft, 0, pillarZ), end: pt(pillarRight, 0, pillarZ), options: [])
    ctx.setFillColor(color(0.11, 0.085, 0.035))
    ctx.move(to: pt(pillarLeft, floorY, pillarZ))
    ctx.addLine(to: pt(pillarRight, floorY, pillarZ))
    ctx.addLine(to: pt(pillarRight, floorY + 0.11, pillarZ))
    ctx.addLine(to: pt(pillarLeft, floorY + 0.11, pillarZ))
    ctx.closePath()
    ctx.fillPath()
    ctx.restoreGState()

    // Soft edge highlight on the inner corner of the back pillar
    ctx.setStrokeColor(color(0.75, 0.62, 0.24, 0.28))
    ctx.setLineWidth(1.5)
    ctx.move(to: pt(pillarLeft, floorY, pillarZ))
    ctx.addLine(to: pt(pillarLeft, ceilY, pillarZ))
    ctx.strokePath()

    // Left foreground dividing pillar (proper depth occlusion)
    let lpZ: CGFloat = 2.6
    ctx.saveGState()
    ctx.move(to: pt(-halfW, floorY, lpZ))
    ctx.addLine(to: pt(-1.55, floorY, lpZ))
    ctx.addLine(to: pt(-1.55, ceilY, lpZ))
    ctx.addLine(to: pt(-halfW, ceilY, lpZ))
    ctx.closePath()
    ctx.clip()
    let lpGrad = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0.28, 0.23, 0.085), color(0.16, 0.13, 0.048)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawLinearGradient(lpGrad, start: pt(-1.55, 0, lpZ), end: pt(-halfW, 0, lpZ), options: [])
    ctx.setFillColor(color(0.09, 0.07, 0.025))
    ctx.move(to: pt(-halfW, floorY, lpZ))
    ctx.addLine(to: pt(-1.55, floorY, lpZ))
    ctx.addLine(to: pt(-1.55, floorY + 0.11, lpZ))
    ctx.addLine(to: pt(-halfW, floorY + 0.11, lpZ))
    ctx.closePath()
    ctx.fillPath()
    ctx.restoreGState()

    guard var out = ctx.makeImage() else { fatalError("image failed") }

    if blurRadius > 0 {
        let ci = CIContext()
        let blurred = CIImage(cgImage: out)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: blurRadius)
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        out = ci.createCGImage(blurred, from: CGRect(x: 0, y: 0, width: width, height: height)) ?? out
    }

    return applyFilmGrainAndVignette(out, width: width, height: height, vignetteIntensity: 0.9, grainAlpha: 0.045)
}

func renderAppIcon(size: Int) -> CGImage {
    let ctx = makeContext(width: size, height: size)
    let s = CGFloat(size)

    // Deep atmospheric dark-amber base
    let bg = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0.14, 0.11, 0.04), color(0.04, 0.035, 0.02)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(bg, startCenter: CGPoint(x: s * 0.5, y: s * 0.52), startRadius: 0, endCenter: CGPoint(x: s * 0.5, y: s * 0.5), endRadius: s * 0.78, options: [])

    // Glowing liminal doorway portal receding into nested corridors
    let cx = s * 0.5
    let topY = s * 0.78
    let botY = s * 0.18
    let outerW = s * 0.42

    // Floor reflection
    let refl = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0.96, 0.76, 0.24, 0.48), color(0.96, 0.76, 0.24, 0.0)] as CFArray,
        locations: [0, 1]
    )!
    ctx.drawRadialGradient(refl, startCenter: CGPoint(x: cx, y: botY), startRadius: 0, endCenter: CGPoint(x: cx, y: botY - s * 0.04), endRadius: s * 0.44, options: [])

    // Nested perspective corridor frames
    let layers = 5
    for i in 0..<layers {
        let t = CGFloat(i) / CGFloat(layers)
        let scale = pow(0.76, CGFloat(i))
        let halfW = outerW * 0.5 * scale
        let yTop = s * 0.48 + (topY - s * 0.48) * scale
        let yBot = s * 0.48 - (s * 0.48 - botY) * scale
        let rect = CGRect(x: cx - halfW, y: yBot, width: halfW * 2, height: yTop - yBot)

        let lum = 0.20 + 0.74 * t
        ctx.setFillColor(color(0.96 * lum, 0.78 * lum, 0.24 * lum, 0.92))
        ctx.fill(rect)

        ctx.setStrokeColor(color(0.08, 0.06, 0.02, 0.45))
        ctx.setLineWidth(max(2, s * 0.008 * scale))
        ctx.stroke(rect)

        // Tiny glowing ceiling fluorescent strip inside each frame
        if i < layers - 1 {
            let sw = halfW * 0.72
            let sh = max(4, s * 0.024 * scale)
            let strip = CGRect(x: cx - sw * 0.5, y: yTop - sh * 1.45, width: sw, height: sh)
            ctx.setFillColor(color(1.0, 0.97, 0.84, 0.95))
            ctx.fill(strip)
        }
    }

    // Soft bloom over the center portal
    let bloom = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(1.0, 0.92, 0.55, 0.55), color(0.96, 0.75, 0.24, 0.12), color(0.96, 0.75, 0.24, 0.0)] as CFArray,
        locations: [0, 0.45, 1]
    )!
    ctx.drawRadialGradient(bloom, startCenter: CGPoint(x: cx, y: s * 0.50), startRadius: 0, endCenter: CGPoint(x: cx, y: s * 0.50), endRadius: s * 0.48, options: [])

    guard let raw = ctx.makeImage() else { fatalError("icon failed") }
    return applyFilmGrainAndVignette(raw, width: size, height: size, vignetteIntensity: 0.65, grainAlpha: 0.03)
}

// Write Asset Catalog
try ensureDir(assetsDir)
try writeJSON(["info": ["author": "xcode", "version": 1]], to: assetsDir.appendingPathComponent("Contents.json"))

// StartBackground
let startDir = assetsDir.appendingPathComponent("StartBackground.imageset", isDirectory: true)
try ensureDir(startDir)
let startImg = renderBackroomsBackdrop(width: 2240, height: 1380, vanishX: 0.71, vanishY: 0.51)
try savePNG(startImg, to: startDir.appendingPathComponent("StartBackground.png"))
try writeJSON([
    "images": [["filename": "StartBackground.png", "idiom": "universal"]],
    "info": ["author": "xcode", "version": 1]
], to: startDir.appendingPathComponent("Contents.json"))

// SettingsBackground
let settingsDir = assetsDir.appendingPathComponent("SettingsBackground.imageset", isDirectory: true)
try ensureDir(settingsDir)
let settingsImg = renderBackroomsBackdrop(width: 1600, height: 1000, vanishX: 0.55, vanishY: 0.50, blurRadius: 10)
try savePNG(settingsImg, to: settingsDir.appendingPathComponent("SettingsBackground.png"))
try writeJSON([
    "images": [["filename": "SettingsBackground.png", "idiom": "universal"]],
    "info": ["author": "xcode", "version": 1]
], to: settingsDir.appendingPathComponent("Contents.json"))

// Master Icon
let masterIcon = renderAppIcon(size: 1024)

// HomeIcon
let homeIconDir = assetsDir.appendingPathComponent("HomeIcon.imageset", isDirectory: true)
try ensureDir(homeIconDir)
try savePNG(masterIcon, to: homeIconDir.appendingPathComponent("HomeIcon.png"))
try writeJSON([
    "images": [["filename": "HomeIcon.png", "idiom": "universal"]],
    "info": ["author": "xcode", "version": 1]
], to: homeIconDir.appendingPathComponent("Contents.json"))

// AppIcon.appiconset
let iconSetDir = assetsDir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
try ensureDir(iconSetDir)
let specs: [(Int, String, String)] = [
    (16, "16x16", "1x"), (32, "16x16", "2x"),
    (32, "32x32", "1x"), (64, "32x32", "2x"),
    (128, "128x128", "1x"), (256, "128x128", "2x"),
    (256, "256x256", "1x"), (512, "256x256", "2x"),
    (512, "512x512", "1x"), (1024, "512x512", "2x")
]
var iconImages: [[String: String]] = []
for (px, sz, sc) in specs {
    let fname = "icon_\(sz)_\(sc).png"
    let ctx = makeContext(width: px, height: px)
    ctx.interpolationQuality = .high
    ctx.draw(masterIcon, in: CGRect(x: 0, y: 0, width: px, height: px))
    try savePNG(ctx.makeImage()!, to: iconSetDir.appendingPathComponent(fname))
    iconImages.append([
        "filename": fname,
        "idiom": "mac",
        "scale": sc,
        "size": sz
    ])
}
try writeJSON([
    "images": iconImages,
    "info": ["author": "xcode", "version": 1]
], to: iconSetDir.appendingPathComponent("Contents.json"))

print("Generated all Backrooms assets in \(assetsDir.path)")
