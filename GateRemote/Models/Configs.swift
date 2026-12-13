import Foundation

/// 识别灵敏度阈值（默认值与安卓 v4 一致：目标 80 分、疑似 50 分、RSSI 下限 -90 dBm）。
struct IdentifyConfig: Codable, Equatable {
    var scoreTarget: Int = 80
    var scoreCandidate: Int = 50
    var rssiFloor: Int = -90
}

/// 靠近自动开闸参数（默认关闭，避免误触发）。
struct SmartConfig: Codable, Equatable {
    var enabled: Bool = false
    var threshold: Int = -65
    var consecutive: Int = 3
    var cooldownSeconds: Int = 60
    var autoConnect: Bool = false
}
