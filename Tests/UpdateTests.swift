import Foundation

@MainActor
func testUpdates() {
    let suite = "LightTab.Tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let notes = "English notes\r\n\r\n---\r\n\r\n中文说明"
    func release(_ tag: String, draft: Bool = false, beta: Bool = false) -> UpdateRelease {
        UpdateRelease(tagName: tag, body: notes, draft: draft, prerelease: beta)
    }
    let latest = release("v1.10.0")
    func comparison(_ item: UpdateRelease) -> ComparisonResult? {
        try? item.compare(to: "1.7.0")
    }
    check("版本按数字比较，1.10 比 1.7 新", comparison(latest) == .orderedDescending)
    check("兼容带 v 和不带 v 的正式版", comparison(release("1.7.0")) == .orderedSame &&
          comparison(release("v1.6.2")) == .orderedAscending)
    let invalid = ["v2.0.0-beta", "1.2", "1.7.0/../test", "2.00.0", "v-1.2.3", "1..0", "v1.7.0+1"]
    check("排除草稿、预览版和不合规范的标签", invalid.allSatisfy { comparison(release($0)) == nil } &&
          comparison(release("v2.0.0", draft: true)) == nil && comparison(release("2.0.0", beta: true)) == nil)
    check("只打开本项目对应的正式发布页",
          latest.page.absoluteString == "https://github.com/zccxl/LightTab/releases/tag/v1.10.0")
    check("按界面语言显示中英文更新日志", latest.notes(for: .english) == "English notes" &&
          latest.notes(for: .chinese) == "中文说明")

    let original = Language.selection
    Language.selection = .chinese
    check("简体中文资源与格式参数", L10n.text("window.full") == "全屏" &&
          L10n.text("size.limit", "120%") == "120%，屏幕已占满")
    check("中文授权引导能区分授权范围、等待试按和已接收", L10n.text("permissions.override") == "系统与App保护覆盖"
          && L10n.text("permissions.verify").contains("验证") && L10n.text("permissions.ready").contains("已收到"))
    Language.selection = .english
    check("英文资源与格式参数", L10n.text("window.full") == "Full Screen" &&
          L10n.text("size.limit", "120%") == "120% · At limit")
    check("英文授权引导能区分授权范围、等待试按和已接收",
          L10n.text("permissions.override") == "System & App Protection Override"
              && L10n.text("permissions.verify").contains("verify") && L10n.text("permissions.ready").contains("received"))
    Language.selection = original

    var responsesChecked = false
    let networkTests = Task {
        await testUpdateResponses()
        responsesChecked = true
    }
    if !waitUntil(5, { responsesChecked }) {
        networkTests.cancel()
        check("模拟发布信息请求完成", false)
    }

    var reply: Result<UpdateRelease, Error> = .success(latest)
    var calls = 0
    var shown: [UpdateController.Presentation] = []
    let updates = UpdateController(defaults: defaults, installed: "1.7.0") {
        calls += 1
        return try reply.get()
    }
    defer { updates.stop() }
    updates.present = { shown.append($0) }
    func completed() -> Bool { waitUntil(2) { !updates.checking } }
    updates.start()
    check("首次启动默认关闭自动检查", !updates.automatic && !updates.checking && calls == 0)
    updates.automatic = true
    check("后台发现新版本，只更新菜单", completed() && calls == 1 && shown.isEmpty && updates.available == latest)
    updates.automatic = false
    updates.automatic = true
    check("开关和重启不能绕过 24 小时间隔", !updates.checking && calls == 1)
    let restored = UpdateController(defaults: defaults, installed: "1.7.0")
    restored.start()
    check("重启后恢复提示且不重复联网", restored.available == latest && !restored.checking)
    restored.stop()

    updates.skip(latest)
    check("跳过此版本后隐藏提示", updates.available == nil)
    updates.checkNow()
    updates.checkNow()
    check("连续点击置前检查窗口，合并请求，手动检查可查看跳过的版本",
          completed() && calls == 2 && shown == [.checking, .checking, .available(latest)] && updates.available == nil)
    updates.remindLater(latest)
    check("稍后提醒取代跳过并延迟一天", updates.available == nil &&
          (defaults.object(forKey: "LightTab.updates.remindAfter") as? Date)?.timeIntervalSinceNow ?? 0 > 86_395)
    defaults.set(Date.distantPast, forKey: "LightTab.updates.remindAfter")
    updates.start()
    check("稍后提醒到期后再次显示", updates.available == latest)
    updates.skip(latest)
    reply = .success(release("v2.0.0"))
    shown.removeAll()
    defaults.set(Date.distantPast, forKey: "LightTab.updates.lastAttempt")
    updates.start()
    check("跳过旧版不影响后续新版", completed() && updates.available?.version == "2.0.0" && shown.isEmpty)
    reply = .failure(URLError(.notConnectedToInternet))
    defaults.set(Date.distantPast, forKey: "LightTab.updates.lastAttempt")
    updates.start()
    check("后台断网静默处理且保留已有提醒", completed() && shown.isEmpty && updates.available?.version == "2.0.0")
    defaults.set(Date.distantPast, forKey: "LightTab.updates.lastAttempt")
    updates.start()
    let before = calls
    updates.checkNow()
    check("手动检查复用后台请求并显示断网原因", completed() && calls == before + 1 && shown.last == .failed(offline: true))

    reply = .success(release("v1.7.0"))
    updates.checkNow()
    check("更新后清除旧提示", completed() && shown.last == .current && updates.available == nil)
    reply = .success(release("v1.6.2"))
    updates.checkNow()
    check("本地开发版较新时显示两个版本号", completed() && shown.last == .ahead("1.6.2"))
    shown.removeAll()
    updates.checkNow()
    updates.cancelManualCheck()
    spin(0.04)
    check("取消后晚到的结果不会打开窗口", !updates.checking && shown == [.checking])
    updates.automatic = false
    defaults.set(Date.distantPast, forKey: "LightTab.updates.lastAttempt")
    updates.automatic = true
    updates.automatic = false
    spin(0.04)
    check("关闭自动检查取消后台请求", !updates.checking && !updates.automatic && updates.available == nil)
}

