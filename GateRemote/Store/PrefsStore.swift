import Foundation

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
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
