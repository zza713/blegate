import SwiftUI

/// 识别页：阈值调节 + 打分排序 + 模拟测试（无设备时也能验证打分逻辑）。
struct SignalView: View {
    @ObservedObject var model: GateModel

    @State private var simulated = false
    @State private var sampleIndex = 0
    @State private var rulesVerdict: Verdict?
    @State private var showRules = false

    private var configBinding: Binding<IdentifyConfig> {
        Binding(
            get: { model.prefs.identifyConfig() },
            set: { model.applyIdentifyConfig($0) }
        )
    }

    private var verdicts: [Verdict] {
        let config = model.prefs.identifyConfig()
        if simulated {
            return SignalIdentifier.ranking(devices: SimulationSource.sampleSets[sampleIndex],
                                            profiles: [SimulationSource.sampleProfile],
                                            config: config)
        }
        return SignalIdentifier.ranking(devices: model.devices,
                                        profiles: model.prefs.targets(),
                                        config: config)
    }

    private func device(for verdict: Verdict) -> BleDevice? {
        model.devices.first { $0.identifier == verdict.identifier }
    }

    var body: some View {
        List {
            Section {
                Toggle("模拟测试（不连真实设备）", isOn: $simulated)
                if simulated {
                    Picker("样本组", selection: $sampleIndex) {
                        ForEach(SimulationSource.setTitles.indices, id: \.self) { index in
                            Text(SimulationSource.setTitles[index]).tag(index)
                        }
                    }
                    Text("模拟对照档案：名称特征 GateDemo、服务 FFE0、厂商 ID 76、厂商数据前缀 4C000215、原始广播前缀 020106。看分数是否合理来校准下面的阈值；模拟数据不会写入白名单。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } else {
                    Text("只读广播里的公开字段做打分排序：设备标识、名称、服务 UUID、厂商 ID / 数据、原始广播片段。不做任何破解或伪造。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section("判定阈值") {
                Stepper(value: configBinding.scoreTarget, in: 0...200, step: 5) {
                    Text("目标道闸 ≥ \(configBinding.wrappedValue.scoreTarget) 分")
                }
                Stepper(value: configBinding.scoreCandidate, in: 0...200, step: 5) {
                    Text("疑似目标 ≥ \(configBinding.wrappedValue.scoreCandidate) 分")
                }
                Stepper(value: configBinding.rssiFloor, in: -100...0, step: 1) {
                    Text("信号过弱下限 \(configBinding.wrappedValue.rssiFloor) dBm")
                }
                Button("恢复默认（80 / 50 / -90）") {
                    model.applyIdentifyConfig(IdentifyConfig())
                }
                .font(.footnote)
            }

            Section {
                if verdicts.isEmpty {
                    Text(simulated ? "样本为空" : "还没有设备，先去「控制」页打开蓝牙扫描")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                ForEach(verdicts, id: \.identifier) { verdict in
                    VerdictRow(model: model,
                               verdict: verdict,
                               allowMark: !simulated,
                               device: device(for: verdict)) {
                        rulesVerdict = verdict
                        showRules = true
                    }
                }
            } header: {
                Text("排序结果（\(verdicts.count)）")
            }

            Section("白名单（\(model.prefs.targets().count)）") {
                let targets = model.prefs.targets()
                if targets.isEmpty {
                    Text("还没有白名单。识别到自己的道闸后，点「加入白名单」，靠近自动开闸才能生效。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                ForEach(targets) { profile in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(profile.nameKeywords.first ?? "未命名")
                            .font(.subheadline.weight(.semibold))
                        Text(String(profile.identifier.prefix(8)) + "…")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(profile.serviceUuids.isEmpty ? "无服务 UUID 特征" : profile.serviceUuids.sorted().joined(separator: "、"))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .swipeActions {
                        Button("移除", role: .destructive) {
                            model.removeTarget(profile)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .sheet(isPresented: $showRules) {
            RulesSheet(verdict: rulesVerdict)
        }
    }
}

/// 打分详情：每条规则命中了多少分。
struct RulesSheet: View {
    let verdict: Verdict?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let verdict = verdict {
                    Section("结论") {
                        Text("\(verdict.name ?? "未命名设备") · \(verdict.levelText)")
                        Text("合计 \(verdict.score) 分 · RSSI \(verdict.rssi) dBm \(verdict.trend)")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Section("规则明细") {
                        ForEach(verdict.rules.indices, id: \.self) { index in
                            let rule = verdict.rules[index]
                            HStack {
                                Image(systemName: rule.matched ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(rule.matched ? .green : .secondary)
                                Text(rule.label)
                                Spacer()
                                Text(rule.matched ? "+\(rule.points)" : "0")
                                    .foregroundColor(rule.matched ? .green : .secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                } else {
                    Text("没有数据")
                }
            }
            .navigationTitle("打分详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
