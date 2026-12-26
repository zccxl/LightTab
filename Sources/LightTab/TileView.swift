import AppKit

/// 切换面板上的单个应用图标块，选中时白底加强调色描边。
/// 图标右下角的橙点 = 当前桌面看不到它的窗口（在其他桌面、已最小化或已隐藏）
final class TileView: NSView {
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var showsDot: Bool {
        get { !dot.isHidden }
        set { dot.isHidden = !newValue }
    }
    var onClick: (() -> Void)?
    var onHover: (() -> Void)?

    private let dot = NSView()
    private let iconView: NSImageView
    private let fullScreenBadge: NSImageView?

    init(name: String, icon: NSImage?, size: CGFloat, showsDot: Bool, isFullScreen: Bool = false) {
        fullScreenBadge = isFullScreen ? NSImageView() : nil
        let iconSize = size * 0.875
        iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: iconSize, height: iconSize))
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        iconView.image = icon ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: iconSize * 0.7, weight: .regular))
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        dot.layer?.borderColor = NSColor.white.cgColor
        dot.layer?.borderWidth = 1.5
        dot.isHidden = !showsDot
        addSubview(dot)
        if let badge = fullScreenBadge {
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.9).cgColor
            badge.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
            badge.layer?.borderWidth = 1
            badge.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
            badge.contentTintColor = .white
            addSubview(badge)
        }
        resize(to: size)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func resize(to size: CGFloat) {
        setFrameSize(NSSize(width: size, height: size))
        let iconSize = size * 0.875
        let inset = (size - iconSize) / 2
        iconView.frame = bounds.insetBy(dx: inset, dy: inset)
        let diameter = min(size * 0.32, max(9, iconSize * 0.11) + 3)
        let offset = iconSize * 0.375
        dot.frame = NSRect(x: size / 2 + offset - diameter / 2, y: size / 2 - offset - diameter / 2,
                           width: diameter, height: diameter)
        dot.layer?.cornerRadius = diameter / 2
        if let badge = fullScreenBadge {
            let side = min(size * 0.43, max(18, (size * 0.23).rounded()))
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
