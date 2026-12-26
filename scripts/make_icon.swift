// 生成 LightTab 应用图标：深色渐变底 + 前后两个窗口 + 橙色“在别的桌面”圆点
// 用法：在项目根目录执行  swift scripts/make_icon.swift
import AppKit

func drawIcon(px: Int) -> NSImage {
    let s = CGFloat(px)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else { return image }

    // macOS 图标规范：内容区四周留边，squircle 圆角
    let inset = s * 0.09
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bgRadius = bgRect.width * 0.225
    NSBezierPath(roundedRect: bgRect, xRadius: bgRadius, yRadius: bgRadius).addClip()

    // 背景渐变（深蓝夜色）
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(calibratedRed: 0.18, green: 0.21, blue: 0.30, alpha: 1).cgColor,
                                   NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.12, alpha: 1).cgColor] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: bgRect.midX, y: bgRect.maxY),
                           end: CGPoint(x: bgRect.midX, y: bgRect.minY), options: [])

    // 顶部柔光
    let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: [NSColor.white.withAlphaComponent(0.10).cgColor,
                                     NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                            locations: [0, 1])!
    ctx.drawRadialGradient(radial, startCenter: CGPoint(x: bgRect.midX, y: bgRect.maxY - s * 0.05),
                           startRadius: 0,
                           endCenter: CGPoint(x: bgRect.midX, y: bgRect.maxY - s * 0.05),
                           endRadius: s * 0.55, options: [])

    // 后面的窗口：半透明玻璃轮廓（表示“另一个桌面的窗口”）
    let back = NSBezierPath(roundedRect: CGRect(x: 0.36 * s, y: 0.47 * s, width: 0.44 * s, height: 0.32 * s),
                            xRadius: s * 0.055, yRadius: s * 0.055)
    NSColor.white.withAlphaComponent(0.10).setFill()
    back.fill()
    NSColor.white.withAlphaComponent(0.35).setStroke()
    back.lineWidth = s * 0.012
    back.stroke()

    // 前面窗口的多层投影
    for (offset, alpha) in [(0.030, CGFloat(0.10)), (0.020, CGFloat(0.16)), (0.010, CGFloat(0.22))] {
        let shadow = NSBezierPath(roundedRect: CGRect(x: 0.20 * s, y: (0.24 - offset) * s,
                                                      width: 0.52 * s, height: 0.38 * s),
                                  xRadius: s * 0.055, yRadius: s * 0.055)
        NSColor.black.withAlphaComponent(alpha).setFill()
        shadow.fill()
    }

    // 前面的窗口：亮色实体
    let front = NSBezierPath(roundedRect: CGRect(x: 0.20 * s, y: 0.24 * s, width: 0.52 * s, height: 0.38 * s),
                             xRadius: s * 0.055, yRadius: s * 0.055)
    let frontGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [NSColor(calibratedWhite: 0.99, alpha: 1).cgColor,
                                        NSColor(calibratedWhite: 0.85, alpha: 1).cgColor] as CFArray,
                               locations: [0, 1])!
    ctx.saveGState()
    front.addClip()
    ctx.drawLinearGradient(frontGrad, start: CGPoint(x: 0.20 * s, y: 0.62 * s),
                           end: CGPoint(x: 0.72 * s, y: 0.24 * s), options: [])
    ctx.restoreGState()

    // 红黄绿三个窗口按钮
    let lightColors: [NSColor] = [
        NSColor(calibratedRed: 1.00, green: 0.37, blue: 0.34, alpha: 1),
        NSColor(calibratedRed: 1.00, green: 0.74, blue: 0.18, alpha: 1),
        NSColor(calibratedRed: 0.16, green: 0.78, blue: 0.25, alpha: 1),
    ]
    let dotR = s * 0.021
    let lightY = 0.62 * s - s * 0.055
    for (i, color) in lightColors.enumerated() {
        let cx = (0.20 + 0.045 + CGFloat(i) * 0.052) * s
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: cx - dotR, y: lightY - dotR, width: dotR * 2, height: dotR * 2)).fill()
    }

    // 橙点：窗口在别的桌面（与切换面板里的提示一致）
    let orangeR = s * 0.055
    let center = CGPoint(x: 0.72 * s, y: 0.62 * s)
    let ring = orangeR + s * 0.014
    NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.12, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)).fill()
    NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.10, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: center.x - orangeR, y: center.y - orangeR,
                                width: orangeR * 2, height: orangeR * 2)).fill()

    // 内描边提升质感
    NSColor.white.withAlphaComponent(0.08).setStroke()
    let border = NSBezierPath(roundedRect: bgRect.insetBy(dx: s * 0.006, dy: s * 0.006),
                              xRadius: bgRadius * 0.97, yRadius: bgRadius * 0.97)
    border.lineWidth = s * 0.008
    border.stroke()

    image.unlockFocus()
    return image
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let outDir = root.appendingPathComponent("Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func write(_ px: Int, _ name: String) {
    let img = drawIcon(px: px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: outDir.appendingPathComponent(name))
}

write(16, "icon_16x16.png")
write(32, "icon_16x16@2x.png")
write(32, "icon_32x32.png")
write(64, "icon_32x32@2x.png")
write(128, "icon_128x128.png")
write(256, "icon_128x128@2x.png")
write(256, "icon_256x256.png")
write(512, "icon_256x256@2x.png")
write(512, "icon_512x512.png")
write(1024, "icon_512x512@2x.png")
print("✅ iconset 已生成：\(outDir.path)")
