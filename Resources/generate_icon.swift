import AppKit
import CoreGraphics
import Foundation

struct IconSpec {
    let filename: String
    let pixels: Int
}

let iconSpecs: [IconSpec] = [
    IconSpec(filename: "icon_16x16.png", pixels: 16),
    IconSpec(filename: "icon_16x16@2x.png", pixels: 32),
    IconSpec(filename: "icon_32x32.png", pixels: 32),
    IconSpec(filename: "icon_32x32@2x.png", pixels: 64),
    IconSpec(filename: "icon_128x128.png", pixels: 128),
    IconSpec(filename: "icon_128x128@2x.png", pixels: 256),
    IconSpec(filename: "icon_256x256.png", pixels: 256),
    IconSpec(filename: "icon_256x256@2x.png", pixels: 512),
    IconSpec(filename: "icon_512x512.png", pixels: 512),
    IconSpec(filename: "icon_512x512@2x.png", pixels: 1024)
]

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func makeContinuousRoundedRectPath(rect: CGRect, radius: CGFloat) -> CGPath {
    let nsPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    return nsPath.cgPath
}

func drawBassBoosterIcon(in ctx: CGContext, pixelSize: Int) {
    let scale = CGFloat(pixelSize) / 1024.0
    ctx.saveGState()
    ctx.scaleBy(x: scale, y: scale)
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)

    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let center = CGPoint(x: 512, y: 512)
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squirclePath = makeContinuousRoundedRectPath(rect: squircleRect, radius: 185)

    // 1. Subtle downward ambient drop shadow around the squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18),
        blur: 32,
        color: color(0.0, 0.0, 0.0, 0.55)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(color(0.04, 0.05, 0.08, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip inside the squircle for background & speaker artwork
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Dark midnight-navy diagonal gradient (#1A1E2E -> #0E111B -> #080A11)
    if let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.102, 0.118, 0.180),
            color(0.055, 0.067, 0.106),
            color(0.031, 0.039, 0.067)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    ) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: 100, y: 924),
            end: CGPoint(x: 924, y: 100),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Soft radial cyan/indigo ambient glow behind the speaker
    if let ambientGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.18, 0.72, 0.96, 0.30),
            color(0.36, 0.34, 0.95, 0.16),
            color(0.05, 0.07, 0.12, 0.0)
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        ctx.drawRadialGradient(
            ambientGlow,
            startCenter: center,
            startRadius: 90,
            endCenter: center,
            endRadius: 430,
            options: []
        )
    }

    // 3. Outer dark brushed-metal chassis bezel (r = 308)
    let chassisRadius: CGFloat = 308
    let chassisRect = CGRect(
        x: center.x - chassisRadius,
        y: center.y - chassisRadius,
        width: chassisRadius * 2,
        height: chassisRadius * 2
    )

    // Chassis drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -12),
        blur: 24,
        color: color(0.0, 0.0, 0.0, 0.72)
    )
    ctx.setFillColor(color(0.08, 0.09, 0.13))
    ctx.fillEllipse(in: chassisRect)
    ctx.restoreGState()

    // Chassis metallic vertical gradient
    ctx.saveGState()
    ctx.addEllipse(in: chassisRect)
    ctx.clip()
    if let bezelGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.24, 0.27, 0.34),
            color(0.13, 0.15, 0.20),
            color(0.07, 0.08, 0.11)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    ) {
        ctx.drawLinearGradient(
            bezelGrad,
            start: CGPoint(x: center.x, y: center.y + chassisRadius),
            end: CGPoint(x: center.x, y: center.y - chassisRadius),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle chassis rim bevel
    ctx.saveGState()
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.16))
    ctx.setLineWidth(3.0)
    ctx.strokeEllipse(in: chassisRect.insetBy(dx: 1.5, dy: 1.5))
    ctx.restoreGState()

    // 4. Four precision recessed mounting screws at 45/135/225/315 deg
    let screwOrbit: CGFloat = 278
    let screwRadius: CGFloat = 11
    for deg in [45.0, 135.0, 225.0, 315.0] {
        let rad = deg * Double.pi / 180.0
        let sx = center.x + screwOrbit * CGFloat(cos(rad))
        let sy = center.y + screwOrbit * CGFloat(sin(rad))
        let pocketRect = CGRect(
            x: sx - screwRadius - 3,
            y: sy - screwRadius - 3,
            width: (screwRadius + 3) * 2,
            height: (screwRadius + 3) * 2
        )
        ctx.setFillColor(color(0.03, 0.04, 0.06, 0.9))
        ctx.fillEllipse(in: pocketRect)

        let screwRect = CGRect(
            x: sx - screwRadius,
            y: sy - screwRadius,
            width: screwRadius * 2,
            height: screwRadius * 2
        )
        ctx.saveGState()
        ctx.addEllipse(in: screwRect)
        ctx.clip()
        if let screwGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                color(0.45, 0.50, 0.60),
                color(0.18, 0.21, 0.27)
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                screwGrad,
                start: CGPoint(x: sx - screwRadius, y: sy + screwRadius),
                end: CGPoint(x: sx + screwRadius, y: sy - screwRadius),
                options: []
            )
        }
        ctx.restoreGState()
    }

    // 5. Glowing cyan-to-electric-indigo acoustic surround ring (r_outer=248, r_inner=194)
    let surroundOuter: CGFloat = 248
    let surroundInner: CGFloat = 194
    let surroundMid = (surroundOuter + surroundInner) * 0.5
    let surroundWidth = surroundOuter - surroundInner

    // Soft outer bloom around the surround ring
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 26,
        color: color(0.18, 0.80, 1.0, 0.55)
    )
    ctx.setStrokeColor(color(0.20, 0.72, 0.98, 0.85))
    ctx.setLineWidth(surroundWidth)
    ctx.strokeEllipse(in: CGRect(
        x: center.x - surroundMid,
        y: center.y - surroundMid,
        width: surroundMid * 2,
        height: surroundMid * 2
    ))
    ctx.restoreGState()

    // Gradient fill for the surround ring (using stroked path -> clip)
    ctx.saveGState()
    let ringPath = CGMutablePath()
    ringPath.addEllipse(in: CGRect(
        x: center.x - surroundOuter,
        y: center.y - surroundOuter,
        width: surroundOuter * 2,
        height: surroundOuter * 2
    ))
    ringPath.addEllipse(in: CGRect(
        x: center.x - surroundInner,
        y: center.y - surroundInner,
        width: surroundInner * 2,
        height: surroundInner * 2
    ))
    ctx.addPath(ringPath)
    ctx.clip(using: .evenOdd)

    if let ringGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.20, 0.88, 0.98),
            color(0.22, 0.58, 0.98),
            color(0.42, 0.30, 0.96)
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    ) {
        ctx.drawLinearGradient(
            ringGrad,
            start: CGPoint(x: center.x - surroundOuter, y: center.y + surroundOuter),
            end: CGPoint(x: center.x + surroundOuter, y: center.y - surroundOuter),
            options: []
        )
    }

    // Curved 3D specular ridge along the surround crest
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.35))
    ctx.setLineWidth(6.0)
    ctx.strokeEllipse(in: CGRect(
        x: center.x - surroundMid,
        y: center.y - surroundMid,
        width: surroundMid * 2,
        height: surroundMid * 2
    ))

    // Inner dark shadow separating surround from cone
    ctx.setStrokeColor(color(0.0, 0.0, 0.0, 0.48))
    ctx.setLineWidth(10.0)
    ctx.strokeEllipse(in: CGRect(
        x: center.x - surroundInner,
        y: center.y - surroundInner,
        width: surroundInner * 2,
        height: surroundInner * 2
    ))
    ctx.restoreGState()

    // 6. Deep conical diaphragm (r = 194)
    let coneRadius: CGFloat = 194
    let coneRect = CGRect(
        x: center.x - coneRadius,
        y: center.y - coneRadius,
        width: coneRadius * 2,
        height: coneRadius * 2
    )
    ctx.saveGState()
    ctx.addEllipse(in: coneRect)
    ctx.clip()

    if let coneGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.03, 0.04, 0.06),
            color(0.11, 0.13, 0.18),
            color(0.18, 0.21, 0.28)
        ] as CFArray,
        locations: [0.0, 0.68, 1.0]
    ) {
        ctx.drawRadialGradient(
            coneGrad,
            startCenter: CGPoint(x: center.x + 16, y: center.y - 16),
            startRadius: 20,
            endCenter: center,
            endRadius: coneRadius,
            options: [.drawsAfterEndLocation]
        )
    }

    // Subtle concentric acoustic texture ribs on the cone
    for ribRadius in [118.0, 144.0, 170.0] {
        let r = CGFloat(ribRadius)
        ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.045))
        ctx.setLineWidth(2.0)
        ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }
    ctx.restoreGState()

    // 7. Convex glossy center dust cap (r = 90)
    let capRadius: CGFloat = 90
    let capRect = CGRect(
        x: center.x - capRadius,
        y: center.y - capRadius,
        width: capRadius * 2,
        height: capRadius * 2
    )

    // Dust cap drop shadow onto cone
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -8),
        blur: 16,
        color: color(0.0, 0.0, 0.0, 0.78)
    )
    ctx.setFillColor(color(0.06, 0.08, 0.12))
    ctx.fillEllipse(in: capRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: capRect)
    ctx.clip()

    if let capGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(0.28, 0.34, 0.44),
            color(0.11, 0.14, 0.20),
            color(0.04, 0.05, 0.08)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    ) {
        ctx.drawRadialGradient(
            capGrad,
            startCenter: CGPoint(x: center.x - 28, y: center.y + 28),
            startRadius: 0,
            endCenter: center,
            endRadius: capRadius,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Top-left glossy specular highlight
    if let specGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            color(1.0, 1.0, 1.0, 0.38),
            color(0.45, 0.88, 1.0, 0.10),
            color(1.0, 1.0, 1.0, 0.0)
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    ) {
        ctx.drawRadialGradient(
            specGrad,
            startCenter: CGPoint(x: center.x - 32, y: center.y + 34),
            startRadius: 0,
            endCenter: CGPoint(x: center.x - 22, y: center.y + 24),
            endRadius: 56,
            options: [.drawsBeforeStartLocation]
        )
    }
    ctx.restoreGState()

    // Crisp subtle cyan rim light on the dust cap
    ctx.saveGState()
    ctx.setStrokeColor(color(0.32, 0.88, 1.0, 0.42))
    ctx.setLineWidth(2.5)
    ctx.strokeEllipse(in: capRect.insetBy(dx: 1.25, dy: 1.25))
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip

    // 8. Top-lit glass inner border stroke around the outer squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(color(1.0, 1.0, 1.0, 0.16))
    ctx.setLineWidth(4.0)
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()
}

