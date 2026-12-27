import AppKit
import ColorSync

/// 仅描述这一轮面板里的相对位置，不参与窗口身份、最近使用排序或跳转。
enum WindowIndicator: Equatable {
    case visible
    case unknown
    case spaces(Int)
    case otherDisplay
    case hidden
    case minimized

    static func displayIdentifier(for screen: NSScreen) -> String? {
        guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return (CFUUIDCreateString(nil, uuid) as String).uppercased()
    }

    var detail: String? {
        switch self {
        case .visible: return nil
        case .unknown: return L10n.text("window.offscreen")
        case .hidden: return L10n.text("window.hidden")
        case .minimized: return L10n.text("window.minimized")
        case .otherDisplay: return L10n.text("window.otherDisplay")
        case .spaces(-1): return L10n.text("window.oneLeft")
        case .spaces(1): return L10n.text("window.oneRight")
        case .spaces(let offset):
            return L10n.text(offset < 0 ? "window.left" : "window.right", abs(offset))
        }
    }

    func label(for name: String) -> String {
        guard self != .unknown, let detail else { return name }
        return "\(name) · \(detail)"
    }

    func accessibilityLabel(for name: String, index: Int, count: Int) -> String {
        let item = detail.map { L10n.text("window.spokenDetail", name, $0) } ?? name
        return L10n.text("window.position", item, index + 1, count)
    }
}

extension AppEntry {
    /// 方位足以区分独占空间的全屏窗口，避免把全屏序号和距离放在一起。
    func panelName(for indicator: WindowIndicator) -> String {
        guard case .spaces = indicator, position?.split == false else { return displayName }
        return "\(app.localizedName ?? "?") · \(L10n.text("window.full"))"
    }

    private var showsExpansionHint: Bool {
        choice == nil && fullScreenIndex == nil && windowCount > 1
    }

    func caption(for indicator: WindowIndicator) -> String {
        let title = indicator.label(for: panelName(for: indicator))
        if let choice {
            if indicator == .unknown {
                return title + " · " + L10n.text("window.offscreen") + " · " + L10n.text("window.back")
            }
            let size = indicator == .visible ? String(format: " · %.0f × %.0f", choice.width, choice.height) : ""
            return title + size + " · " + L10n.text("window.back")
        }
        return showsExpansionHint ? title + " · " + L10n.text("window.expand") : title
    }

    func spokenName(for indicator: WindowIndicator) -> String {
        let name = panelName(for: indicator)
        if choice != nil { return L10n.text("window.spokenDetail", name, L10n.text("window.backSpoken")) }
        return showsExpansionHint ? L10n.text("window.spokenDetail", name, L10n.text("window.expandSpoken")) : name
    }

    func indicator(on display: String?) -> WindowIndicator {
        if isHidden { return .hidden }
        if isMinimized && onscreenCount == 0 { return .minimized }
        let fallback: WindowIndicator = onscreenCount > 0 ? .visible : .unknown
        guard fullScreenIndex != nil, let position, let display,
              position.displays.contains(display),
              (position.offset == 0) == (onscreenCount > 0) else { return fallback }
        if position.display != display { return .otherDisplay }
        return position.offset == 0 ? .visible : .spaces(position.offset)
    }
}
