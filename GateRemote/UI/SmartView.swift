import SwiftUI

/// 智能页：靠近自动开闸的参数（默认关闭，避免误触发）。
struct SmartView: View {
    @ObservedObject var model: GateModel

    private var binding: Binding<SmartConfig> {
        Binding(
            get: { model.prefs.smart() },
            set: { model.applySmart($0) }
        )
    }

    private var lastAutoText: String {
        guard let last = model.prefs.lastAutoAttempt else { return "还没触发过" }
        return SmartView.formatter.string(from: last)
    }

    var body: some View {
        Form {
            Section {
                Toggle("启用靠近自动开闸", isOn: binding.enabled)
                Stepper(value: binding.threshold, in: -100...0, step: 1) {
                    Text("触发阈值 \(binding.wrappedValue.threshold) dBm")
                }
                Stepper(value: binding.consecutive, in: 1...10) {
                    Text("连续满足 \(binding.wrappedValue.consecutive) 次")
                }
                Stepper(value: binding.cooldownSeconds, in: 5...600, step: 5) {
                    Text("冷却 \(binding.wrappedValue.cooldownSeconds) 秒")
                }
                Toggle("未连接时允许自动连接", isOn: binding.autoConnect)
                Button("恢复默认（-65 / 3 次 / 60 秒）") {
                    model.applySmart(SmartConfig())
                }
                .font(.footnote)
            } header: {
                Text("自动开闸")
            } footer: {
                Text("判定用的是识别页的「目标道闸」结论：只有白名单里的设备才会触发，而且必须连接着它本人。")
            }

            Section("当前状态") {
                LabeledContent("连接", value: model.isConnected ? (model.connectedDisplayName ?? "已连接") : "未连接")
                LabeledContent("识别到目标数", value: "\(model.devices.filter { $0.verdict == .target }.count) 台")
                LabeledContent("最近一次自动开闸", value: lastAutoText)
            }

            Section("说明") {
                Text("1. 先把自家道闸「加入白名单」，自动开闸才有判断依据。\n2. 阈值建议从 -65 dBm 起试，太灵敏会提前触发。\n3. 冷却时间防止来回走动时反复写指令。\n4. 参数改了会立刻生效，并把累计次数清零。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}