func renderPNG(pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create bitmap rep"])
    }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        throw NSError(domain: "IconGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = nsCtx
    let cgCtx = nsCtx.cgContext
    cgCtx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    drawBassBoosterIcon(in: cgCtx, pixelSize: pixels)
    nsCtx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url)
}

func main() throws {
    let args = CommandLine.arguments
    let scriptURL = URL(fileURLWithPath: args[0]).standardizedFileURL
    let resourcesDir = scriptURL.deletingLastPathComponent()
    let outputICNS = resourcesDir.appendingPathComponent("AppIcon.icns")

    var previewPath: String?
    if let idx = args.firstIndex(of: "--preview"), idx + 1 < args.count {
        previewPath = args[idx + 1]
    }

    var customIconsetPath: String?
    if let idx = args.firstIndex(of: "--iconset-dir"), idx + 1 < args.count {
        customIconsetPath = args[idx + 1]
    }

    let tempRoot = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp")
    let tempBase = tempRoot.appendingPathComponent("BassBoosterIcon-\(UUID().uuidString)")
    let iconsetDir = customIconsetPath.map { URL(fileURLWithPath: $0) }
        ?? tempBase.appendingPathComponent("AppIcon.iconset")
    try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    defer {
        if customIconsetPath == nil {
            try? FileManager.default.removeItem(at: tempBase)
        }
    }

    for spec in iconSpecs {
        let outURL = iconsetDir.appendingPathComponent(spec.filename)
        try renderPNG(pixels: spec.pixels, to: outURL)
    }

    if let previewPath {
        let previewSource = iconsetDir.appendingPathComponent("icon_512x512@2x.png")
        let previewURL = URL(fileURLWithPath: previewPath)
        try? FileManager.default.removeItem(at: previewURL)
        try FileManager.default.copyItem(at: previewSource, to: previewURL)
    }

    if customIconsetPath != nil {
        print("Generated iconset at \(iconsetDir.path)")
        return
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", "-o", outputICNS.path, iconsetDir.path]
    let pipe = Pipe()
    process.standardError = pipe
    try process.run()
    process.waitUntilExit()

    if process.terminationStatus != 0 {
        let errData = pipe.fileHandleForReading.readDataToEndOfFile()
        let errMsg = String(data: errData, encoding: .utf8) ?? "unknown error"
        throw NSError(domain: "IconGen", code: Int(process.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "iconutil failed: \(errMsg)"
        ])
    }

    print("Generated \(outputICNS.path)")
}

try main()
