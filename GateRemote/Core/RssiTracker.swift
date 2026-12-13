import Foundation

/// RSSI 中位数平滑 + 趋势判断，避免信号偶发跳变造成误判。
final class RssiTracker {
    private let windowSize = 5
    private var windows: [String: [Int]] = [:]
    private var previous: [String: Int] = [:]

    /// 返回平滑值和趋势符号（↑ 变强 / ↓ 变弱 / → 平稳）。
    func update(_ key: String, _ value: Int) -> (smooth: Int, trend: String) {
        var window = windows[key] ?? []
        window.append(value)
        if window.count > windowSize { window.removeFirst() }
        windows[key] = window

        let sorted = window.sorted()
        let median = sorted[sorted.count / 2]
        let old = previous[key]
        previous[key] = median

        let trend: String
        if let old = old {
            if median == old { trend = "→" } else if median > old { trend = "↑" } else { trend = "↓" }
        } else {
            trend = "→"
        }
        return (median, trend)
    }

    func reset() {
        windows.removeAll()
        previous.removeAll()
    }

    func reset(_ key: String) {
        windows.removeValue(forKey: key)
        previous.removeValue(forKey: key)
    }
}
