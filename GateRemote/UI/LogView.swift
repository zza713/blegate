import SwiftUI

/// 日志页：内存最近 500 条，可清空、可导出；同一份日志按天落盘在 App 沙盒 Documents/logs/。
struct LogView: View {
    @ObservedObject var model: GateModel

    private var entries: [LogEntry] { model.log.entries }

    private func color(for direction: String) -> Color {
        switch direction {
        case "TX": return .blue
        case "RX": return .green
        case "ERR": return .red
        default: return .primary
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("共 \(entries.count) 条（上限 500）")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Spacer()
                Button("清空") { model.log.clear() }
                    .font(.footnote)
                if entries.isEmpty {
                    Text("导出")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } else {
                    ShareLink(item: model.log.recentText()) {
                        Text("导出").font(.footnote)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider()

            if entries.isEmpty {
                Spacer()
                Text("还没有日志。连接设备、写指令后这里会有 TX / RX / INFO 记录。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(entries) { entry in
                                Text(entry.line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(color(for: entry.direction))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(entry.id)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                    .onChange(of: entries.count) { _ in
                        if let last = entries.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                    .onAppear {
                        if let last = entries.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }
}
