import AppKit
import ApplicationServices

/// 只核验各桌面上都看不到的候选窗口。窗口号变动后，旧请求的答案不能覆盖新请求。
final class StowedWindows {
    static let shared = StowedWindows(read: windowNumbers)

    struct Answer {
        var numbers: Set<Int> = []
        var minimized: Set<Int> = []

        var allMinimized: Bool { !numbers.isEmpty && minimized == numbers }
    }

    private final class Query {
        let numbers: Set<Int>
        let hidden: Bool
        let group = DispatchGroup()
        var answer: Answer?
        var running = false
        var retryAfter = DispatchTime(uptimeNanoseconds: 0)
        var waitAfter = DispatchTime(uptimeNanoseconds: 0)
        var expires = DispatchTime(uptimeNanoseconds: 0)

        init(numbers: Set<Int>, hidden: Bool) {
            self.numbers = numbers
            self.hidden = hidden
        }
    }

    private let lock = NSLock()
    private var queries: [pid_t: Query] = [:]
    private let read: (pid_t, Set<Int>) -> Answer?
    private let now: () -> DispatchTime

    init(now: @escaping () -> DispatchTime = { .now() },
         read: @escaping (pid_t, Set<Int>) -> Answer?) {
        self.now = now
        self.read = read
    }

    /// 各进程并行共用一个截止时间。首次连接应用的 AX 服务可能接近 24 ms，
    /// 仅在缺少答案时多留一帧，避免把刚关闭的窗口按超时逻辑当作最小化。
    func check(_ candidates: [pid_t: [WindowRecord]], hidden: Set<pid_t> = []) -> [pid_t: Answer] {
        let start = DispatchTime.now()
        var cold: [DispatchGroup] = []
        var refresh: [DispatchGroup] = []
        var selected: [pid_t: Query] = [:]
        lock.withLock {
            queries = queries.filter { candidates[$0.key] != nil }
            let time = now()
            for (pid, windows) in candidates {
                let numbers = Set(windows.map(\.number))
                let isHidden = hidden.contains(pid)
                let query: Query
                if let old = queries[pid], old.numbers == numbers, old.hidden == isHidden {
                    query = old
                } else {
                    query = Query(numbers: numbers, hidden: isHidden)
                    queries[pid] = query
                }
                selected[pid] = query
                guard !query.running, time >= query.retryAfter else { continue }
                query.running = true
                if query.answer == nil || time >= query.expires {
                    cold.append(query.group)
                } else if time >= query.waitAfter {
                    refresh.append(query.group)
                }
                DispatchQueue.global(qos: .userInteractive).async(group: query.group) { [self] in
                    let answer = read(pid, numbers)
                    lock.withLock {
                        query.running = false
                        let finished = now()
                        if let answer {
                            query.answer = answer
                            // 同号窗口也会关闭或重新打开。空结果更早复查，短时间内异步刷新。
                            query.retryAfter = finished + .milliseconds(answer.numbers.isEmpty ? 35 : 100)
                            query.waitAfter = finished + .milliseconds(250)
                            query.expires = finished + .seconds(2)
                        } else {
                            query.retryAfter = finished + .milliseconds(500)
                        }
                    }
                }
            }
        }
        for group in refresh { _ = group.wait(timeout: start + .milliseconds(24)) }
        for group in cold { _ = group.wait(timeout: start + .milliseconds(40)) }
        return lock.withLock {
            var results: [pid_t: Answer] = [:]
            let time = now()
            for (pid, query) in selected where queries[pid] === query && time < query.expires {
                results[pid] = query.answer
            }
            return results
        }
    }

    static func windowNumbers(pid: pid_t, candidates: Set<Int>) -> Answer? {
        var value: CFTypeRef?
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.15)
        let status = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
        guard status == .success, let windows = value as? [AXUIElement] else { return nil }
        var answer = Answer()
        let attributes = [kAXRoleAttribute, kAXMinimizedAttribute] as CFArray
        for window in windows {
            let id = WindowAccess.number(of: window)
            if let id, !candidates.contains(id) { continue }
            // 用原来读取角色的一次往返同时核对最小化状态。部分应用不支持批量读取。
            var values: CFArray?
            let result = AXUIElementCopyMultipleAttributeValues(window, attributes, [], &values)
            let fields = values as? [Any]
            var role = fields?.first as? String
            if result != .success || role == nil {
                guard result != .cannotComplete else { return nil }
                var single: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &single) == .success,
                      let value = single as? String else { return nil }
                role = value
            }
            guard role == kAXWindowRole else { continue }
            guard let id else { return nil }
            answer.numbers.insert(id)
            if result == .success, fields?[safe: 1] as? Bool == true { answer.minimized.insert(id) }
        }
        return answer
    }
}
