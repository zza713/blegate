import Foundation

/// 用户本人设备的广播特征档案（「加入白名单」保存的那条记录）。
struct TargetProfile: Codable, Equatable, Identifiable {
    /// iOS 端设备标识（CBPeripheral.identifier 的 UUID 字符串）。
    var identifier: String
    /// 兼容从安卓版抄过来的 MAC；iOS 不向 App 暴露真实 MAC，正常情况下留空。
    var mac: String?
    var nameKeywords: [String]
    var serviceUuids: Set<String>
    var manufacturerId: Int?
    var manufacturerPrefixHex: String?
    var rawPrefixHex: String?
    var preferredCharacteristicUuid: String?

    var id: String { identifier }

    static func from(device: BleDevice) -> TargetProfile {
        var keywords: [String] = []
        if let name = device.name, !name.isEmpty { keywords.append(name) }
        return TargetProfile(
            identifier: device.identifier,
            mac: nil,
            nameKeywords: keywords,
            serviceUuids: device.features.serviceUuids,
            manufacturerId: device.features.manufacturerId,
            manufacturerPrefixHex: device.features.manufacturerDataHex.map { String($0.prefix(8)) },
            rawPrefixHex: device.features.rawHex.map { String($0.prefix(8)) },
            preferredCharacteristicUuid: nil
        )
    }

    /// 卡片展示用（枚举向导 / 白名单列表）。
    var summaryLines: [String] {
        let none = "无"
        return [
            "设备标识：\(identifier)",
            "名称特征：\(nameKeywords.isEmpty ? none : nameKeywords.joined(separator: "、"))",
            "广播服务 UUID：\(serviceUuids.isEmpty ? none : serviceUuids.sorted().joined(separator: "、"))",
            "厂商 ID：\(manufacturerId.map { String($0) } ?? none)",
            "厂商数据前缀：\(manufacturerPrefixHex ?? none)",
            "原始广播片段：\(rawPrefixHex ?? none)",
            "推荐可写特征 UUID：\(preferredCharacteristicUuid ?? none)"
        ]
    }
}
