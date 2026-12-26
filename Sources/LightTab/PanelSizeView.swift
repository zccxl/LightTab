import AppKit

/// 菜单里的“面板大小”：上面一行标题和当前大小，下面是滑块
final class PanelSizeView: NSView {
    /// 用户拖动了滑块。返回 true 表示一行已经占满屏幕，再调大也不会变
    var onChange: ((CGFloat) -> Bool)?

    private enum Layout {
        static let size = NSSize(width: 260, height: 54)
        /// 与其他菜单项的文字左右对齐
        static let left: CGFloat = 29
        static let right: CGFloat = 16
    }

    private let slider: NSSlider
    private let title = NSTextField(labelWithString: L10n.text("size.title"))
    private let status = NSTextField(labelWithString: "")

    init() {
        let range = SwitcherController.scaleRange
        slider = NSSlider(value: 1, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        super.init(frame: NSRect(origin: .zero, size: Layout.size))
        autoresizingMask = .width // 跟着菜单的宽度走

        title.font = .menuFont(ofSize: 0)
        status.font = .menuFont(ofSize: 0)
        status.textColor = .secondaryLabelColor
        status.alignment = .right
        slider.numberOfTickMarks = 4 // 60%、100%、140%、180%，第二个刻度正好是默认大小
        slider.tickMarkPosition = .below
        slider.isContinuous = true
        slider.trackFillColor = .controlAccentColor // 菜单不是活跃窗口，默认会画成灰色，像被禁用了
        slider.target = self
        slider.action = #selector(slid)
        slider.setAccessibilityLabel(title.stringValue)
        for view in [title, status, slider] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Layout.left),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            status.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Layout.right),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 8),
            status.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            slider.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: status.trailingAnchor),
            slider.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// 所在菜单在屏幕上的位置。新系统的菜单窗口四周多一圈阴影，要去掉
    var menuFrame: NSRect? {
        guard let window = window?.frame, let menu = enclosingMenuItem?.menu?.size else { return nil }
        return window.insetBy(dx: max(0, window.width - menu.width) / 2, dy: max(0, window.height - menu.height) / 2)
    }

    func show(_ scale: CGFloat, fillsScreen: Bool = false) {
        slider.doubleValue = scale
        let percent = "\(Int((scale * 100).rounded()))%"
        let value = scale == 1 ? L10n.text("size.default") : percent
        status.stringValue = fillsScreen ? L10n.text("size.limit", value) : value
        slider.setAccessibilityValueDescription(status.stringValue)
    }

    @objc private func slid() {
        var scale = (slider.doubleValue * 100).rounded() / 100
        if abs(scale - 1) < 0.04 { scale = 1 } // 靠近默认大小时吸附过去，方便调回来
        show(scale, fillsScreen: onChange?(scale) ?? false)
    }

    #if TESTING
    func testDrag(to value: Double) {
        slider.doubleValue = value
        slid()
    }
    var testStatus: String { status.stringValue }
    var testValue: Double { slider.doubleValue }
    #endif
}
