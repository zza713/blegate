import Foundation
import Combine
import CoreBluetooth

/// 候选开闸指令（「一键试写」列表里的一项，可编辑）。
struct TrialCandidate: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var hex: String
    var note: String

    init(hex: String, note: String = "") {
        self.hex = hex
        self.note = note
    }

    /// 默认候选帧：都是常见的小帧写法，能不能开闸完全由闸机决定，跟真实协议无关。
    static func defaults() -> [TrialCandidate] {
        [
            TrialCandidate(hex: "01 00", note: "两字节帧 0x0100"),
            TrialCandidate(hex: "02 00", note: "两字节帧 0x0200"),
            TrialCandidate(hex: "03 00", note: "两字节帧 0x0300"),
            TrialCandidate(hex: "04 01", note: "两字节帧 0x0401"),
            TrialCandidate(hex: "01", note: "单字节 0x01"),
            TrialCandidate(hex: "00", note: "单字节 0x00"),
            TrialCandidate(hex: "A0 01", note: "常见模块命令 0xA001"),
            TrialCandidate(hex: "55 AA", note: "常见同步头帧")
        ]
    }
}

/// 试出来的那条开闸指令：服务 / 特征 UUID + 写入方式 + 指令字节。
struct TrialHit: Codable, Equatable {
    var serviceUuid: String
    var charUuid: String
    var writeType: GateWriteType
    var payloadHex: String
    var deviceName: String
    var deviceIdentifier: String
    var foundAt: Date

    var writeTypeTitle: String { writeType.title }
}

/// 向导里的一个试写目标：一条可写特征 + 它能用的写入方式。
struct TrialTarget {
    let serviceUuid: String
    let charUuid: String
    let writeType: GateWriteType
    let row: GattRow
}

/// 「一键试写向导」的执行引擎：
/// 自动挑出可写特征 → 依次试写候选字节 → 每条写完等你确认闸机动没动 → 你说「开了」就立刻停下并记住这条。
/// 只往**你自己连接上的那台设备**、`properties` 里带 write / writeWithoutResponse 的特征写候选字节；
/// 不做鉴权绕过、不做协议破解，也不碰别人的设备。
final class TrialWriteWizard: ObservableObject {

    enum Phase: Equatable {
        case idle
        case preparing
        case writing
        case awaitingFeedback
        case succeeded
        case exhausted
        case stopped
        case failed(String)

