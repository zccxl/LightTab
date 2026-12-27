import AppKit
import CoreGraphics

protocol HotkeyTapHandling: AnyObject {
    func handle(event: CGEvent, type: CGEventType) -> Unmanaged<CGEvent>?
    /// 系统暂停过拦截，期间的按键（可能包括松开 ⌘）没有经过我们
    func tapWasInterrupted()
}

/// 系统级键盘事件 tap：拦截 ⌘Tab（并吞掉它，阻止系统切换器出现），
/// 面板显示期间接管按键。事件驱动，平时零开销。
final class HotkeyTap {
    static weak var shared: HotkeyTap?
    weak var handler: HotkeyTapHandling?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var receivedShortcut = false
    var hasPort: Bool { tap != nil }
    var installed: Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    @discardableResult
    func install() -> Bool {
        if installed { return true }
        if let tap {
            receivedShortcut = false
            if CFMachPortIsValid(tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            if installed { return true }
            uninstall()
        }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                        options: .defaultTap, eventsOfInterest: mask,
                                        callback: Self.callback, userInfo: nil) else {
            return false
        }
        let s = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        source = s
        guard installed else {
            uninstall()
            return false
        }
        return true
    }

    func uninstall() {
        guard let t = tap else { return }
        if CFMachPortIsValid(t) { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        CFMachPortInvalidate(t)
        tap = nil
        source = nil
        receivedShortcut = false
    }

    private static let callback: CGEventTapCallBack = { _, type, event, _ in
        guard let tap = HotkeyTap.shared, let handler = tap.handler else {
            return Unmanaged.passUnretained(event)
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            handler.tapWasInterrupted()
            tap.receivedShortcut = false
            tap.install()
            return Unmanaged.passUnretained(event)
        }
        let result = handler.handle(event: event, type: type)
        if !tap.receivedShortcut, result == nil, type == .keyDown,
           event.flags.contains(.maskCommand),
           event.getIntegerValueField(.keyboardEventKeycode) == Int64(Keys.tab),
           event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            tap.receivedShortcut = true
        }
        return result
    }
}

#if TESTING
extension HotkeyTap {
    func testDisable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }

    func testInvalidate() {
        if let tap { CFMachPortInvalidate(tap) }
    }
}
#endif