/// Exercise the production request order and response validation entirely offline.
@MainActor
private func testUpdateResponses() async {
    let api = "https://api.github.com/repos/zccxl/LightTab/releases/latest"
    let page = "https://github.com/zccxl/LightTab/releases"
    let asset = "https://release-assets.githubusercontent.com/github-production-release-asset/update.json"
    let stable = UpdateRelease(tagName: "v1.8.0", body: "Notes", draft: false, prerelease: false)
    let preview = UpdateRelease(tagName: "v1.8.0", body: nil, draft: false, prerelease: true)
    typealias Response = (Data, URLResponse)
    func response(_ location: String, _ status: Int, _ release: UpdateRelease? = nil) -> Response {
        let data = release.map { try! JSONEncoder().encode($0) } ?? Data()
        let http = HTTPURLResponse(url: URL(string: location)!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, http)
    }
    func simulate(_ replies: [Response]) async -> (release: UpdateRelease?, requests: [String]) {
        var requests: [String] = []
        let result = try? await UpdateRelease.fetch { request in
            requests.append("\(request.httpMethod!) \(request.url!.absoluteString)")
            guard let response = replies[safe: requests.count - 1] else { throw URLError(.notConnectedToInternet) }
            return response
        }
        return (result, requests)
    }

    let first = "GET \(api)"
    let second = "GET \(page)/latest/download/update.json"
    let third = "HEAD \(page)/latest"
    let limited = response(api, 403)
    let absent = response("\(page)/download/v1.6.2/update.json", 404)
    let tag = response("\(page)/tag/v1.6.2", 200)
    let normal = await simulate([response(api, 200, stable)])
    check("GitHub API 成功后只请求一次", normal.requests == [first] && normal.release == stable)
    let fallback = await simulate([limited, response(asset, 200, stable)])
    check("限流后读取官方附件", fallback.requests == [first, second] && fallback.release == stable)
    let legacy = await simulate([limited, absent, tag])
    check("旧版缺少附件时从发布页跳转识别版本",
          legacy.requests == [first, second, third] && legacy.release?.version == "1.6.2" && legacy.release?.body == nil)
    let invalid = await simulate([response(api, 200), response(asset, 200, stable)])
    check("接口返回无效 JSON 时使用附件", invalid.release == stable)
    let beta = await simulate([response(api, 200, preview), absent, tag])
    check("预览版不能通过无元数据的发布页绕过检查", beta.release == nil && beta.requests == [first])
    let untrusted = await simulate([limited, response("https://example.org/update.json", 200, stable),
                                    response("https://github.com/other/LightTab/releases/tag/v1.8.0", 200)])
    check("忽略站外附件和其他仓库的发布页", untrusted.release == nil && untrusted.requests == [first, second, third])
    let offline = await simulate([])
    check("断网时停止尝试其他地址", offline.release == nil && offline.requests == [first])
}
