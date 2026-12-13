import SwiftUI
import UIKit

/// 枚举 / 找信号向导：扫描 → 选中自己的设备 → 只看不写的枚举 → 生成候选档案。
/// 全程只读，不向任何特征写数据。
struct EnumWizardView: View {
    @ObservedObject var model: GateModel

    @Environment(\.dismiss) private var dismiss

    @State private var selected: BleDevice?
    @State private var candidate: TargetProfile?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button(model.isScanning ? "停止扫描" : "开始扫描") {
                            if model.isScanning {
                                model.stopScan()
                            } else {
                                model.startScan(clearExisting: true)
                            }
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                        Text("\(model.devices.count) 台")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Text("第 1 步：让道闸处于广播状态，从列表里选中它（一般是最强的那台，或备注过的那台）。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } header: {
                    Text("第 1 步 · 扫描并选中自己的设备")
                }

                Section {
                    if model.devices.isEmpty {
                        Text(model.isScanning ? "正在扫描…" : "点上面的「开始扫描」")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    ForEach(model.devices) { device in
                        Button {
                            selected = device
                            candidate = nil
                            copied = false
                            model.connect(device)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.displayName)
                                        .foregroundColor(.primary)
                                    Text("\(device.identifierShort)… · \(device.rssi) dBm · \(device.verdict.rawValue) \(device.score) 分")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if selected?.identifier == device.identifier {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.accentColor)
                                }
                            }
                        }
                    }
                } header: {
                    Text("设备（只读扫描）")
                }

                if let device = selected {
                    Section {
                        ForEach(featureLines(for: device), id: \.self) { line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                        }
                    } header: {
                        Text("第 2 步 · 广播字段（只读）")
                    }

                    Section {
                        Text("连接状态：\(model.statusText)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        if model.gattRows.isEmpty {
                            Text("等待服务发现…（iOS 连接后会枚举全部服务与特征）")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        ForEach(model.gattRows) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.charUuid)
                                    .font(.system(size: 11, design: .monospaced))
                                Text("服务 \(row.serviceUuid)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Text("properties：\(row.propertyText)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    } header: {
                        Text("第 2 步 · GATT 特征（只读，共 \(model.gattRows.count) 条）")
                    }

                    Section {
                        Button("生成候选档案") {
                            candidate = makeCandidate(from: device)
                        }
                        .disabled(!model.isConnected)

                        if let candidate = candidate {
                            ForEach(candidate.summaryLines, id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                            HStack(spacing: 10) {
                                Button(copied ? "已复制" : "复制 JSON") {
                                    copyToPasteboard(candidate)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("加入白名单") {
                                    model.markTarget(device, preferredCharacteristic: candidate.preferredCharacteristicUuid)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("设为我的道闸") {
                                    model.markTarget(device, preferredCharacteristic: candidate.preferredCharacteristicUuid)
                                    model.notify("已设为我的道闸")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    } header: {
                        Text("第 3 步 · 候选档案")
                    } footer: {
                        Text("候选档案只是把上面看到的字段整理成一条白名单记录，方便下次自动识别；它不改设备、不写特征。iOS 不提供真实 MAC，所以标识是系统 UUID。")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("枚举 / 找信号向导")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func featureLines(for device: BleDevice) -> [String] {
        var lines: [String] = [
            "设备标识：\(device.identifier)",
            "广播名称：\(device.name ?? "无")",
            "RSSI：\(device.rssi) dBm（平滑 \(device.smoothRssi) \(device.trend)）",
            "可连接：\(device.features.connectable.map { $0 ? "是" : "否" } ?? "未知")",
            "广播服务 UUID：\(device.features.serviceUuids.isEmpty ? "无" : device.features.serviceUuids.sorted().joined(separator: "、"))",
            "厂商 ID：\(device.features.manufacturerId.map { String($0) } ?? "无")",
            "厂商数据：\(device.features.manufacturerDataHex ?? "无")",
            "TxPower：\(device.features.txPower.map { String($0) } ?? "无")",
            "外观 Appearance：iOS 不提供",
            "原始广播 PDU / 真实 MAC：iOS 不提供"
        ]
        if !device.features.serviceData.isEmpty {
            let pairs = device.features.serviceData.map { "\($0.key)=\($0.value)" }.sorted()
            lines.append("服务数据：" + pairs.joined(separator: "、"))
        }
        return lines
    }

    private func makeCandidate(from device: BleDevice) -> TargetProfile {
        var profile = TargetProfile.from(device: device)
        if let row = model.gattRows.first(where: { $0.writable }) {
            profile.preferredCharacteristicUuid = row.charUuid
        }
        return profile
    }

    private func copyToPasteboard(_ profile: TargetProfile) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profile),
              let text = String(data: data, encoding: .utf8) else {
            model.notify("复制失败")
            return
        }
        UIPasteboard.general.string = text
        copied = true
        model.notify("候选档案 JSON 已复制")
    }
}
