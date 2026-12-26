import AppKit
import ApplicationServices

/// 只核验各桌面上都看不到的候选窗口。窗口号变动后，旧请求的答案不能覆盖新请求。
enum StowedWindows {
    private final class Query {
        let numbers: Set<Int>
        let group = DispatchGroup()
        var answer: Set<Int>?
        var running = false
        var retryAfter = DispatchTime.now()

        init(_ numbers: Set<Int>) { self.numbers = numbers }
    }

    private static let lock = NSLock()
    private static var queries: [pid_t: Query] = [:]

    /// 字典中缺少某个 pid 表示超时，空集合表示应用明确没有这些窗口。
    static func check(_ candidates: [pid_t: [WindowRecord]]) -> [pid_t: Set<Int>] {
        let deadline = DispatchTime.now() + .milliseconds(24)
        let started: [pid_t: Query] = lock.withLock {
            queries = queries.filter { candidates[$0.key] != nil || $0.value.running }
            var started: [pid_t: Query] = [:]
            for (pid, windows) in candidates {
                let numbers = Set(windows.map(\.number))
                let query: Query
                if let old = queries[pid], old.numbers == numbers {
                    query = old
                } else {
                    query = Query(numbers)
                    queries[pid] = query
                }
                guard !query.running, DispatchTime.now() >= query.retryAfter else { continue }
                query.running = true
                started[pid] = query
                DispatchQueue.global(qos: .userInteractive).async(group: query.group) {
                    let answer = windowNumbers(pid: pid, candidates: numbers)
                    lock.withLock {
                        query.running = false
                        if let answer {
                            query.answer = answer
                        } else {
                            query.retryAfter = .now() + .milliseconds(500)
                        }
                    }
                }
            }
            return started
        }
        for query in started.values { _ = query.group.wait(timeout: deadline) }
        return lock.withLock {
            var results: [pid_t: Set<Int>] = [:]
            for (pid, windows) in candidates {
                guard let query = queries[pid], query.numbers == Set(windows.map(\.number)) else { continue }
                results[pid] = query.answer
            }
            return results
        }
    }

    private static func windowNumbers(pid: pid_t, candidates: Set<Int>) -> Set<Int>? {
        var value: CFTypeRef?
        let element = AXUIElementCreateApplication(pid)
        let status = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
        if status == .cannotComplete { return nil }
        var ids = Set<Int>()
        for window in value as? [AXUIElement] ?? [] {
            let id = WindowAccess.number(of: window)
            if let id, !candidates.contains(id) { continue }
            // 访达的桌面背景也会出现在 AX 列表中。
            var role: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &role)
            if result == .cannotComplete { return nil }
            guard role as? String == kAXWindowRole else { continue }
            guard let id else { return candidates }
            ids.insert(id)
        }
        return ids
    }
}
