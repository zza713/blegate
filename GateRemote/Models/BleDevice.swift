import Foundation

/// 广播中可用于识别的公开特征。
/// 注意：iOS 的 CoreBluetooth 不提供原始广播 PDU，也拿不到真实 MAC 和 Appearance，
/// 所以 rawHex 用厂商数据近似替代，appearance 恒为空（说明文档里已写明）。
struct BroadcastFeatures {
    var serviceUuids: Set<String> = []
    var manufacturerId: Int?
    var manufacturerDataHex: String?
    var manufacturerData: Data?
    var txPower: Int?
    var rawHex: String?
    var serviceData: [String: String] = [:]
    var connectable: Bool?
    var identifier: String = ""
    var name: String?
    var rssi: Int = 0
}

enum DeviceVerdict: String {
    case target = "目标道闸"
    case candidate = "疑似目标"
    case unknown = "陌生设备"
}

/// 扫描到的一台 BLE 设备。
/// iOS 上标识是 CBPeripheral 的 UUID（identifier），不是 MAC，界面里会明确标出来。
struct BleDevice: Identifiable {
    let identifier: String
    var name: String?
    var remark: String = ""
    var rssi: Int = 0
    var smoothRssi: Int = 0
    var trend: String = "→"
    var features: BroadcastFeatures = BroadcastFeatures()
    var lastSeen: Date = Date()
    var verdict: DeviceVerdict = .unknown
    var score: Int = 0
    var reasons: [String] = []
    var excluded = false

    var id: String { identifier }

    /// 备注 > 广播名称 > 未命名。
    var displayName: String {
        if !remark.isEmpty { return remark }
        if let name = name, !name.isEmpty { return name }
        return "未命名设备"
    }

    /// 设备标识太长，列表里只显示前 8 位。
    var identifierShort: String { String(identifier.prefix(8)) }

    var rssiText: String { "\(rssi) dBm" }

    var detailText: String {
        "\(verdict.rawValue) · \(score) 分 · RSSI \(rssi) dBm（平滑 \(smoothRssi) \(trend)）"
    }
}
