import Foundation
import CoreBluetooth

/// 一条 GATT 特征记录，只用于中性枚举、展示与选择。
struct GattRow: Identifiable {
    let serviceUuid: String
    let charUuid: String
    let properties: CBCharacteristicProperties
    /// 真正拿来做 read / write / notify 的对象引用。
    let characteristic: CBCharacteristic

    var id: String { "\(serviceUuid)/\(charUuid)" }

    var readable: Bool { properties.contains(.read) }

    var writable: Bool { properties.contains(.write) || properties.contains(.writeWithoutResponse) }

    var notifiable: Bool { properties.contains(.notify) || properties.contains(.indicate) }

    /// 列表右侧的简短能力摘要。
    var capabilities: String {
        var parts: [String] = []
        if readable { parts.append("读") }
        if writable { parts.append("写") }
        if notifiable { parts.append("通知") }
        return parts.isEmpty ? "无" : parts.joined(separator: " / ")
    }

    /// properties 完整展开，方便对着自家道闸的文档核对。
    var propertyText: String {
        var parts: [String] = []
        if properties.contains(.broadcast) { parts.append("广播") }
        if properties.contains(.read) { parts.append("读取") }
        if properties.contains(.write) { parts.append("写入") }
        if properties.contains(.writeWithoutResponse) { parts.append("无响应写入") }
        if properties.contains(.notify) { parts.append("通知") }
        if properties.contains(.indicate) { parts.append("指示") }
        if properties.contains(.authenticatedSignedWrites) { parts.append("带鉴权写入") }
        if properties.contains(.extendedProperties) { parts.append("扩展属性") }
        return parts.isEmpty ? "无" : parts.joined(separator: " / ")
    }
}
