// 生成 LightTab 应用图标：深色渐变底 + 前后两个窗口 + 橙色“在别的桌面”圆点
// 用法：在项目根目录执行  swift scripts/make_icon.swift
import AppKit
import simd
import zlib

func drawIcon(px: Int, ctx: CGContext) {
    let s = CGFloat(px)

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
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let outDir = root.appendingPathComponent("Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: outDir)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let fixedDisplaySpace = CGColorSpace(
    calibratedRGBWhitePoint: [0.9642, 1, 0.8249], blackPoint: nil, gamma: [1.961, 1.961, 1.961],
    matrix: [0.43607, 0.22249, 0.01392, 0.38515, 0.71687, 0.09708, 0.14307, 0.06061, 0.7141])!

func render(_ px: Int, bits: Int) -> CGContext {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    func makeContext(_ width: Int, _ space: CGColorSpace) -> CGContext {
        let order: CGBitmapInfo = bits == 16 ? .byteOrder16Little : []
        let context = CGContext(data: nil, width: width, height: width, bitsPerComponent: bits,
                                bytesPerRow: width * bits / 2, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | order.rawValue)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        return context
    }
    let canvas = makeContext(px * 2, fixedDisplaySpace)
    canvas.scaleBy(x: 2, y: 2)
    drawIcon(px: px, ctx: canvas)
    let size = NSSize(width: px, height: px)
    let output = makeContext(px, CGColorSpaceCreateDeviceRGB())
    NSImage(cgImage: canvas.makeImage()!, size: size).draw(in: NSRect(origin: .zero, size: size))
    return output
}

func bigEndian(_ value: Int) -> Data {
    withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) }
}

func chunk(_ type: String, _ data: Data) -> Data {
    Data(type.utf8) + bigEndian(data.count + 8) + data
}

func pngChunk(_ type: String, _ data: Data) -> Data {
    let content = [UInt8](type.utf8) + data
    return bigEndian(data.count) + content + bigEndian(Int(crc32(0, content, UInt32(content.count))))
}

func compress(_ rows: [UInt8]) -> Data {
    var stream = z_stream()
    let memoryLevel: Int32 = 4
    guard deflateInit2_(&stream, Z_BEST_COMPRESSION, Z_DEFLATED, MAX_WBITS, memoryLevel,
                        Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        fatalError("无法初始化图标压缩")
    }
    defer { deflateEnd(&stream) }
    var output = [UInt8](repeating: 0, count: Int(deflateBound(&stream, uLong(rows.count))))
    return rows.withUnsafeBufferPointer { source in
        output.withUnsafeMutableBufferPointer { target in
            stream.next_in = UnsafeMutablePointer(mutating: source.baseAddress)
            stream.avail_in = UInt32(source.count)
            stream.next_out = target.baseAddress
            stream.avail_out = UInt32(target.count)
            guard deflate(&stream, Z_FINISH) == Z_STREAM_END else { fatalError("无法压缩图标像素") }
            return Data(target.prefix(Int(stream.total_out)))
        }
    }
}

typealias Color = SIMD4<Float>

func flattenTiles(_ pixels: inout [Color], px: Int, width: Int, height: Int) {
    guard width * height > 1 else { return }
    for top in stride(from: 0, to: px, by: height) {
        for left in stride(from: 0, to: px, by: width) {
            let start = top * px + left
            let rows = stride(from: start, to: start + height * px, by: px)
            var low = pixels[start], high = low, sum = Color.zero
            for row in rows {
                for index in row..<row + width {
                    low = simd_min(low, pixels[index])
                    high = simd_max(high, pixels[index])
                    sum += pixels[index]
                }
            }
            guard simd_reduce_max(high - low) <= 2 else { continue }
            let mean = sum / Float(width * height)
            for row in rows {
                for index in row..<row + width { pixels[index] = mean }
            }
        }
    }
}

func distance(_ first: Color, _ second: Color) -> Float {
    simd_length_squared((first - second) * Color(1, 1, 1, 2))
}

