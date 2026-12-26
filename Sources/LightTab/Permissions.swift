import AppKit
import ApplicationServices
import ServiceManagement

enum Permissions {
    #if TESTING
    /// 模拟授权和撤销授权
    static var simulated: (accessibility: Bool, listening: Bool)?
    static var axOK: Bool { simulated?.accessibility ?? AXIsProcessTrusted() }
    static var listenOK: Bool { simulated?.listening ?? CGPreflightListenEventAccess() }
    #else
    /// 「辅助功能」：拦截并吞掉 ⌘Tab、按下 Dock 图标跳转，都靠它
    static var axOK: Bool { AXIsProcessTrusted() }
    /// 「输入监控」：只允许旁听按键，不能吞掉，单独授权它接管不了 ⌘Tab
    static var listenOK: Bool { CGPreflightListenEventAccess() }
    #endif

    static func requestAX() {
        _ = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    static func requestListen() {
        if !listenOK { CGRequestListenEventAccess() }
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static func setEnabled(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
    }
}

/// ⌘Tab 现在由谁接管
enum InterceptionStatus {
    case active    // LightTab 正在接管
    case turnedOff // 用户在菜单里关掉了替换
    case blocked   // 想接管，但系统不允许
}

/// 权限窗口：首次运行时引导授权，平时可从菜单打开查看状态
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    /// 按当前权限重新核对一次拦截，返回核对后的状态
    var checkInterception: () -> InterceptionStatus = { .blocked }

    private static let width: CGFloat = 480
    private static let margin: CGFloat = 22

    private let heading = NSTextField(labelWithString: "")
    private let accessibilityRow = PermissionRow(
        title: "辅助功能", detail: "接管 ⌘Tab，跳到其他桌面的窗口，还原最小化的窗口")
    private let listenRow = PermissionRow(
        title: "输入监控", detail: "让 LightTab 收到 ⌘Tab 按键")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let doneButton = NSButton(title: "稍后再说", target: nil, action: nil)
    private let stack = NSStackView()
    private var timer: Timer?
    private var closesWhenReady = false
    private var pendingClose: DispatchWorkItem?

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "LightTab 权限设置"
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        buildContent()
        refresh()
        win.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        heading.font = .systemFont(ofSize: 13, weight: .medium)

        accessibilityRow.onOpenSettings = { [weak self] in
            Permissions.requestAX()
            self?.openSettings("Privacy_Accessibility")
        }
        listenRow.onOpenSettings = { [weak self] in
            Permissions.requestListen()
            self?.openSettings("Privacy_ListenEvent")
        }

        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.isSelectable = false

        doneButton.bezelStyle = .rounded
        doneButton.target = self
        doneButton.action = #selector(closeNow(_:))

        [heading, accessibilityRow, listenRow, hint, doneButton].forEach(stack.addArrangedSubview)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        let inner = Self.width - Self.margin * 2
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: Self.margin),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.margin),
            stack.widthAnchor.constraint(equalToConstant: inner),
            accessibilityRow.widthAnchor.constraint(equalToConstant: inner),
            listenRow.widthAnchor.constraint(equalToConstant: inner),
            hint.widthAnchor.constraint(equalToConstant: inner),
        ])
    }

    /// closesWhenReady：首次引导时授权完成就自动关闭；从菜单打开时由用户自己关
    func show(closesWhenReady: Bool) {
        pendingClose?.cancel()
        pendingClose = nil
        self.closesWhenReady = closesWhenReady
        refresh()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        #if !TESTING // 测试不能抢用户的焦点
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        #endif
        if timer == nil {
            let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func refresh() {
        let trusted = Permissions.axOK, listening = Permissions.listenOK
        let status = checkInterception()
        let blocked = trusted && status == .blocked

        accessibilityRow.isGranted = trusted
        listenRow.isGranted = listening
        listenRow.isHidden = !blocked // 正常只需要辅助功能，装不上拦截时才提示这一项

        if !trusted {
            heading.stringValue = "打开「辅助功能」权限，LightTab 才能接管 ⌘Tab"
        } else if blocked {
            heading.stringValue = listening ? "权限已打开，退出 LightTab 再重新打开后生效" : "还差一步，请再打开「输入监控」"
        } else if status == .turnedOff {
            heading.stringValue = "权限已就绪，但菜单里的「替换系统 ⌘Tab 切换器」是关着的"
        } else {
            heading.stringValue = "已就绪，按 ⌘Tab 试试"
        }
        hint.stringValue = "LightTab 不会联网，权限只在这台 Mac 上使用。"
            + (trusted ? "" : "\n系统设置里已经打开、这里仍显示未授权时，把那个开关关掉再打开一次。")
        doneButton.title = trusted && !blocked ? "完成" : "稍后再说"
        window?.setContentSize(NSSize(width: Self.width, height: stack.fittingSize.height + Self.margin * 2))

        if !trusted || status != .active {
            pendingClose?.cancel()
            pendingClose = nil
        } else if closesWhenReady && pendingClose == nil {
            let close = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingClose = nil
                guard self.closesWhenReady, Permissions.axOK, self.checkInterception() == .active else { return }
                self.window?.close()
            }
            pendingClose = close
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: close)
        }
    }

    private func openSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func closeNow(_ sender: NSButton) { window?.close() }

    func windowWillClose(_ notification: Notification) {
        pendingClose?.cancel()
        pendingClose = nil
        closesWhenReady = false
        timer?.invalidate()
        timer = nil
        DispatchQueue.main.async { NSApp.giveFocusBack() } // 等窗口真正关掉
    }
}

/// 一项权限：状态点、名称与用途，右侧是「已授权」或去系统设置的按钮
private final class PermissionRow: NSStackView {
    var onOpenSettings: (() -> Void)?
    var isGranted = false {
        didSet {
            dot.layer?.backgroundColor = (isGranted ? NSColor.systemGreen : NSColor.systemOrange).cgColor
            grantedLabel.isHidden = !isGranted
            button.isHidden = isGranted
        }
    }

    private let dot = NSView()
    private let grantedLabel = NSTextField(labelWithString: "已授权")
    private let button = NSButton(title: "打开系统设置", target: nil, action: nil)

    init(title: String, detail: String) {
        super.init(frame: .zero)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 10),
                                     dot.heightAnchor.constraint(equalToConstant: 10)])

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        let detailField = NSTextField(labelWithString: detail)
        detailField.font = .systemFont(ofSize: 11)
        detailField.textColor = .secondaryLabelColor
        let text = NSStackView(views: [titleField, detailField])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2

        grantedLabel.textColor = .secondaryLabelColor
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.target = self
        button.action = #selector(openSettings(_:))

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        orientation = .horizontal
        alignment = .centerY
        spacing = 10
        [dot, text, spacer, grantedLabel, button].forEach(addArrangedSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func openSettings(_ sender: NSButton) { onOpenSettings?() }
}
