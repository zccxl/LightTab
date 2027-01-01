import AppKit

/// 切换面板上的单个应用图标块，选中时白底加强调色描边。
final class TileView: NSView {
    private static let fullScreenBadgeImage = NSImage(
        systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)

    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            setAccessibilitySelected(isSelected)
            needsDisplay = true
        }
    }
    var indicator: WindowIndicator { marker?.indicator ?? .visible }
    var onClick: (() -> Void)?
    var onHover: (() -> Void)?

    private var marker: IndicatorView?
    private let iconView: NSImageView
    private let fullScreenBadge: NSImageView?
    private let numberBadge: WindowNumberBadge?

    init(name: String, icon: NSImage?, size: CGFloat, indicator: WindowIndicator,
         isFullScreen: Bool, index: Int, count: Int, windowNumber: Int? = nil) {
        fullScreenBadge = isFullScreen ? NSImageView() : nil
        numberBadge = windowNumber.map(WindowNumberBadge.init)
        let iconSize = size * 0.875
        iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: iconSize, height: iconSize))
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        iconView.image = icon ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: iconSize * 0.7, weight: .regular))
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        if indicator != .visible { setMarker(indicator) }
        if let badge = fullScreenBadge {
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.9).cgColor
            badge.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
            badge.layer?.borderWidth = 1
            badge.image = Self.fullScreenBadgeImage
            badge.contentTintColor = .white
            addSubview(badge)
        }
        if let numberBadge { addSubview(numberBadge) }
        resize(to: size)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(indicator.accessibilityLabel(for: name, index: index, count: count))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func resize(to size: CGFloat) {
        setFrameSize(NSSize(width: size, height: size))
        let iconSize = size * 0.875
        let inset = (size - iconSize) / 2
        iconView.frame = bounds.insetBy(dx: inset, dy: inset)
        marker?.resize(tileSize: size)
        let side = min(size * 0.43, max(18, (size * 0.23).rounded()))
        if let number = numberBadge {
            let width = max(side, side * (0.4 + 0.38 * CGFloat(number.text.length))).rounded()
            number.frame = NSRect(x: size - width - inset, y: size - side - inset, width: width, height: side)
        }
        if let badge = fullScreenBadge {
            badge.frame = NSRect(x: size - side - inset, y: size - side - inset, width: side, height: side)
            badge.layer?.cornerRadius = side / 2
            badge.symbolConfiguration = .init(pointSize: side * 0.47, weight: .bold)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isSelected else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let radius = bounds.width * 0.14
        let stroke = max(2, bounds.width * 0.026)
        let inset = max(2, stroke / 2 + 0.5) // 面板调大后描边跟着变粗，要留够位置才不会被裁掉
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        NSColor.white.withAlphaComponent(isDark ? 0.2 : 0.9).setFill()
        path.fill()
        // 浅色面板上只靠白底几乎看不出来（对比度 1.14:1），描边才是真正的提示
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = stroke
        path.stroke()
    }

    private func setMarker(_ indicator: WindowIndicator) {
        if marker == nil {
            let view = IndicatorView()
            addSubview(view, positioned: .above, relativeTo: iconView)
            marker = view
        }
        marker?.indicator = indicator
    }

    func markHidden(name: String, index: Int, count: Int) {
        setMarker(.hidden)
        marker?.resize(tileSize: bounds.width)
        setAccessibilityLabel(indicator.accessibilityLabel(for: name, index: index, count: count))
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseMoved(with event: NSEvent) { onHover?() }
}

/// 一个轻量绘制层同时负责圆点、方位和窗口状态，鼠标事件仍交给整格。
private final class IndicatorView: NSView {
    var indicator: WindowIndicator = .visible
    private var compact = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func resize(tileSize size: CGFloat) {
        compact = size < 60
        var height = min(size * 0.32, max(9, size * 0.09625) + 3)
        var width = height
        if !compact {
            let side = max(16, (size * 0.19).rounded())
            switch indicator {
            case .spaces(let offset):
                let digits = String(abs(offset)).count
                width = ceil(side * (1.1 + 0.46 * CGFloat(digits)))
                height = side
                if width > size * 0.60 { compact = true }
            case .otherDisplay:
                height = side
                width = (side * 1.22).rounded()
            case .minimized, .hidden:
                height = (side * 0.87).rounded()
                width = height
            default: break
            }
        }
        if compact {
            height = min(12, size * 0.28)
            width = height
        }
        let inset = max(1, (size * 0.075).rounded())
        frame = NSRect(x: size - inset - width, y: inset, width: width, height: height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let side = bounds.height
        let border = min(1.5, side * 0.12)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: border / 2, dy: border / 2),
                                xRadius: side / 2, yRadius: side / 2)
        let neutral = indicator == .hidden || indicator == .minimized
        let orange = NSColor(srgbRed: 1, green: 0.675, blue: 0.265, alpha: 1)
        (neutral ? NSColor(white: 0.30, alpha: 1) : orange).setFill()
        path.fill()
        NSColor.white.setStroke()
        path.lineWidth = border
        path.stroke()

        let ink = NSColor(srgbRed: 0.20, green: 0.10, blue: 0, alpha: 1)
        let symbol = NSBezierPath()
        symbol.lineCapStyle = .round
        symbol.lineJoinStyle = .round
        symbol.lineWidth = max(1, side * 0.105)
        let x = bounds.midX, y = bounds.midY
        switch indicator {
        case .hidden:
            symbol.appendOval(in: bounds.insetBy(dx: side * 0.29, dy: side * 0.29))
        case .minimized:
            symbol.move(to: NSPoint(x: x - side * 0.21, y: y))
            symbol.line(to: NSPoint(x: x + side * 0.21, y: y))
        case .otherDisplay where !compact:
            symbol.lineWidth = side * 0.075
            symbol.appendRoundedRect(NSRect(x: x - 0.31 * side, y: y - 0.15 * side,
                                            width: 0.62 * side, height: 0.40 * side),
                                     xRadius: side * 0.05, yRadius: side * 0.05)
            symbol.move(to: NSPoint(x: x, y: y - 0.15 * side))
            symbol.line(to: NSPoint(x: x, y: y - 0.27 * side))
            symbol.move(to: NSPoint(x: x - side * 0.15, y: y - side * 0.27))
            symbol.line(to: NSPoint(x: x + side * 0.15, y: y - side * 0.27))
        case .spaces(let offset) where !compact:
            let sign: CGFloat = offset < 0 ? -1 : 1
            let tip = x + sign * (x - side * 0.32)
            let base = tip - sign * side * 0.16
            symbol.move(to: NSPoint(x: base, y: y + 0.18 * side))
            symbol.line(to: NSPoint(x: tip, y: y))
            symbol.line(to: NSPoint(x: base, y: y - 0.18 * side))
            let text = String(abs(offset)) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: side * 0.67, weight: .semibold),
                .foregroundColor: ink,
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: x - sign * 0.18 * side - size.width / 2, y: y - size.height / 2),
                      withAttributes: attributes)
        default: return
        }
        (neutral ? NSColor.white : ink).setStroke()
        symbol.stroke()
    }
}

/// 编号固定在右上角，点击和悬停都由整格处理。
private final class WindowNumberBadge: NSView {
    let text: NSString

    init(_ number: Int) {
        text = String(number) as NSString
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let side = bounds.height
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: side / 2, yRadius: side / 2)
        NSColor(white: 0.12, alpha: 0.94).setFill()
        path.fill()
        NSColor.white.setStroke()
        path.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: side * 0.60, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                  withAttributes: attributes)
    }
}
