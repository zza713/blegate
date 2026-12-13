import Foundation
import Combine

/// 一条日志。
struct LogEntry: Identifiable {
    let id = UUID()
    let time: Date
    /// INFO / TX / RX / ERR
    let direction: String
    let device: String?
    let content: String

    var timeText: String { LogEntry.formatter.string(from: time) }

    var line: String {
        "\(timeText) [\(direction)] \(device ?? "-") \(content)"
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}

/// 内存里保留最近 500 条，同时按天追加落盘到 App 沙盒 Documents/logs/ 下。
final class LogBus: ObservableObject {

    @Published private(set) var entries: [LogEntry] = []

    private let limit = 500
    private let fileQueue = DispatchQueue(label: "com.dazha.blegate.log")

    func add(_ direction: String, _ content: String, device: String? = nil) {
        let entry = LogEntry(time: Date(), direction: direction, device: device, content: content)
        if entries.count >= limit {
            entries.removeFirst(entries.count - limit + 1)
        }
        entries.append(entry)
        appendToFile(entry)
    }

    func clear() {
        entries.removeAll()
    }

    func recentText(limit: Int = 500) -> String {
        entries.suffix(limit).map { $0.line }.joined(separator: "\n")
    }

    /// 落盘目录（说明文档里用来告诉用户日志在哪）。
    var directory: URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return documents.appendingPathComponent("logs", isDirectory: true)
    }

    private func appendToFile(_ entry: LogEntry) {
        guard let directory = directory else { return }
        let line = entry.line + "\n"
        let day = LogBus.dayFormatter.string(from: entry.time)
        fileQueue.async {
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("blegate-\(day).log")
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}
