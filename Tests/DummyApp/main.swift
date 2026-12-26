import AppKit

// 回归测试用的假应用：真实的进程和窗口，怎么折腾都不影响用户正在用的东西。
// 窗口放在内建屏左下角、垫在最底层，不抢焦点。测试进程用分布式通知遥控它。
// 启动参数 --floating：窗口置顶

final class Dummy: NSObject, NSApplicationDelegate {
    private let id = Bundle.main.bundleIdentifier ?? ""
    private var window: NSWindow?
    private var otherWindows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 应用启动时会自动要求切到前台，即使用 open -g 也偶尔会得逞，抢走用户的焦点。
        // 所以 Info.plist 里声明为纯后台应用（系统不允许它到前台），启动完再变回普通应用
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApplication.shared.setActivationPolicy(.regular)
            self.open()
        }
        DistributedNotificationCenter.default().addObserver(forName: .init(id), object: nil, queue: .main) {
            [weak self] in self?.perform($0.object as? String ?? "")
        }
    }

    private func perform(_ command: String) {
        switch command {
        case "open": open()
        case "shrink": window?.setContentSize(NSSize(width: 260, height: 76))
        case "addWindow":
            if let window { otherWindows.append(window) }
            window = nil
            open()
        case "close": window?.orderOut(nil) // 窗口只是藏起来，对象还在：QQ、微信关到托盘就是这样
        case "destroy": window?.close(); window = nil
        case "minimize": window?.miniaturize(nil)
        case "restore": window?.deminiaturize(nil)
        case "fullScreen":
            window?.makeKeyAndOrderFront(nil)
            window?.toggleFullScreen(nil)
        default: break
        }
    }

    private func open() {
        let screen = NSScreen.screens.first(where: \.isBuiltin) ?? NSScreen.screens.last
        let origin = NSPoint(x: (screen?.frame.minX ?? 0) + 60, y: (screen?.frame.minY ?? 0) + 60)
        if window == nil {
            let new = NSWindow(contentRect: NSRect(origin: origin, size: NSSize(width: 260, height: 200)),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            new.isReleasedWhenClosed = false
            new.tabbingMode = .disallowed
            new.title = "LightTab 测试"
            new.collectionBehavior = .fullScreenPrimary
            new.level = CommandLine.arguments.contains("--floating") ? .floating : .normal
            window = new
        }
        window?.orderBack(nil)
        window?.setFrameOrigin(origin) // 系统可能把新窗口摆到主屏，再放回去
    }
}

extension NSScreen {
    var isBuiltin: Bool {
        guard let id = deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID else { return false }
        return CGDisplayIsBuiltin(id) != 0
    }
}

let dummy = Dummy()
NSApplication.shared.delegate = dummy
NSApplication.shared.run()