func palettePNG(_ px: Int, block: Int) -> Data {
    let context = render(px, bits: 16)
    let samples = UnsafeBufferPointer(start: context.data!.bindMemory(to: SIMD4<UInt16>.self, capacity: px * px),
                                      count: px * px)
    var pixels = withExtendedLifetime(context) { samples.map { simd_float($0) / 257 } }
    let strip = block * 2
    flattenTiles(&pixels, px: px, width: block, height: block)
    flattenTiles(&pixels, px: px, width: 1, height: strip)
    flattenTiles(&pixels, px: px, width: strip, height: 1)

    var colors: [Color] = [], counts: [Float] = [], slots: [Color: Int] = [:]
    for pixel in pixels {
        let color = pixel.rounded(.toNearestOrEven)
        if let slot = slots[color] {
            counts[slot] += 1
        } else {
            slots[color] = colors.count
            colors.append(color)
            counts.append(1)
        }
    }

    var palette: [Color] = [], errors = [Float](repeating: .infinity, count: colors.count)
    for _ in 0..<256 {
        let worst = colors[errors.firstIndex(of: errors.max()!)!]
        palette.append(worst)
        for index in colors.indices {
            errors[index] = min(errors[index], distance(colors[index], worst) * counts[index].squareRoot())
        }
    }
    palette.sort { ($0.w, simd_reduce_add($0)) < ($1.w, simd_reduce_add($1)) }

    func nearest(_ color: Color) -> Int {
        var best = 0, error = Float.infinity
        for index in palette.indices {
            let difference = distance(color, palette[index])
            if difference < error {
                best = index
                error = difference
            }
        }
        return best
    }

    var pairs: [Color: SIMD2<UInt8>] = [:], rows: [UInt8] = []
    rows.reserveCapacity((px + 1) * px)
    for (index, pixel) in pixels.enumerated() {
        let whole = pixel.rounded(.toNearestOrEven)
        let isLargeArea = counts[slots[whole]!] >= Float(strip * strip)
        let color = isLargeArea ? (pixel * 4).rounded(.toNearestOrEven) / 4 : whole
        if pairs[color] == nil {
            let first = nearest(color)
            let second = isLargeArea && color.w == 255 ? nearest(color + (color - palette[first]) * 0.7) : first
            pairs[color] = SIMD2(UInt8(min(first, second)), UInt8(max(first, second)))
        }
        if index % px == 0 { rows.append(0) }
        rows.append(pairs[color]![index % 2])
    }

    let entries = palette.flatMap { color in
        [color.x, color.y, color.z].map { UInt8(clamping: Int(($0 * 255 / max(color.w, 1)).rounded())) }
    }
    return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        + pngChunk("IHDR", bigEndian(px) + bigEndian(px) + [8, 3, 0, 0, 0])
        + pngChunk("sRGB", Data([0]))
        + pngChunk("PLTE", Data(entries))
        + pngChunk("tRNS", Data(palette.prefix { $0.w < 255 }.map { UInt8($0.w) }))
        + pngChunk("IDAT", compress(rows))
        + pngChunk("IEND", Data())
}

let blockSizes = [128: 1, 256: 2, 512: 2, 1024: 4]
let large = Dictionary(uniqueKeysWithValues: blockSizes.map { ($0, palettePNG($0, block: $1)) })
for (px, name) in [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"), (128, "128x128"),
                   (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"), (512, "512x512"),
                   (1024, "512x512@2x")] {
    let png = large[px] ?? NSBitmapImageRep(cgImage: render(px, bits: 8).makeImage()!)
        .representation(using: .png, properties: [:])!
    try png.write(to: outDir.appendingPathComponent("icon_\(name).png"))
}

let baseURL = FileManager.default.temporaryDirectory.appendingPathComponent("LightTab-\(UUID()).icns")
defer { try? FileManager.default.removeItem(at: baseURL) }
let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                               arguments: ["-c", "icns", outDir.path, "-o", baseURL.path])
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil 生成基础 ICNS 失败") }

let largeSlots = ["ic07": 128, "ic13": 256, "ic08": 256, "ic14": 512, "ic09": 512, "ic10": 1024]
let base = try Data(contentsOf: baseURL)
guard base.count >= 8, base.starts(with: "icns".utf8) else { fatalError("图标文件头损坏") }
var chunks = Data(), index = 8
while index < base.count {
    guard index + 8 <= base.count else { fatalError("图标数据不完整") }
    let type = String(decoding: base[index..<index + 4], as: UTF8.self)
    let end = index + base[index + 4..<index + 8].reduce(0) { $0 << 8 | Int($1) }
    guard end >= index + 8, end <= base.count else { fatalError("图标尺寸数据损坏") }
    chunks += chunk(type, largeSlots[type].flatMap { large[$0] } ?? base[index + 8..<end])
    index = end
}
let icns = chunk("icns", chunks)
let icnsURL = root.appendingPathComponent("Resources/AppIcon.icns")
try icns.write(to: icnsURL, options: .atomic)

print("✅ iconset 已生成：\(outDir.path)")
print("✅ ICNS 已生成：\(icnsURL.path)（\(icns.count / 1024) KB）")
