import Foundation

// MARK: - 每台道闸独立保存一份已确认的开闸配置

struct SavedGate: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var deviceIdentifier: String
    var deviceName: String
    var serviceUuid: String
    var charUuid: String
    var writeType: GateWriteType
    var payloadHex: String
    var createdAt = Date()
    var lastUsedAt: Date? = nil
    var isDefault = false
}

/// 本地偏好存储：备注、白名单、指令表、识别阈值、自动开闸参数、冷却时间。
/// 全部走 UserDefaults（JSON 编码），指令表首次返回占位指令。
final class PrefsStore {

    private enum Key {
        static let remarks = "blegate.remarks"
        static let targets = "blegate.targets"
        static let commands = "blegate.commands"
        static let smart = "blegate.smart"
        static let identify = "blegate.identify"
        static let lastAutoAttempt = "blegate.lastAutoAttempt"
        static let trialCandidates = "blegate.trialCandidates"
        static let trialHit = "blegate.trialHit"
        static let savedGates = "blegate.savedGates"
        static let excludedDevices = "blegate.excludedDevices"
        static let migrated = "blegate.savedGates.migrated"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - 已配道闸。删除最后一台后，旧记录也不会重新出现。

    func savedGates() -> [SavedGate] {
        let list = decode([SavedGate].self, from: Key.savedGates) ?? []
        guard !defaults.bool(forKey: Key.migrated) else { return list }
        if list.isEmpty, let hit = trialHit() {
            let name = hit.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            let gate = SavedGate(name: name.isEmpty ? "我的道闸" : name,
                                 deviceIdentifier: hit.deviceIdentifier.uppercased(), deviceName: hit.deviceName,
                                 serviceUuid: hit.serviceUuid, charUuid: hit.charUuid,
                                 writeType: hit.writeType, payloadHex: hit.payloadHex,
                                 createdAt: hit.foundAt, isDefault: true)
            saveGates([gate])
            return [gate]
        }
        defaults.set(true, forKey: Key.migrated)
        return list
    }

    func saveGates(_ list: [SavedGate]) {
        encode(list, to: Key.savedGates)
        defaults.set(true, forKey: Key.migrated)
    }

    // MARK: - 备注

    func remarks() -> [String: String] {
        decode([String: String].self, from: Key.remarks) ?? [:]
    }

    func remark(for identifier: String) -> String {
        remarks()[identifier] ?? ""
    }

    func saveRemark(_ value: String, for identifier: String) {
        var map = remarks()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            map.removeValue(forKey: identifier)
        } else {
            map[identifier] = trimmed
        }
        encode(map, to: Key.remarks)
    }

    func excludedDevices() -> Set<String> {
        Set(defaults.stringArray(forKey: Key.excludedDevices) ?? [])
    }

    func setExcluded(_ excluded: Bool, identifier: String) {
        var values = excludedDevices()
        if excluded { values.insert(identifier) } else { values.remove(identifier) }
        defaults.set(Array(values).sorted(), forKey: Key.excludedDevices)
    }

    // MARK: - 白名单（自家道闸档案）

    func targets() -> [TargetProfile] {
        decode([TargetProfile].self, from: Key.targets) ?? []
    }

    func isTarget(identifier: String) -> Bool {
        targets().contains { $0.identifier.caseInsensitiveCompare(identifier) == .orderedSame }
    }

    func upsert(profile: TargetProfile) {
        var list = targets().filter { $0.identifier.caseInsensitiveCompare(profile.identifier) != .orderedSame }
        list.append(profile)
        encode(list, to: Key.targets)
    }

    func removeTarget(identifier: String) {
        encode(targets().filter { $0.identifier != identifier }, to: Key.targets)
    }

    // MARK: - 指令表

    func commands() -> [CommandSpec] {
        guard let list = decode([CommandSpec].self, from: Key.commands), !list.isEmpty else {
            return CommandSpec.defaults()
        }
        return list
    }

    func saveCommands(_ list: [CommandSpec]) {
        encode(list, to: Key.commands)
    }

    // MARK: - 智能 / 识别参数

    func smart() -> SmartConfig {
        decode(SmartConfig.self, from: Key.smart) ?? SmartConfig()
    }

    func saveSmart(_ value: SmartConfig) {
        encode(value, to: Key.smart)
    }

    func identifyConfig() -> IdentifyConfig {
        decode(IdentifyConfig.self, from: Key.identify) ?? IdentifyConfig()
    }

    func saveIdentifyConfig(_ value: IdentifyConfig) {
        encode(value, to: Key.identify)
    }

    // MARK: - 自动开闸冷却

    var lastAutoAttempt: Date? {
        get { defaults.object(forKey: Key.lastAutoAttempt) as? Date }
        set {
            if let newValue = newValue {
                defaults.set(newValue, forKey: Key.lastAutoAttempt)
            } else {
                defaults.removeObject(forKey: Key.lastAutoAttempt)
            }
        }
    }

    // MARK: - 一键试写（候选指令与试出来的结果）

    func trialCandidates() -> [TrialCandidate] {
        decode([TrialCandidate].self, from: Key.trialCandidates) ?? []
    }

    func saveTrialCandidates(_ list: [TrialCandidate]) {
        encode(list, to: Key.trialCandidates)
    }

    /// 上次试出来能开闸的那条（服务 / 特征 UUID + 写入方式 + 字节），没试出过就是 nil。
    func trialHit() -> TrialHit? {
        decode(TrialHit.self, from: Key.trialHit)
    }

    func saveTrialHit(_ hit: TrialHit) {
        encode(hit, to: Key.trialHit)
    }

    // MARK: - 编解码

    private func decode<T: Decodable>(_ type: T.Type, from key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func encode<T: Encodable>(_ value: T, to key: String) {
        guard let data = try? encoder.encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
