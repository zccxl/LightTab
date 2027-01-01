import AppKit
import ApplicationServices
import ServiceManagement

enum Permissions {
    #if TESTING
    static var simulated: (accessibility: Bool, listening: Bool)?
    #endif

    static var scopedAccess: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    // 用系统导出的常量，兼容旧 SDK 编译的版本。只缓存选项，不缓存会被用户撤回的授权。
    private static let scope: [String: Any] = {
        guard scopedAccess else { return [:] }
        func constant(_ name: String) -> String? {
            guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return address.load(as: Unmanaged<CFString>.self).takeUnretainedValue() as String
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = constant("kAXTrustedCheckTargetAllApplications") else { return [:] }
        return [key: all]
    }()

    static var axOK: Bool {
        #if TESTING
        if let simulated { return simulated.accessibility }
        #endif
        // 27.3 起，不带范围的查询在只允许单个应用时也可能返回 true。
        guard scopedAccess else { return AXIsProcessTrusted() }
        return !scope.isEmpty && AXIsProcessTrustedWithOptions(scope as CFDictionary)
    }

    static var listenOK: Bool {
        #if TESTING
        if let simulated { return simulated.listening }
        #endif
        return CGPreflightListenEventAccess()
    }

    static func requestAX() {
        var options = scope
        options[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String] = true
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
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
    case verifying // 拦截已启用，等待收到第一次 ⌘Tab
    case active    // 已收到 ⌘Tab
    case turnedOff // 用户在菜单里关掉了替换
    case blocked   // 想接管，但系统不允许
}

/// 权限窗口：首次运行时引导授权，平时可从菜单打开查看状态
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    /// 按当前权限重新核对一次拦截，返回核对后的状态
    var checkInterception: () -> InterceptionStatus = { .blocked }

    private static let width: CGFloat = 480
    private static let margin: CGFloat = 22

    private let heading = NSTextField(wrappingLabelWithString: "")
    private let accessibilityRow = PermissionRow()
    private let listenRow = PermissionRow()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let doneButton = NSButton(title: "", target: nil, action: nil)
    private let stack = NSStackView()
    private var timer: Timer?
    private var closesWhenReady = false
    private var pendingClose: DispatchWorkItem?

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        super.init(window: win)
        win.delegate = self
        buildContent()
        localize()
        win.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func localize() {
        window?.title = L10n.text("permissions.title")
        accessibilityRow.localize(title: Permissions.scopedAccess ? "permissions.override" : "permissions.accessibility",
                                  detail: "permissions.accessibilityDetail",
                                  action: Permissions.scopedAccess ? "permissions.request" : "permissions.open")
        listenRow.localize(title: "permissions.monitoring", detail: "permissions.monitoringDetail")
        refresh()
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        heading.font = .systemFont(ofSize: 13, weight: .medium)

        accessibilityRow.onOpenSettings = { [weak self] in
            Permissions.requestAX()
            if !Permissions.scopedAccess { self?.openSettings("Privacy_Accessibility") }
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
            heading.widthAnchor.constraint(equalToConstant: inner),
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
        listenRow.isHidden = !blocked // 全局权限已授予但无法拦截时才提示这一项

        if !trusted {
            heading.stringValue = L10n.text(Permissions.scopedAccess ? "permissions.enableOverride" : "permissions.enable")
        } else if blocked {
            heading.stringValue = L10n.text(listening ? "permissions.restart" : "permissions.listen")
        } else if status == .turnedOff {
            heading.stringValue = L10n.text("permissions.disabled")
        } else {
            heading.stringValue = L10n.text(status == .verifying ? "permissions.verify" : "permissions.ready")
        }
        let instructions = Permissions.scopedAccess ? "permissions.scope" : "permissions.retry"
        hint.stringValue = L10n.text("permissions.privacy")
            + (trusted ? "" : "\n" + L10n.text(instructions))
        doneButton.title = L10n.text(trusted && !blocked ? "permissions.done" : "permissions.later")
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
        DispatchQueue.main.async { [weak self] in
            guard self?.window?.isVisible != true else { return }
            self?.onClose?()
            NSApp.giveFocusBack()
        }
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
    private let grantedLabel = NSTextField(labelWithString: "")
    private let button = NSButton(title: "", target: nil, action: nil)
    private let titleField = NSTextField(labelWithString: "")
    private let detailField = NSTextField(wrappingLabelWithString: "")

    func localize(title: String, detail: String, action: String = "permissions.open") {
        titleField.stringValue = L10n.text(title)
        detailField.stringValue = L10n.text(detail)
        grantedLabel.stringValue = L10n.text("permissions.granted")
        button.title = L10n.text(action)
    }

    init() {
        super.init(frame: .zero)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 10),
                                     dot.heightAnchor.constraint(equalToConstant: 10)])

        titleField.font = .systemFont(ofSize: 13, weight: .semibold)
        detailField.font = .systemFont(ofSize: 11)
        detailField.textColor = .secondaryLabelColor
        detailField.preferredMaxLayoutWidth = 265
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
