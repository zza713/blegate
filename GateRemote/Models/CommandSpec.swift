import Foundation

/// 特征写入方式。
enum GateWriteType: Int, Codable, CaseIterable {
    case withResponse = 0
    case withoutResponse = 1

    var title: String {
        switch self {
        case .withResponse: return "有响应写入（write）"
        case .withoutResponse: return "无响应写入（writeWithoutResponse）"
        }
    }
}

/// 一条可配置的指令。
/// 服务 / 特征 UUID 与指令字节都是**占位值**，必须按自家道闸自填（见说明文档）。
struct CommandSpec: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var serviceUuid: String
    var charUuid: String
    var writeType: GateWriteType
    var payloadHex: String
    var enabled: Bool

    /// 占位服务 UUID（需按自家道闸替换）。
    static let placeholderService = "0000FFE0-0000-1000-8000-00805F9B34FB"
    /// 占位特征 UUID（需按自家道闸替换）。
    static let placeholderCharacteristic = "0000FFE1-0000-1000-8000-00805F9B34FB"

    /// 以下四条均为占位指令，字节值与真实道闸无关。
    static func defaults() -> [CommandSpec] {
        [
            CommandSpec(id: "open", name: "打开道闸", serviceUuid: placeholderService, charUuid: placeholderCharacteristic, writeType: .withResponse, payloadHex: "01 00", enabled: true),
            CommandSpec(id: "close", name: "关闭道闸", serviceUuid: placeholderService, charUuid: placeholderCharacteristic, writeType: .withResponse, payloadHex: "02 00", enabled: true),
            CommandSpec(id: "trigger", name: "触发识别", serviceUuid: placeholderService, charUuid: placeholderCharacteristic, writeType: .withResponse, payloadHex: "03 00", enabled: true),
            CommandSpec(id: "autoOpen", name: "靠近自动开闸", serviceUuid: placeholderService, charUuid: placeholderCharacteristic, writeType: .withResponse, payloadHex: "04 01", enabled: true)
        ]
    }
}
