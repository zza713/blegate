import Foundation

/// 把 App 当前状态整理成给 AI 的文本快照（「一键求助」用）。
/// 只包含本机运行状态、用户自己的设备广播字段与日志，不含任何密钥。
enum AiContextBuilder {

    /// 「一键求助」跟在快照后面的提问模板。
    static let askSuffix = """
请只针对我自己的这台设备，判断接下来该查什么。要求：
1. 先给一句结论，说清最可能的原因；
2. 再给 1-3 条按顺序可执行的操作（例如去「调试」页看哪个特征的 properties、在「指令编辑」里改成什么写入方式、日志里该出现哪一行）；
3. 如果信息不够，明确列出还需要我提供哪些数据。
不要提供任何绕过权限、破解、伪造或干扰他人设备的做法。
"""

    static func build(model: GateModel) -> String {
        var lines: [String] = []

        lines.append("【运行环境】iOS 版「道闸遥控」（Swift + SwiftUI + CoreBluetooth）")
        lines.append("【蓝牙状态】\(model.bluetoothHint)")
        lines.append("【扫描状态】\(model.isScanning ? "正在扫描" : "未扫描") · 已发现 \(model.devices.count) 台")
        lines.append("【连接状态】\(model.isConnected ? "已连接：\(model.connectedDisplayName ?? "未知设备")" : (model.isConnecting ? "连接中" : "未连接"))")
        lines.append("【说明】iOS 不向 App 暴露真实 MAC 与原始广播 PDU，设备标识为系统的 UUID，原始广播片段用厂商数据近似替代。")

        lines.append("")
        lines.append("【已发现设备】")
        if model.devices.isEmpty {
            lines.append("- 无")
        } else {
            for device in model.devices.prefix(20) {
                let services = device.features.serviceUuids.isEmpty ? "无" : device.features.serviceUuids.sorted().joined(separator: ",")
                let manufacturerId = device.features.manufacturerId.map { String($0) } ?? "无"
                let manufacturerData = device.features.manufacturerDataHex ?? "无"
                let name = device.name ?? "无"
                lines.append("- 标识 \(device.identifierShort)… · 名称 \(name) · RSSI \(device.rssi) dBm（平滑 \(device.smoothRssi) \(device.trend)）· 识别 \(device.verdict.rawValue) \(device.score) 分 · 命中 \(device.reasons.isEmpty ? "无" : device.reasons.joined(separator: "/")) · 服务 \(services) · 厂商 ID \(manufacturerId) · 厂商数据 \(manufacturerData)")
            }
        }

        lines.append("")
        lines.append("【GATT 特征】")
        if model.gattRows.isEmpty {
            lines.append("- 尚未枚举（未连接或未发现服务）")
        } else {
            for row in model.gattRows.prefix(30) {
                lines.append("- 服务 \(row.serviceUuid) · 特征 \(row.charUuid) · properties \(row.propertyText) · 能力 \(row.capabilities)")
            }
        }

        lines.append("")
        lines.append("【指令表】")
        for command in model.prefs.commands() {
            lines.append("- \(command.name)（\(command.enabled ? "启用" : "停用")）服务 \(command.serviceUuid) 特征 \(command.charUuid) \(command.writeType.title) 字节 \(command.payloadHex)")
        }

        let identify = model.prefs.identifyConfig()
        lines.append("")
        lines.append("【识别阈值】目标 \(identify.scoreTarget) 分 · 疑似 \(identify.scoreCandidate) 分 · RSSI 下限 \(identify.rssiFloor) dBm")

        let smart = model.prefs.smart()
        lines.append("【自动开闸】\(smart.enabled ? "开启" : "关闭") · 阈值 \(smart.threshold) dBm · 连续 \(smart.consecutive) 次 · 冷却 \(smart.cooldownSeconds) 秒 · \(smart.autoConnect ? "允许自动连接" : "不自动连接")")

        lines.append("")
        lines.append("【白名单】")
        let targets = model.prefs.targets()
        if targets.isEmpty {
            lines.append("- 空")
        } else {
            for profile in targets {
                lines.append("- \(profile.summaryLines.joined(separator: " | "))")
            }
        }

        lines.append("")
        lines.append("【最近日志（末尾优先，最多 120 行）】")
        let recent = model.log.entries.suffix(120).map { $0.line }
        if recent.isEmpty {
            lines.append("- 无")
        } else {
            lines.append(contentsOf: recent)
        }

        var text = lines.joined(separator: "\n")
        if text.count > 16000 {
            text = String(text.prefix(16000)) + "\n…（内容过长已截断）"
        }
        return text
    }
}
