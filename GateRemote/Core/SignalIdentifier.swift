import Foundation

/// 识别等级。
enum SignalLevel {
    case target
    case candidate
    case unknown
    case weak
}

/// 单条打分规则及其是否命中。
struct ScoreRule {
    let label: String
    let points: Int
    let matched: Bool
}

/// 一台设备相对某个档案的打分结果。
struct Verdict {
    var identifier: String
    var name: String?
    var rssi: Int
    var score: Int
    var level: SignalLevel
    var rules: [ScoreRule]
    var trend: String

    var levelText: String {
        switch level {
        case .target: return "目标道闸"
        case .candidate: return "疑似目标"
        case .unknown: return "陌生设备"
        case .weak: return "信号过弱"
        }
    }

    /// 命中的加分项，例如「名称命中 +40」。
    var matchedReasons: [String] {
        rules.filter { $0.matched && $0.points > 0 }.map { "\($0.label) +\($0.points)" }
    }

    var detailText: String {
        let reasons = matchedReasons
        let reasonText = reasons.isEmpty ? "无命中项" : reasons.joined(separator: "，")
        return "\(score) 分 · RSSI \(rssi) dBm \(trend) · \(reasonText)"
    }
}

/// 只看广播里的公开字段做打分排序，不做任何破解或伪造。
/// 规则与安卓 v4 对齐，只把「MAC 完全一致」换成「设备标识一致」，
/// 因为 iOS 不向 App 暴露真实 MAC，CBPeripheral.identifier 承担同一角色。
enum SignalIdentifier {

    static let identifierRulePoints = 100
    static let nameRulePoints = 40
    static let serviceRulePoints = 40
    static let singleServiceRulePoints = 30
    static let manufacturerIdPoints = 25
    static let manufacturerPrefixPoints = 25
    static let rawPrefixPoints = 20

    static func score(features: BroadcastFeatures,
                      identifier: String,
                      name: String?,
                      rssi: Int,
                      profile: TargetProfile,
                      config: IdentifyConfig) -> Verdict {

        let deviceServices = Set(features.serviceUuids.map { $0.uppercased() })
        let profileServices = Set(profile.serviceUuids.map { $0.uppercased() })
        let overlapped = deviceServices.intersection(profileServices)

        let identifierMatched = !profile.identifier.isEmpty
            && identifier.caseInsensitiveCompare(profile.identifier) == .orderedSame

        var macMatched = false
        if let mac = profile.mac, !mac.isEmpty {
            let left = mac.replacingOccurrences(of: ":", with: "")
            let right = identifier.replacingOccurrences(of: ":", with: "")
            macMatched = left.caseInsensitiveCompare(right) == .orderedSame
        }

        var nameMatched = false
        for keyword in profile.nameKeywords where !keyword.isEmpty {
            if let name = name, name.localizedCaseInsensitiveContains(keyword) {
                nameMatched = true
                break
            }
        }

        var manufacturerIdMatched = false
        if let expected = profile.manufacturerId {
            manufacturerIdMatched = features.manufacturerId == expected
        }

        let manufacturerPrefix = Hex.normalized(profile.manufacturerPrefixHex ?? "")
        let manufacturerData = (features.manufacturerDataHex ?? "").uppercased()
        let manufacturerPrefixMatched = !manufacturerPrefix.isEmpty && manufacturerData.hasPrefix(manufacturerPrefix)

        let rawPrefix = Hex.normalized(profile.rawPrefixHex ?? "")
        let rawHex = (features.rawHex ?? "").uppercased()
        let rawPrefixMatched = !rawPrefix.isEmpty && rawHex.hasPrefix(rawPrefix)

        let rules = [
            ScoreRule(label: "设备标识一致", points: identifierRulePoints, matched: identifierMatched || macMatched),
            ScoreRule(label: "名称命中", points: nameRulePoints, matched: nameMatched),
            ScoreRule(label: overlapped.count <= 1 ? "单个服务 UUID 命中" : "多个服务 UUID 命中",
                      points: overlapped.isEmpty ? 0 : (overlapped.count == 1 ? singleServiceRulePoints : serviceRulePoints),
                      matched: !overlapped.isEmpty),
            ScoreRule(label: "厂商 ID 命中", points: manufacturerIdPoints, matched: manufacturerIdMatched),
            ScoreRule(label: "厂商数据前缀命中", points: manufacturerPrefixPoints, matched: manufacturerPrefixMatched),
            ScoreRule(label: "原始广播片段命中", points: rawPrefixPoints, matched: rawPrefixMatched)
        ]

        let total = rules.filter { $0.matched }.reduce(0) { $0 + $1.points }
        var level: SignalLevel
        if total >= config.scoreTarget {
            level = .target
        } else if total >= config.scoreCandidate {
            level = .candidate
        } else {
            level = .unknown
        }
        if rssi < config.rssiFloor { level = .weak }

        return Verdict(identifier: identifier, name: name, rssi: rssi, score: total, level: level, rules: rules, trend: "→")
    }

    /// 取所有档案里的最高分作为该设备的结论。
    static func identify(_ device: BleDevice, profiles: [TargetProfile], config: IdentifyConfig) -> Verdict {
        var best: Verdict?
        for profile in profiles {
            let candidate = score(features: device.features,
                                  identifier: device.identifier,
                                  name: device.name,
                                  rssi: device.smoothRssi,
                                  profile: profile,
                                  config: config)
            if best == nil || candidate.score > (best?.score ?? 0) {
                best = candidate
            }
        }

        let fallback = Verdict(identifier: device.identifier,
                               name: device.name,
                               rssi: device.smoothRssi,
                               score: 0,
                               level: .unknown,
                               rules: [],
                               trend: device.trend)
        var result = best ?? fallback
        result.identifier = device.identifier
        result.name = device.name
        result.rssi = device.smoothRssi
        result.trend = device.trend
        if device.smoothRssi < config.rssiFloor {
            result.level = .weak
            result.rules = []
        }
        return result
    }

    /// 识别页列表：分数降序，同分按 RSSI 高者优先。
    static func ranking(devices: [BleDevice], profiles: [TargetProfile], config: IdentifyConfig) -> [Verdict] {
        devices.map { identify($0, profiles: profiles, config: config) }
            .sorted { left, right in
                if left.score == right.score { return left.rssi > right.rssi }
                return left.score > right.score
            }
    }
}
