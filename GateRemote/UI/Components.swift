import SwiftUI

/// 顶栏：左边是连接状态，右边是「AI」按钮。
/// AI 调试助手从右上角进，不做成第 6 个底 Tab（安卓 v3 那个坑不再犯）。
struct GateToolbar: ViewModifier {
    @ObservedObject var model: GateModel
    @Binding var showAI: Bool

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.isConnected ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 8, height: 8)
                    Text(model.statusText)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showAI = true
                } label: {
                    Text("AI").font(.footnote.weight(.semibold))
                }
                .accessibilityLabel("AI 调试助手")
            }
        }
    }
}

extension View {
    func gateToolbar(model: GateModel, showAI: Binding<Bool>) -> some View {
        modifier(GateToolbar(model: model, showAI: showAI))
    }
}

/// 长按 1.5 秒才触发的按钮；松手太早给提示，避免误开闸。
struct LongPressGateButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    let enabled: Bool
    let seconds: Double
    let action: () -> Void
    let onTooShort: () -> Void

    @State private var pressing = false
    @State private var completed = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage).font(.title3)
            Text(title).font(.headline)
            Text("长按 \(String(format: "%.1f", seconds)) 秒")
                .font(.caption2)
                .opacity(0.9)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
        .background(tint.opacity(enabled ? (pressing ? 0.95 : 0.72) : 0.22))
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .scaleEffect(pressing ? 0.97 : 1.0)
        .animation(.easeOut(duration: 0.12), value: pressing)
        .onLongPressGesture(minimumDuration: seconds, maximumDistance: 90, pressing: { isPressing in
            pressing = isPressing
            if isPressing {
                completed = false
                return
            }
            if !completed && enabled { onTooShort() }
        }, perform: {
            guard enabled else { return }
            completed = true
            action()
        })
    }
}

/// 底部一闪而过的提示条。
struct ToastBanner: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.secondary.opacity(0.25)))
            .padding(.bottom, 76)
            .padding(.horizontal, 24)
    }
}

/// 控制页的设备行。
struct DeviceRow: View {
    @ObservedObject var model: GateModel
    let device: BleDevice
    let onRemark: () -> Void

    private var isThisConnected: Bool {
        model.isConnected && model.connectedIdentifier?.caseInsensitiveCompare(device.identifier) == .orderedSame
    }

    private var verdictColor: Color {
        switch device.verdict {
        case .target: return .green
        case .candidate: return .orange
        case .unknown: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(device.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(device.verdict.rawValue)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(verdictColor.opacity(0.18))
                    .foregroundColor(verdictColor)
                    .clipShape(Capsule())
            }

            Text("标识 \(device.identifierShort)…（iOS 不显示真实 MAC）")
                .font(.caption2)
                .foregroundColor(.secondary)

            Text("识别 \(device.score) 分 · RSSI \(device.rssi) dBm（平滑 \(device.smoothRssi) \(device.trend)）")
                .font(.caption)

            if !device.reasons.isEmpty {
                Text(device.reasons.joined(separator: "，"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 8) {
                Button(device.remark.isEmpty ? "加备注" : "改备注") { onRemark() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                if isThisConnected {
                    Button("断开") { model.disconnect() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Button(model.isConnecting ? "连接中…" : "连接") { model.connect(device) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(model.isConnecting)
                }

                if model.prefs.isTarget(identifier: device.identifier) {
                    Text("已在白名单")
                        .font(.caption2)
                        .foregroundColor(.green)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// 调试页的一条特征。
struct GattRowView: View {
    @ObservedObject var model: GateModel
    let row: GattRow

    private var isNotifying: Bool { model.notifying.contains(row.charUuid) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.serviceUuid)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(row.charUuid)
                .font(.system(.footnote, design: .monospaced))
            Text("properties：\(row.propertyText) · 能力：\(row.capabilities)")
                .font(.caption2)
                .foregroundColor(.secondary)

            HStack(spacing: 8) {
                if row.readable {
                    Button("读取") { _ = model.read(row) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if row.notifiable {
                    Button(isNotifying ? "停止通知" : "订阅通知") {
                        _ = model.setNotify(row, enabled: !isNotifying)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// 识别页的一行结果。
struct VerdictRow: View {
    @ObservedObject var model: GateModel
    let verdict: Verdict
    let allowMark: Bool
    let device: BleDevice?
    let onShowRules: () -> Void

    private var levelColor: Color {
        switch verdict.level {
        case .target: return .green
        case .candidate: return .orange
        case .weak: return .gray
        case .unknown: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verdict.name ?? "未命名设备")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(verdict.levelText)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(levelColor.opacity(0.18))
                    .foregroundColor(levelColor)
                    .clipShape(Capsule())
            }

            Text(String(verdict.identifier.prefix(8)) + "… · \(verdict.detailText)")
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("打分详情") { onShowRules() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if allowMark, let device = device {
                    Button(model.prefs.isTarget(identifier: device.identifier) ? "已在白名单" : "加入白名单") {
                        model.markTarget(device)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.prefs.isTarget(identifier: device.identifier))
                }
                if !allowMark {
                    Text("模拟数据，不能加入白名单")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