        var isRunning: Bool {
            switch self {
            case .preparing, .writing, .awaitingFeedback: return true
            default: return false
            }
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var targets: [TrialTarget] = []
    @Published private(set) var targetIndex = 0
    @Published private(set) var candidateIndex = 0
    @Published private(set) var totalSteps = 0
    @Published private(set) var hit: TrialHit?
    @Published private(set) var statusText = "点下面的大按钮开始"
    @Published private(set) var detailText = "会自动挑可写特征，挨个试候选字节。"
    @Published private(set) var appliedToCommands = false
    @Published var candidates: [TrialCandidate] = []

    let model: GateModel

    private var token = UUID()
    private var discoveryAttempts = 0

    init(model: GateModel, restorePreviousHit: Bool = true) {
        self.model = model
        let saved = model.prefs.trialCandidates()
        self.candidates = saved.isEmpty ? TrialCandidate.defaults() : saved
        // 添加 / 重新配对必须只认本轮命中，避免把另一台设备的历史结果带进来。
        if restorePreviousHit, let last = model.prefs.trialHit() {
            self.hit = last
            self.appliedToCommands = false
            self.statusText = "上次试出的开闸指令：\(last.payloadHex)"
            self.detailText = "特征 \(last.charUuid) · \(last.writeTypeTitle)"
        }
    }

    // MARK: - 派生显示

    var currentStep: Int { min(targetIndex * max(candidates.count, 1) + candidateIndex + 1, max(totalSteps, 1)) }
    var currentCandidate: TrialCandidate? {
        guard candidateIndex < candidates.count else { return nil }
        return candidates[candidateIndex]
    }
    var currentTarget: TrialTarget? {
        guard targetIndex < targets.count else { return nil }
        return targets[targetIndex]
    }
    var currentPayloadText: String { currentCandidate?.hex ?? "—" }

    // MARK: - 开始 / 停止

    func start() {
        guard model.isConnected else {
            phase = .failed("还没连上道闸")
            statusText = "先回控制页连上道闸，再回来一键试写"
            detailText = "控制页打开蓝牙扫描 → 点设备的「连接」"
            model.notify("请先在控制页连接道闸")
            return
        }
        guard !candidates.isEmpty else {
            phase = .failed("候选列表是空的")
            statusText = "候选指令列表是空的，先加几条再试"
            detailText = "点「编辑候选指令」加几条常见帧"
            return
        }

        token = UUID()
        discoveryAttempts = 0
        targetIndex = 0
        candidateIndex = 0
        hit = nil
        appliedToCommands = false
        targets = []
        phase = .preparing
        statusText = "正在找这台设备的可写特征…"
        detailText = "枚举 GATT 服务与特征（只读枚举，不改设备状态）"
        model.log.add("INFO", "一键试写：开始，候选 \(candidates.count) 条")
        prepareTargets()
    }

    /// 停止试写（用户点了停止，或连接断了）。
    func stop(reason: String = "已停止试写") {
        token = UUID()
        phase = .stopped
        statusText = reason
        detailText = "已试到第 \(currentStep) 条（共 \(max(totalSteps, 1)) 条）"
        model.log.add("INFO", "一键试写：\(reason)")
    }

    // MARK: - 特征准备

    private func prepareTargets() {
        let rows = model.gattRows.filter { $0.writable }
        if !rows.isEmpty {
            targets = rows.map { row in
                TrialTarget(serviceUuid: row.serviceUuid,
                            charUuid: row.charUuid,
                            writeType: row.properties.contains(.write) ? .withResponse : .withoutResponse,
                            row: row)
            }
            totalSteps = targets.count * candidates.count
            candidateIndex = 0
            targetIndex = 0
            model.log.add("INFO", "一键试写：找到 \(targets.count) 个可写特征，共 \(totalSteps) 步")
            writeCurrent()
            return
        }

        discoveryAttempts += 1
        if discoveryAttempts == 1 {
            model.requestDiscovery()
        }
        if discoveryAttempts > 10 {
            phase = .failed("没有可写特征")
            statusText = "这台设备没找到可写特征"
            detailText = "可能还没枚举完，或它只有只读 / 通知特征；确认连的是道闸再试一次"
            model.log.add("ERR", "一键试写：没有可写特征（write / writeWithoutResponse）")
            return
        }

        let myToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self = self, self.token == myToken, self.phase == .preparing else { return }
            self.prepareTargets()
        }
    }

    // MARK: - 逐条试写

    private func writeCurrent() {
        guard targetIndex < targets.count else {
            phase = .exhausted
            statusText = "候选都试完了，闸机没动"
            detailText = "可以改候选字节 / 换更长的帧，再点一次「一键试写」"
            model.log.add("INFO", "一键试写：全部试完，共 \(totalSteps) 步，没有命中")
            model.notify("候选都试完了，闸机没动")
            return
        }
        guard candidateIndex < candidates.count else {
            targetIndex += 1
            candidateIndex = 0
            writeCurrent()
            return
        }

        let target = targets[targetIndex]
        let candidate = candidates[candidateIndex]
        guard let data = Hex.parse(candidate.hex) else {
            model.log.add("ERR", "一键试写：跳过格式无效的候选 \(candidate.hex)")
            advance()
            writeCurrent()
            return
        }

        let myToken = token
        phase = .writing
        statusText = "正在试第 \(currentStep) / \(totalSteps) 条…"
        detailText = "\(candidate.hex) → \(target.charUuid)（\(target.writeType.title)）"

        let sent = model.writeTrial(data, to: target.row, type: target.writeType) { [weak self] ok in
            guard let self = self, self.token == myToken else { return }
            if ok {
                self.statusText = "第 \(self.currentStep) / \(self.totalSteps) 条已写进去，看闸机动没动"
                self.detailText = "\(candidate.hex) → \(target.charUuid)"
            } else {
                self.statusText = "第 \(self.currentStep) / \(self.totalSteps) 条没写进去"
                self.detailText = "这条写入失败，可以直接试下一条"
            }
            self.phase = .awaitingFeedback
        }

        if !sent {
            phase = .failed("写入请求没发出去")
            statusText = "试写发不出去"
            detailText = "检查连接是否还在，回控制页重连再来"
        }
    }

