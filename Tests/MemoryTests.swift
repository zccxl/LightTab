import AppKit

/// 反复呼出面板，内存不能一直涨。
/// 必须跑在真正的应用主循环里：只有它会按轮次清空自动释放池，否则会误判成泄漏
func testMemory() {
    var environment = SwitcherEnvironment.live // 用真实的应用列表和图标；只呼出和取消，从不跳转
    environment.apps = { mru, ready in
        ready(AppEnumerator.appsWithWindows(mru: mru, excludePid: getpid()))
    }
    environment.screen = { testScreen }
    environment.isCommandHeld = { true }
    environment.activate = { _ in check("没有误跳转", false) }
    let switcher = SwitcherController(mru: MRU(), environment: environment)
    switcher.testPanel.alphaValue = 0

    func press(_ key: Int) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true)!
        event.flags = .maskCommand
        _ = switcher.handle(event: event, type: .keyDown)
    }

    let rounds = 300
    var round = 0, baseline = 0.0, costs: [Double] = [], timer: Timer?
    timer = Timer(timeInterval: 0.012, repeats: true) { _ in
        if switcher.isActive {
            press(Keys.escape)
            round += 1
            if round == 60 { baseline = MemoryFootprint.currentMB() } // 前几十次在填充系统缓存，不算
            guard round >= rounds else { return }
            timer?.invalidate()
            let now = MemoryFootprint.currentMB(), median = costs.sorted()[costs.count / 2]
            check("呼出 \(rounds) 次内存不增长", now - baseline < 5,
                  String(format: "第 60 次 %.1f MB，第 %d 次 %.1f MB", baseline, rounds, now))
            note(String(format: "内存 %.1f MB；呼出并弹出面板的中位耗时 %.1f 毫秒", now, median))
            finish()
        } else {
            costs.append(milliseconds {
                press(Keys.tab)
                switcher.testReveal()
            })
            (0..<3).forEach { _ in press(Keys.right) }
        }
    }
    RunLoop.main.add(timer!, forMode: .common)
    NSApp.run()
}
