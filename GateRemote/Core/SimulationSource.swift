import Foundation

/// 三组与安卓 v4 等价的模拟广播样本：无设备时也能验证识别打分逻辑。
enum SimulationSource {

    /// 模拟用的对照档案（白名单里放一条这样的记录来试打分）。
    static let sampleProfile = TargetProfile(
        identifier: "SIM-DEMO-0000-0000-0000-000000000001",
        mac: "AA:BB:CC:DD:EE:01",
        nameKeywords: ["GateDemo"],
        serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
        manufacturerId: 76,
        manufacturerPrefixHex: "4C000215",
        rawPrefixHex: "020106",
        preferredCharacteristicUuid: "0000FFE1-0000-1000-8000-00805F9B34FB"
    )

    static let setTitles = ["强信号样本", "混合样本", "弱信号样本"]

    static let sampleSets: [[BleDevice]] = [strongSet, mixedSet, weakSet]

    // MARK: - 样本组

    private static var strongSet: [BleDevice] {
        [
            make(identifier: "SIM-A-0000-0000-000000000001", name: "GateDemo-A", rssi: -55,
                 serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: 76, manufacturerDataHex: "4C000215AABB", rawHex: "0201064C000215AABB"),
            make(identifier: "SIM-A-0000-0000-000000000002", name: "GateDemo-B", rssi: -68,
                 serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: nil, manufacturerDataHex: nil, rawHex: "020106"),
            make(identifier: "SIM-A-0000-0000-000000000003", name: "MiBand-Unknown", rssi: -75,
                 serviceUuids: ["0000180D-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: 6, manufacturerDataHex: "06000109", rawHex: "0201060600010")
        ]
    }

    private static var mixedSet: [BleDevice] {
        [
            make(identifier: "SIM-B-0000-0000-000000000004", name: "Unknown-FFE0", rssi: -60,
                 serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: nil, manufacturerDataHex: nil, rawHex: "02010600112233"),
            make(identifier: "SIM-B-0000-0000-000000000005", name: "GateDemo-C", rssi: -72,
                 serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: 76, manufacturerDataHex: "4C0009990011", rawHex: "0201064C0009990011")
        ]
    }

    private static var weakSet: [BleDevice] {
        [
            make(identifier: "SIM-C-0000-0000-000000000006", name: "GateDemo-D", rssi: -95,
                 serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: 76, manufacturerDataHex: "4C000215AABB", rawHex: "0201064C000215AABB"),
            make(identifier: "SIM-C-0000-0000-000000000007", name: "GateDemo-E", rssi: -70,
                 serviceUuids: ["0000FFE0-0000-1000-8000-00805F9B34FB"],
                 manufacturerId: nil, manufacturerDataHex: nil, rawHex: nil)
        ]
    }

    private static func make(identifier: String,
                             name: String?,
                             rssi: Int,
                             serviceUuids: [String],
                             manufacturerId: Int?,
                             manufacturerDataHex: String?,
                             rawHex: String?) -> BleDevice {
        var features = BroadcastFeatures()
        features.identifier = identifier
        features.name = name
        features.serviceUuids = Set(serviceUuids.map { $0.uppercased() })
        features.manufacturerId = manufacturerId
        features.manufacturerDataHex = manufacturerDataHex
        features.rawHex = rawHex
        features.rssi = rssi

        var device = BleDevice(identifier: identifier)
        device.name = name
        device.rssi = rssi
        device.smoothRssi = rssi
        device.trend = "→"
        device.features = features
        return device
    }
}