    /// 用户点「闸机开了！就这条」。
    func confirmHit() {
        guard phase == .awaitingFeedback, let target = currentTarget, let candidate = currentCandidate else { return }
        token = UUID()
        let payload = Hex.parse(candidate.hex).map { Hex.format($0) } ?? candidate.hex
        let found = TrialHit(serviceUuid: target.serviceUuid,
                             charUuid: target.charUuid,
                             writeType: target.writeType,
                             payloadHex: payload,
                             deviceName: model.connectedDisplayName ?? "未知设备",
                             deviceIdentifier: model.connectedIdentifier ?? "",
                             foundAt: Date())
        hit = found
        appliedToCommands = false
        model.prefs.saveTrialHit(found)
        phase = .succeeded
        statusText = "找到了！这条能开闸"
        detailText = "\(found.payloadHex) → \(found.charUuid)（\(found.writeTypeTitle)）"
        model.log.add("INFO", "一键试写命中：\(found.payloadHex) → \(found.charUuid)（\(found.writeTypeTitle)）")
        model.notify("找到开闸指令了")
    }

    /// 用户点「没反应，试下一条」。
    func rejectCurrent() {
        guard phase == .awaitingFeedback else { return }
        advance()
        writeCurrent()
    }

    /// 这一整条特征都不行，换下一个可写特征。
    func skipTarget() {
        guard phase == .awaitingFeedback else { return }
        guard targetIndex < targets.count else { return }
        model.log.add("INFO", "一键试写：跳过特征 \(targets[targetIndex].charUuid)")
        targetIndex += 1
        candidateIndex = 0
        writeCurrent()
    }

    private func advance() {
        candidateIndex += 1
        if candidateIndex >= candidates.count {
            candidateIndex = 0
            targetIndex += 1
        }
    }

    // MARK: - 结果落地

    /// 把命中的那条写进控制页的「打开道闸」指令（UUID + 写入方式 + 字节），之后长按即可开闸。
    func applyHitToCommands() {
        guard let hit = hit else { return }
        var list = model.prefs.commands()
        if list.isEmpty { list = CommandSpec.defaults() }
        if let index = list.firstIndex(where: { $0.id == "open" }) {
            list[index].serviceUuid = hit.serviceUuid
            list[index].charUuid = hit.charUuid
            list[index].writeType = hit.writeType
            list[index].payloadHex = hit.payloadHex
            list[index].enabled = true
        } else {
            list.append(CommandSpec(id: "open",
                                    name: "打开道闸",
                                    serviceUuid: hit.serviceUuid,
                                    charUuid: hit.charUuid,
                                    writeType: hit.writeType,
                                    payloadHex: hit.payloadHex,
                                    enabled: true))
        }
        model.saveCommands(list)
        appliedToCommands = true
        detailText = "已写进控制页「打开道闸」"
        model.notify("已设为控制页开闸指令，长按「打开道闸」即可")
    }

    // MARK: - 候选列表编辑

    func setCandidates(_ list: [TrialCandidate]) {
        candidates = list
        model.prefs.saveTrialCandidates(list)
    }

    func resetCandidatesToDefault() -> [TrialCandidate] {
        TrialCandidate.defaults()
    }
}
