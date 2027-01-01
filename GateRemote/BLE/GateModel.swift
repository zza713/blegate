import Foundation
import Combine
import CoreBluetooth

/// App 的调度中心：扫描 → 识别打分 → 连接 → 发现服务 → 写指令 → 断线重连 → 靠近自动开闸 → 日志。
/// 对应安卓 v4 里 MainActivity + BleScanner + GattClient 的职责合并实现。
/// 只操作广播里的公开字段与用户自己的设备，不做解密、破解或伪造。
final class GateModel: NSObject, ObservableObject {

    // MARK: - 对外发布状态

    @Published private(set) var centralState: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var devices: [BleDevice] = []
    @Published private(set) var gattRows: [GattRow] = []
    /// 已开启通知 / 指示的特征 UUID（界面刷新用）。
    @Published private(set) var notifying: Set<String> = []
    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var statusText = "未连接"
    /// 本地设置（白名单 / 指令 / 阈值）变化后自增，用来触发界面刷新。
    @Published private(set) var revision = 0
    @Published var toast: String?
    @Published private(set) var savedGates: [SavedGate] = []
    @Published private(set) var homeStatus = ""
    @Published private(set) var openingID: UUID?
    @Published private(set) var setupError: String?
    @Published private(set) var verifiedGate: SavedGate?
    private var configuring = false
    private var pendingGate: SavedGate?
    private var findingTimer: Timer?
    private var searchDeadline: TimeInterval = 0
    private var reconnectID = UUID()
    private var writingGate = false
    private var homeSession: Bool { configuring || openingID != nil }

    let prefs = PrefsStore()
    let log = LogBus()

    /// 长按触发秒数，与安卓 v4 一致。
    let longPressSeconds = 1.5

    // MARK: - 内部状态

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var knownPeripherals: [UUID: CBPeripheral] = [:]
    private let broadcastRssi = RssiTracker()
    private let connectedRssi = RssiTracker()

    private var scanTimer: Timer?
    private var connectTimer: Timer?
    private var pollTimer: Timer?
    private var writeTimer: Timer?
    private var toastTimer: Timer?

    private var pendingWrite: (characteristic: CBCharacteristic, completion: ((Bool) -> Void)?)?
    private var pendingServices: Set<ObjectIdentifier> = []
    private var reconnectAttempts = 0
    private var userInitiatedDisconnect = false
    private(set) var proximityPhase: ProximityPhase = .idle
    private var proximityBaseline: [String: Int] = [:]
    private var proximitySamples: [String: [Int]] = [:]
    private var proximityTimer: Timer?
    @Published private(set) var proximitySecondsRemaining = 0
    @Published private(set) var proximityResults: [ProximityResult] = []

    enum ProximityPhase { case idle, baseline, approach, complete }
    struct ProximityResult: Identifiable {
        let identifier: String
        let rise: Int
        let finalRSSI: Int
        let appearedDuringApproach: Bool
        var id: String { identifier }
    }

    private var autoCounts: [String: Int] = [:]
    private var autoSampleTimes: [String: Date] = [:]
    private var previousSmart: SmartConfig?

    private let scanDuration: TimeInterval = 30
    private let connectTimeout: TimeInterval = 20
    private let operationTimeout: TimeInterval = 12
    private let maxReconnectAttempts = 3
    private let rssiPollInterval: TimeInterval = 1.5

    override init() {
        super.init()
        savedGates = prefs.savedGates()
        central = CBCentralManager(delegate: self,
                                   queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    // MARK: - 启动

    func startup() {
        log.add("INFO", "App 启动（iOS 版），等待蓝牙就绪")
    }

    var bluetoothHint: String {
        guard let state = central?.state else { return "蓝牙尚未就绪，请稍后重试" }
        switch state {
        case .poweredOff:
            return "蓝牙未打开，请在「设置 → 蓝牙」里打开"
        case .unauthorized:
            return "蓝牙权限被拒绝，请在「设置 → 隐私与安全性 → 蓝牙」里为本 App 打开"
        case .unsupported:
            return "当前设备不支持低功耗蓝牙"
        case .resetting:
            return "蓝牙正在重置，请稍后重试"
        case .poweredOn:
            return "蓝牙已就绪"
        default:
            return "蓝牙尚未就绪，请稍后重试"
        }
    }

    /// 当前连接设备的标识（未连接时为空）。
    var connectedIdentifier: String? {
        peripheral?.identifier.uuidString
    }

    var connectedDisplayName: String? {
        guard let peripheral = peripheral else { return nil }
        return displayName(for: peripheral)
    }

    // MARK: - 首页与配对（所有回调均在主队列）

    var primaryGate: SavedGate? { savedGates.first(where: { $0.isDefault }) ?? savedGates.first }

    private func store(_ gates: [SavedGate]) {
        prefs.saveGates(gates)
        savedGates = gates
    }

    func renameGate(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !homeSession, !clean.isEmpty, let i = savedGates.firstIndex(where: { $0.id == id }) else { return }
        var gates = savedGates
        gates[i].name = clean
        store(gates)
        homeStatus = ""
    }

    func makeDefault(_ id: UUID) {
        guard !homeSession, savedGates.contains(where: { $0.id == id }) else { return }
        store(savedGates.map { gate in
            var copy = gate
            copy.isDefault = gate.id == id
            return copy
        })
    }

    func deleteGate(_ gate: SavedGate) {
        guard !homeSession, savedGates.contains(gate) else { return }
        store(savedGates.filter { $0.id != gate.id })
        if let profile = prefs.targets().first(where: { $0.identifier.uppercased() == gate.deviceIdentifier }) {
            removeTarget(profile)
        }
        homeStatus = ""
        notify("已删除道闸")
    }

    func beginSetup() {
        guard openingID == nil else { return }
        configuring = true
        setupError = nil
        verifiedGate = nil
        pendingGate = nil
        homeStatus = ""
        disconnect()
        stopScan()
        if centralState == .poweredOn { rescan() }
    }

    func endSetup() {
        cancelProximitySearch()
        guard configuring else { return }
        stopScan()
        disconnect()
        pendingGate = nil
        verifiedGate = nil
        configuring = false
    }

    func setExcluded(_ excluded: Bool, identifier: String) {
        prefs.setExcluded(excluded, identifier: identifier)
        if let index = devices.firstIndex(where: { $0.identifier == identifier }) {
            devices[index].excluded = excluded
        }
    }

    func startProximityBaseline() {
        guard centralState == .poweredOn else { notify(bluetoothHint); return }
        proximityBaseline.removeAll()
        proximitySamples.removeAll()
        proximityResults.removeAll()
        proximityPhase = .baseline
        runProximityWindow()
    }

    func startProximityApproach() {
        guard proximityPhase == .complete else { return }
        proximitySamples.removeAll()
        proximityPhase = .approach
        runProximityWindow()
    }

    func cancelProximitySearch() {
        proximityTimer?.invalidate()
        proximityTimer = nil
        if proximityPhase == .baseline || proximityPhase == .approach { proximityPhase = .idle }
        proximitySecondsRemaining = 0
        if configuring && centralState == .poweredOn && !isScanning { rescan() }
    }

    private func runProximityWindow() {
        rescan()
        proximitySecondsRemaining = 10
        proximityTimer?.invalidate()
        proximityTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            self.proximitySecondsRemaining -= 1
            if self.proximitySecondsRemaining <= 0 {
                timer.invalidate()
                self.stopScan()
                if self.proximityPhase == .baseline {
                    self.proximityBaseline = self.proximitySamples.mapValues { values in
                        values.sorted()[values.count / 2]
                    }
                    self.proximityPhase = .complete
                } else if self.proximityPhase == .approach {
                    self.proximityResults = self.proximitySamples.map { identifier, values in
                        let final = values.sorted()[values.count / 2]
                        let old = self.proximityBaseline[identifier]
                        return ProximityResult(identifier: identifier, rise: old.map { final - $0 } ?? 0,
                                               finalRSSI: final, appearedDuringApproach: old == nil)
                    }.sorted {
                        let left = $0.rise * 2 + $0.finalRSSI
                        let right = $1.rise * 2 + $1.finalRSSI
                        return left == right ? $0.identifier < $1.identifier : left > right
                    }
                    self.proximityPhase = .complete
                }
            }
        }
    }

    /// 连接用户选中的设备，随后由添加向导自动试写所有可写特征。
    /// 手动指令编辑仍可作为备用入口，不能成为自动试写的前置条件。
    func verify(_ device: BleDevice, replacing previous: SavedGate?) {
        guard configuring, pendingGate == nil else { return }
        stopScan()
        guard centralState == .poweredOn else { setupError = bluetoothHint; return }
        guard let uuid = UUID(uuidString: device.identifier), knownPeripherals[uuid] != nil,
              device.features.connectable != false else { setupError = "设备不可连接，请靠近后重新搜索。"; return }
        guard previous == nil || previous?.deviceIdentifier == device.identifier else {
            setupError = "重新配对时请选原来的道闸。"; return
        }
        let existing = previous ?? savedGates.first(where: { $0.deviceIdentifier == device.identifier })
        pendingGate = SavedGate(id: existing?.id ?? UUID(), name: existing?.name ?? device.displayName,
                                deviceIdentifier: device.identifier, deviceName: device.name ?? "",
                                serviceUuid: existing?.serviceUuid ?? "",
                                charUuid: existing?.charUuid ?? "",
                                writeType: existing?.writeType ?? .withResponse,
                                payloadHex: existing?.payloadHex ?? "",
                                createdAt: existing?.createdAt ?? Date(), lastUsedAt: existing?.lastUsedAt,
                                isDefault: existing?.isDefault ?? false)
        setupError = nil
        connect(device)
    }

    /// 只接受本次自动试写、且确实来自当前连接设备的命中结果。
    /// UUID、写入方式和字节全部来自 TrialHit；设备身份和名称来自当前选中的设备。
    func acceptTrialHit(_ hit: TrialHit, for device: BleDevice) -> Bool {
        guard configuring,
              let pending = pendingGate,
              pending.deviceIdentifier.caseInsensitiveCompare(device.identifier) == .orderedSame,
              isConnected,
              connectedIdentifier?.caseInsensitiveCompare(device.identifier) == .orderedSame,
              hit.deviceIdentifier.caseInsensitiveCompare(device.identifier) == .orderedSame,
              Hex.isValid(hit.payloadHex),
              gattRows.contains(where: {
                  $0.writable && $0.serviceUuid.caseInsensitiveCompare(hit.serviceUuid) == .orderedSame
                      && $0.charUuid.caseInsensitiveCompare(hit.charUuid) == .orderedSame
              }) else { return false }

        let currentName = device.name ?? device.displayName
        verifiedGate = SavedGate(id: pending.id,
                                 name: pending.name,
                                 deviceIdentifier: device.identifier.uppercased(),
                                 deviceName: currentName,
                                 serviceUuid: hit.serviceUuid,
                                 charUuid: hit.charUuid,
                                 writeType: hit.writeType,
                                 payloadHex: hit.payloadHex,
                                 createdAt: pending.createdAt,
                                 lastUsedAt: pending.lastUsedAt,
                                 isDefault: pending.isDefault)
        pendingGate = nil
        setupError = nil
        log.add("INFO", "添加向导自动试写命中：\(hit.payloadHex) → \(hit.charUuid)", device: device.identifier)
        return true
    }

    func saveVerified(_ device: BleDevice, name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard configuring, var gate = verifiedGate, gate.deviceIdentifier.caseInsensitiveCompare(device.identifier) == .orderedSame, !clean.isEmpty else { return false }
        gate.name = clean
        store([gate] + savedGates.filter { $0.id != gate.id })
        markTarget(device, preferredCharacteristic: gate.charUuid)
        notify("已保存「\(clean)」")
        return true
    }

    /// 只由首页的二次确认发起。只接受本轮新广播，超时后清除意图。
    func openGate(_ gate: SavedGate) {
        guard !homeSession, savedGates.contains(gate) else { return }
        guard centralState == .poweredOn else { homeStatus = bluetoothHint; notify(homeStatus); return }
        guard pendingWrite == nil else { homeStatus = "有指令正在发送，请稍后再试"; notify(homeStatus); return }
        openingID = gate.id
        pendingGate = gate
        homeStatus = "\(gate.name) · 正在找闸…"
        if isConnected, connectedIdentifier == gate.deviceIdentifier {
            stopScan()
            checkGateConfiguration()
            return
        }
        disconnect()
        rescan()
        searchDeadline = ProcessInfo.processInfo.systemUptime + 15
        findingTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            self?.endOperation("没找到这台闸，靠近一点再试")
        }
    }

    func cancelOpening() {
        guard openingID != nil else { return }
        endOperation(writingGate ? "已提交指令，结果未知，请查看闸杆" : "已取消开闸")
    }

    private func endOperation(_ message: String, sent: Bool = false) {
        guard let gate = pendingGate else { return }
        findingTimer?.invalidate()
        findingTimer = nil
        pendingGate = nil
        writingGate = false
        stopScan()
        disconnect()
        if configuring {
            setupError = message
            return
        }
        openingID = nil
        if sent {
            var updated = gate
            updated.lastUsedAt = Date()
            store([updated] + savedGates.filter { $0.id != updated.id })
        }
        homeStatus = "\(gate.name) · \(message)"
        notify(message)
    }

    private func checkGateConfiguration() {
        guard let gate = pendingGate, !writingGate else { return }
        let required: CBCharacteristicProperties = gate.writeType == .withResponse ? .write : .writeWithoutResponse
        guard let target = peripheral, target.state == .connected, isConnected,
              target.identifier.uuidString == gate.deviceIdentifier,
              let data = Hex.parse(gate.payloadHex) else { endOperation("连接或配置无效，请重新配对"); return }
        // 系统可能将标准蓝牙长标识缩成 16 位或 32 位，统一展开后再严格匹配。
        func canonical(_ value: String) -> String {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if (text.count == 4 || text.count == 8) && text.allSatisfy({ $0.isHexDigit }) {
                return (text.count == 4 ? "0000" : "") + text + "-0000-1000-8000-00805F9B34FB"
            }
            return text
        }
        let matches = (target.services ?? []).filter { canonical($0.uuid.uuidString) == canonical(gate.serviceUuid) }
            .flatMap { $0.characteristics ?? [] }.filter { canonical($0.uuid.uuidString) == canonical(gate.charUuid) }
        guard matches.count == 1, let characteristic = matches.first, characteristic.properties.contains(required),
              writableRows.contains(where: { $0.characteristic === characteristic }),
              data.count <= target.maximumWriteValueLength(for: gate.writeType == .withResponse ? .withResponse : .withoutResponse) else {
            endOperation("配置与设备不匹配，请核对厂家提供的开闸指令。")
            return
        }
        if configuring {
            pendingGate = nil
            var checked = gate
            checked.serviceUuid = writableRows.first(where: { $0.characteristic === characteristic })?.serviceUuid ?? gate.serviceUuid
            checked.charUuid = characteristic.uuid.uuidString
            verifiedGate = checked
            disconnect()
            return
        }
        guard openingID == gate.id, pendingWrite == nil,
              gate.writeType == .withResponse || target.canSendWriteWithoutResponse else {
            endOperation("设备正忙，稍后再试"); return
        }
        writingGate = true
        homeStatus = "\(gate.name) · 正在发送…"
        write(data, to: characteristic, type: gate.writeType) { [weak self] ok in
            self?.endOperation(ok ? "已发送，请查看闸杆" : "发送未确认，请查看闸杆", sent: ok)
        }
    }

    // MARK: - 扫描

    func startScan(clearExisting: Bool = false) {
        guard let central = central, central.state == .poweredOn else {
            log.add("ERR", "扫描不可用：\(bluetoothHint)")
            notify(bluetoothHint)
            return
        }
        guard !isScanning else { return }

        if clearExisting {
            devices.removeAll()
            knownPeripherals.removeAll()
            broadcastRssi.reset()
        }

        isScanning = true
        log.add("INFO", "开始扫描附近 BLE 设备（无名称过滤，允许重复上报）")
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])

        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: scanDuration, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.log.add("INFO", "扫描已满 \(Int(self.scanDuration)) 秒，自动停止")
            self.stopScan()
        }
    }

    func stopScan() {
        scanTimer?.invalidate()
        scanTimer = nil
        guard isScanning else { return }
        central?.stopScan()
        isScanning = false
        log.add("INFO", "停止扫描")
    }

    /// 「重新搜索」：清空旧结果再扫，避免列表里残留过期设备。
    func rescan() {
        stopScan()
        startScan(clearExisting: true)
    }

    // MARK: - 连接 / 断开

    func connect(_ device: BleDevice) {
        guard let central = central else { return }
        guard let uuid = UUID(uuidString: device.identifier),
              let target = knownPeripherals[uuid] else {
            log.add("ERR", "设备不在当前扫描结果里，请重新搜索后再连接", device: device.identifier)
            notify("设备已过期，请先重新搜索")
            return
        }

        stopScan()
        disconnect(silent: true)
        userInitiatedDisconnect = false
        reconnectAttempts = 0

        peripheral = target
        target.delegate = self
        isConnecting = true
        statusText = "正在连接：\(device.displayName)"
        log.add("INFO", "发起连接", device: device.identifier)
        central.connect(target, options: nil)
        startConnectTimeout(for: target)
    }

    func disconnect(silent: Bool = false) {
        reconnectID = UUID()
        connectTimer?.invalidate()
        connectTimer = nil
        writeTimer?.invalidate()
        writeTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil

        if !silent { userInitiatedDisconnect = true }

        let current = peripheral
        peripheral = nil
        pendingServices.removeAll()
        pendingWrite = nil

        if let current = current {
            current.delegate = nil
            central?.cancelPeripheralConnection(current)
        }

        resetConnectionState()
        if !silent {
            log.add("INFO", "已断开连接")
        }
    }

    private func resetConnectionState() {
        gattRows.removeAll()
        notifying.removeAll()
        isConnected = false
        isConnecting = false
        autoCounts.removeAll()
        autoSampleTimes.removeAll()
        statusText = "未连接"
    }

    private func startConnectTimeout(for target: CBPeripheral) {
        connectTimer?.invalidate()
        connectTimer = Timer.scheduledTimer(withTimeInterval: connectTimeout, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.log.add("ERR", "连接或服务发现超时，断开", device: target.identifier.uuidString)
            if self.pendingGate != nil { self.endOperation("连接超时，请靠近后重试"); return }
            self.notify("连接超时，已断开")
            self.disconnect()
        }
    }

    /// 非用户主动断开时，有限次自动重连（最多 3 次，每次间隔 2 秒）。
    private func scheduleReconnect(for uuid: UUID) {
        guard !userInitiatedDisconnect else { return }
        guard reconnectAttempts < maxReconnectAttempts else {
            log.add("ERR", "自动重连已达上限（\(maxReconnectAttempts) 次），请手动连接", device: uuid.uuidString)
            notify("连接已断开，自动重连失败")
            isConnecting = false
            statusText = "未连接"
            return
        }
        guard let target = knownPeripherals[uuid] else {
            isConnecting = false
            statusText = "未连接"
            return
        }

        reconnectAttempts += 1
        let attempt = reconnectAttempts
        isConnecting = true
        statusText = "重连中（第 \(attempt)/\(maxReconnectAttempts) 次）"
        log.add("INFO", "2 秒后尝试第 \(attempt)/\(maxReconnectAttempts) 次自动重连", device: uuid.uuidString)

        let request = reconnectID
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, self.reconnectID == request, !self.homeSession,
                  !self.userInitiatedDisconnect, let central = self.central else { return }
            self.peripheral = target
            target.delegate = self
            central.connect(target, options: nil)
            self.startConnectTimeout(for: target)
        }
    }

    // MARK: - 指令发送

    /// 发送内置指令（id 见 CommandSpec.defaults：open / close / trigger / autoOpen）。
    @discardableResult
    func sendCommand(_ commandId: String, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard isConnected, let peripheral = peripheral else {
            notify("请先连接设备")
            return false
        }
        guard let command = prefs.commands().first(where: { $0.id == commandId }) else {
            log.add("ERR", "找不到指令：\(commandId)")
            return false
        }
        guard command.enabled else {
            log.add("ERR", "指令已停用：\(command.name)")
            notify("该指令已停用，可在「指令编辑」里打开")
            return false
        }
        guard let data = Hex.parse(command.payloadHex) else {
            log.add("ERR", "指令字节格式无效：\(command.name) → \(command.payloadHex)")
            notify("指令字节格式无效，请检查")
            return false
        }
        guard let characteristic = findCharacteristic(service: command.serviceUuid, characteristic: command.charUuid) else {
            log.add("ERR", "未找到特征 \(command.charUuid)，请在「指令编辑」里按自家道闸改 UUID（或先用调试页枚举）")
            notify("未找到目标特征，请检查 UUID")
            return false
        }

        log.add("TX", "\(command.name) \(Hex.format(data))", device: peripheral.identifier.uuidString)
        write(data, to: characteristic, type: command.writeType, completion: completion)
        return true
    }

    /// 调试页的手动十六进制发送：默认发到第一个可写特征。
    @discardableResult
    func sendManual(hex: String, writeType: GateWriteType = .withResponse) -> Bool {
        guard isConnected, let peripheral = peripheral else {
            notify("请先连接设备")
            return false
        }
        guard let data = Hex.parse(hex) else {
            log.add("ERR", "手动指令十六进制格式无效：\(hex)")
            notify("十六进制格式无效")
            return false
        }
        guard let row = gattRows.first(where: { $0.writable }) ?? gattRows.first else {
            log.add("ERR", "还没枚举到任何特征，无法发送")
            notify("请先连接设备并枚举服务")
            return false
        }

        log.add("TX", "手动调试 \(Hex.format(data)) → \(row.charUuid)", device: peripheral.identifier.uuidString)
        write(data, to: row.characteristic, type: writeType, completion: nil)
        return true
    }

    // MARK: - 一键试写向导用的接口

    /// 当前可写特征（properties 里带 write 或 writeWithoutResponse）。
    var writableRows: [GattRow] {
        gattRows.filter { $0.writable }
    }

    /// 向导用：如果还没枚举到特征，主动触发一次服务发现（已枚举过就不重复请求）。
    func requestDiscovery() {
        guard isConnected, let peripheral = peripheral, gattRows.isEmpty else { return }
        log.add("INFO", "重新枚举服务与特征（试写向导请求）", device: peripheral.identifier.uuidString)
        peripheral.discoverServices(nil)
    }

    /// 向导用：把候选字节写到指定特征上（含能力校验与超时兜底），复用统一的写入机制。
    @discardableResult
    func writeTrial(_ data: Data, to row: GattRow, type: GateWriteType, completion: ((Bool) -> Void)? = nil) -> Bool {
        guard isConnected, let peripheral = peripheral else {
            notify("请先连接设备")
            completion?(false)
            return false
        }
        guard row.writable else {
            log.add("ERR", "特征不可写：\(row.charUuid)")
            notify("该特征不支持写入")
            completion?(false)
            return false
        }

        log.add("TX", "试写 \(Hex.format(data)) → \(row.charUuid)", device: peripheral.identifier.uuidString)
        write(data, to: row.characteristic, type: type, completion: completion)
        return true
    }

    private func findCharacteristic(service: String, characteristic: String) -> CBCharacteristic? {
        let serviceKey = service.uppercased()
        let charKey = characteristic.uppercased()
        if let exact = gattRows.first(where: { $0.serviceUuid.uppercased() == serviceKey && $0.charUuid.uppercased() == charKey }) {
            return exact.characteristic
        }
        // 只有一个服务时，允许只按特征 UUID 命中
        if let loose = gattRows.first(where: { $0.charUuid.uppercased() == charKey }) {
            return loose.characteristic
        }
        return nil
    }

    private func write(_ data: Data, to characteristic: CBCharacteristic, type: GateWriteType, completion: ((Bool) -> Void)?) {
        guard let peripheral = peripheral else {
            completion?(false)
            return
        }

        let needsResponse = type == .withResponse
        let required: CBCharacteristicProperties = needsResponse ? .write : .writeWithoutResponse
        guard characteristic.properties.contains(required) else {
            log.add("ERR", "特征 \(characteristic.uuid.uuidString.uppercased()) 不支持\(needsResponse ? "有响应写入" : "无响应写入")，可在「指令编辑」里切换写入方式")
            notify("该特征不支持这种写入方式")
            completion?(false)
            return
        }

        peripheral.writeValue(data, for: characteristic, type: needsResponse ? .withResponse : .withoutResponse)

        if !needsResponse {
            // 无响应写入没有回调，按已提交处理
            pendingWrite = nil
            completion?(true)
            return
        }

        pendingWrite = (characteristic, completion)
        writeTimer?.invalidate()
        writeTimer = Timer.scheduledTimer(withTimeInterval: operationTimeout, repeats: false) { [weak self] _ in
            guard let self = self, let pending = self.pendingWrite else { return }
            self.log.add("ERR", "写入超时（\(pending.characteristic.uuid.uuidString.uppercased())），未收到设备响应")
            self.notify("写入超时，未收到设备响应")
            self.pendingWrite = nil
            pending.completion?(false)
        }
    }

    // MARK: - 读取 / 通知

    @discardableResult
    func read(_ row: GattRow) -> Bool {
        guard isConnected, let peripheral = peripheral else {
            notify("请先连接设备")
            return false
        }
        guard row.properties.contains(.read) else {
            log.add("ERR", "特征不支持读取：\(row.charUuid)")
            notify("该特征不支持读取")
            return false
        }
        peripheral.readValue(for: row.characteristic)
        log.add("INFO", "读取 \(row.charUuid)", device: peripheral.identifier.uuidString)
        return true
    }

    @discardableResult
    func setNotify(_ row: GattRow, enabled: Bool) -> Bool {
        guard isConnected, let peripheral = peripheral else {
            notify("请先连接设备")
            return false
        }
        guard row.properties.contains(.notify) || row.properties.contains(.indicate) else {
            log.add("ERR", "特征不支持通知 / 指示：\(row.charUuid)")
            notify("该特征不支持通知 / 指示")
            return false
        }
        peripheral.setNotifyValue(enabled, for: row.characteristic)
        return true
    }

    // MARK: - 设置变更

    func saveCommands(_ list: [CommandSpec]) {
        prefs.saveCommands(list)
        log.add("INFO", "指令表已保存（\(list.count) 条），字节与 UUID 由用户自填")
        revision += 1
    }

    func applySmart(_ config: SmartConfig) {
        prefs.saveSmart(config)
        // 参数变了就重置采样计数，不沿用旧参数攒下的次数
        previousSmart = nil
        autoCounts.removeAll()
        autoSampleTimes.removeAll()
        log.add("INFO", "自动开闸参数更新：\(config.enabled ? "开启" : "关闭")，阈值 \(config.threshold) dBm，连续 \(config.consecutive) 次，冷却 \(config.cooldownSeconds) 秒，\(config.autoConnect ? "允许自动连接" : "不自动连接")")
        revision += 1
    }

    func applyIdentifyConfig(_ config: IdentifyConfig) {
        prefs.saveIdentifyConfig(config)
        reidentifyAll()
        log.add("INFO", "识别阈值更新：目标 \(config.scoreTarget) 分，疑似 \(config.scoreCandidate) 分，RSSI 下限 \(config.rssiFloor) dBm")
        revision += 1
    }

    func saveRemark(_ value: String, for identifier: String) {
        prefs.saveRemark(value, for: identifier)
        if let index = devices.firstIndex(where: { $0.identifier == identifier }) {
            devices[index].remark = prefs.remark(for: identifier)
        }
        revision += 1
    }

    func markTarget(_ device: BleDevice, preferredCharacteristic: String? = nil) {
        var profile = TargetProfile.from(device: device)
        if let preferredCharacteristic = preferredCharacteristic, !preferredCharacteristic.isEmpty {
            profile.preferredCharacteristicUuid = preferredCharacteristic
        }
        prefs.upsert(profile: profile)
        reidentifyAll()
        log.add("INFO", "加入白名单：\(device.displayName)", device: device.identifier)
        notify("已加入白名单")
        revision += 1
    }

    func removeTarget(_ profile: TargetProfile) {
        prefs.removeTarget(identifier: profile.identifier)
        reidentifyAll()
        log.add("INFO", "从白名单移除：\(profile.identifier)")
        revision += 1
    }

    func notify(_ text: String) {
        toast = text
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            self?.toast = nil
        }
    }

    // MARK: - 识别打分

    private func reidentifyAll() {
        let profiles = prefs.targets()
        let config = prefs.identifyConfig()
        for index in devices.indices {
            let verdict = SignalIdentifier.identify(devices[index], profiles: profiles, config: config)
            devices[index].score = verdict.score
            devices[index].reasons = verdict.matchedReasons
            devices[index].verdict = verdictLevel(verdict)
        }
    }

    private func identify(_ device: inout BleDevice) {
        let verdict = SignalIdentifier.identify(device, profiles: prefs.targets(), config: prefs.identifyConfig())
        let previousVerdict = device.verdict
        let previousScore = device.score

        device.score = verdict.score
        device.reasons = verdict.matchedReasons
        device.verdict = verdictLevel(verdict)

        if previousVerdict != device.verdict || previousScore != device.score {
            let detail = device.reasons.isEmpty ? "无命中项" : device.reasons.joined(separator: "，")
            log.add("INFO", "识别：\(device.verdict.rawValue) · \(device.score) 分 · \(detail)", device: device.identifier)
        }
    }

    private func verdictLevel(_ verdict: Verdict) -> DeviceVerdict {
        switch verdict.level {
        case .target: return .target
        case .candidate: return .candidate
        case .unknown, .weak: return .unknown
        }
    }

    // MARK: - 靠近自动开闸

    private func checkSmart(_ device: BleDevice) {
        guard !homeSession else { return }
        let config = prefs.smart()
        if previousSmart != config {
            previousSmart = config
            autoCounts.removeAll()
            autoSampleTimes.removeAll()
        }

        guard config.enabled, !prefs.targets().isEmpty, device.verdict == .target else {
            autoCounts.removeValue(forKey: device.identifier)
            return
        }

        let now = Date()
        let previousSample = autoSampleTimes[device.identifier]
        autoSampleTimes[device.identifier] = now

        if let previousSample = previousSample {
            if now.timeIntervalSince(previousSample) < 0.5 { return }
            if now.timeIntervalSince(previousSample) > 5 { autoCounts[device.identifier] = 0 }
        } else {
            autoCounts[device.identifier] = 0
        }

        let count = device.smoothRssi >= config.threshold ? (autoCounts[device.identifier] ?? 0) + 1 : 0
        autoCounts[device.identifier] = count
        guard count >= config.consecutive else { return }

        if let last = prefs.lastAutoAttempt, now.timeIntervalSince(last) < Double(config.cooldownSeconds) {
            return
        }
        if isConnecting { return }

        if !isConnected {
            if config.autoConnect {
                log.add("INFO", "目标靠近，先自动连接再重新采样", device: device.identifier)
                autoCounts.removeAll()
                autoSampleTimes.removeAll()
                connect(device)
            }
            return
        }

        guard let connectedIdentifier = peripheral?.identifier.uuidString,
              connectedIdentifier.caseInsensitiveCompare(device.identifier) == .orderedSame else {
            return
        }

        autoCounts[device.identifier] = 0
        log.add("INFO", "自动触发条件满足：RSSI 平滑 \(device.smoothRssi)，连续 \(count) 次", device: device.identifier)
        prefs.lastAutoAttempt = now
        sendCommand("autoOpen") { [weak self] ok in
            self?.notify(ok ? "目标靠近，已写入开闸指令" : "自动开闸写入失败，已进入冷却")
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension GateModel: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        centralState = central.state
        if central.state != .poweredOn, pendingGate != nil { endOperation(bluetoothHint) }
        if central.state == .poweredOn, configuring, pendingGate == nil, verifiedGate == nil, setupError == nil { rescan() }
        switch central.state {
        case .poweredOn:
            log.add("INFO", "蓝牙已就绪")
        case .poweredOff:
            log.add("ERR", "蓝牙未打开")
            stopScan()
        case .unauthorized:
            log.add("ERR", "蓝牙权限被拒绝")
            stopScan()
        case .unsupported:
            log.add("ERR", "当前设备不支持低功耗蓝牙")
            stopScan()
        case .resetting:
            log.add("INFO", "蓝牙正在重置")
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        guard isScanning else { return }
        handleDiscovery(peripheral, advertisementData: advertisementData, rssi: RSSI.intValue)
        if findingTimer != nil, let gate = pendingGate, peripheral.identifier.uuidString == gate.deviceIdentifier,
           let device = devices.first(where: { $0.identifier == gate.deviceIdentifier }) {
            guard ProcessInfo.processInfo.systemUptime < searchDeadline else {
                endOperation("没找到这台闸，靠近一点再试")
                return
            }
            findingTimer?.invalidate()
            findingTimer = nil
            homeStatus = "\(gate.name) · 正在连接…"
            connect(device)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        if let gate = pendingGate {
            if !configuring { homeStatus = "\(gate.name) · 正在核对设备…" }
        } else {
            connectTimer?.invalidate()
            connectTimer = nil
        }
        reconnectAttempts = 0
        isConnecting = false
        statusText = "已连接，正在发现服务…"
        log.add("INFO", "已连接，开始发现服务", device: peripheral.identifier.uuidString)
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if pendingGate != nil { endOperation("连接失败，请靠近后重试"); return }
        connectTimer?.invalidate()
        connectTimer = nil
        isConnecting = false
        let reason = error?.localizedDescription ?? "未知原因"
        log.add("ERR", "连接失败：\(reason)", device: peripheral.identifier.uuidString)
        self.peripheral = nil
        rescanAfterFailureIfNeeded()
        scheduleReconnect(for: peripheral.identifier)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if pendingGate != nil { endOperation(writingGate ? "连接断开，结果未知，请查看闸杆" : "连接断开，请靠近后重试"); return }
        connectTimer?.invalidate()
        connectTimer = nil
        pollTimer?.invalidate()
        pollTimer = nil

        let identifier = peripheral.identifier.uuidString
        if let error = error {
            log.add("ERR", "连接断开：\(error.localizedDescription)", device: identifier)
        } else {
            log.add("INFO", "连接断开", device: identifier)
        }

        self.peripheral = nil
        pendingServices.removeAll()
        pendingWrite = nil
        resetConnectionState()
        scheduleReconnect(for: peripheral.identifier)
    }

    /// 连接失败后重新扫描，保证重连时设备引用仍在（iOS 需要 CBPeripheral 实例）。
    private func rescanAfterFailureIfNeeded() {
        guard let central = central, central.state == .poweredOn, !isScanning else { return }
        if knownPeripherals.isEmpty {
            startScan(clearExisting: false)
        }
    }
}

// MARK: - CBPeripheralDelegate

extension GateModel: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        if pendingGate != nil, error != nil { endOperation("无法读取设备信息，请重试"); return }
        let identifier = peripheral.identifier.uuidString
        if let error = error {
            log.add("ERR", "服务发现失败：\(error.localizedDescription)", device: identifier)
            disconnect()
            return
        }

        let services = peripheral.services ?? []
        pendingServices = Set(services.map { ObjectIdentifier($0) })
        notifying.removeAll()
        gattRows.removeAll()

        if services.isEmpty {
            log.add("INFO", "该设备没有暴露任何 GATT 服务", device: identifier)
            finishDiscovery()
            return
        }

        for service in services {
            let type = service.isPrimary ? "主服务" : "次级服务"
            log.add("INFO", "服务 \(service.uuid.uuidString.uppercased())（\(type)）", device: identifier)
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, pendingServices.remove(ObjectIdentifier(service)) != nil else { return }
        if pendingGate != nil, error != nil { endOperation("读取设备能力失败，请重试"); return }
        let identifier = peripheral.identifier.uuidString

        if let error = error {
            log.add("ERR", "特征发现失败（\(service.uuid.uuidString.uppercased())）：\(error.localizedDescription)", device: identifier)
        }

        for characteristic in service.characteristics ?? [] {
            let row = GattRow(serviceUuid: service.uuid.uuidString.uppercased(),
                              charUuid: characteristic.uuid.uuidString.uppercased(),
                              properties: characteristic.properties,
                              characteristic: characteristic)
            upsertRow(row)
            log.add("INFO", "特征 \(row.charUuid) · \(row.propertyText) · 能力 \(row.capabilities)", device: identifier)
        }

        if pendingServices.isEmpty {
            finishDiscovery()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, pendingWrite?.characteristic === characteristic else { return }
        let identifier = peripheral.identifier.uuidString
        let charUuid = characteristic.uuid.uuidString.uppercased()
        if let error = error {
            log.add("ERR", "写入失败（\(charUuid)）：\(error.localizedDescription)", device: identifier)
        } else {
            log.add("INFO", "写入完成（\(charUuid)）", device: identifier)
        }

        writeTimer?.invalidate()
        writeTimer = nil
        let pending = pendingWrite
        pendingWrite = nil
        pending?.completion?(error == nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let identifier = peripheral.identifier.uuidString
        let charUuid = characteristic.uuid.uuidString.uppercased()
        if let error = error {
            log.add("ERR", "读取 \(charUuid) 失败：\(error.localizedDescription)", device: identifier)
            return
        }
        let data = characteristic.value ?? Data()
        log.add("RX", "\(Hex.format(data))（来自 \(charUuid)）", device: identifier)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let identifier = peripheral.identifier.uuidString
        let charUuid = characteristic.uuid.uuidString.uppercased()

        if let error = error {
            log.add("ERR", "\(characteristic.isNotifying ? "开启通知" : "关闭通知")失败（\(charUuid)）：\(error.localizedDescription)", device: identifier)
            return
        }

        if characteristic.isNotifying {
            notifying.insert(charUuid)
        } else {
            notifying.remove(charUuid)
        }
        log.add("INFO", "\(characteristic.isNotifying ? "已开启通知" : "已关闭通知")：\(charUuid)", device: identifier)
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard self.peripheral === peripheral else { return }
        let identifier = peripheral.identifier.uuidString
        if let error = error {
            log.add("ERR", "读取 RSSI 失败：\(error.localizedDescription)", device: identifier)
            return
        }

        let value = RSSI.intValue
        let smooth = connectedRssi.update(identifier, value)

        guard let index = devices.firstIndex(where: { $0.identifier == identifier }) else { return }
        var device = devices[index]
        device.rssi = value
        device.smoothRssi = smooth.smooth
        device.trend = smooth.trend
        device.lastSeen = Date()
        identify(&device)
        devices[index] = device
        log.add("INFO", "连接 RSSI \(value) dBm，平滑 \(smooth.smooth) \(smooth.trend)", device: identifier)
        checkSmart(device)
    }
}

// MARK: - 广播解析与内部工具

private extension GateModel {

    func handleDiscovery(_ peripheral: CBPeripheral, advertisementData: [String: Any], rssi: Int) {
        let identifier = peripheral.identifier.uuidString
        knownPeripherals[peripheral.identifier] = peripheral

        var features = BroadcastFeatures()
        features.identifier = identifier
        features.name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name

        if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
            features.serviceUuids = Set(uuids.map { $0.uuidString.uppercased() })
        }
        if let overflow = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] {
            features.serviceUuids.formUnion(overflow.map { $0.uuidString.uppercased() })
        }
        if let solicited = advertisementData[CBAdvertisementDataSolicitedServiceUUIDsKey] as? [CBUUID] {
            features.serviceUuids.formUnion(solicited.map { $0.uuidString.uppercased() })
        }

        if let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
            features.manufacturerData = data
            features.manufacturerDataHex = Hex.compact(data)
            if data.count >= 2 {
                let low = Int(data[data.startIndex])
                let high = Int(data[data.index(after: data.startIndex)])
                features.manufacturerId = low | (high << 8)
            }
        }

        if let txPower = advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber {
            features.txPower = txPower.intValue
        }
        if let connectable = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber {
            features.connectable = connectable.boolValue
        }
        if let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            var map: [String: String] = [:]
            for (key, value) in serviceData {
                map[key.uuidString.uppercased()] = Hex.compact(value)
            }
            features.serviceData = map
        }

        features.rssi = rssi
        // iOS 不暴露原始广播 PDU，这里用厂商数据近似替代（说明文档里有交代）
        features.rawHex = features.manufacturerDataHex

        let smooth = broadcastRssi.update(identifier, rssi)

        var device = devices.first(where: { $0.identifier == identifier }) ?? BleDevice(identifier: identifier)
        device.name = features.name ?? device.name
        device.excluded = prefs.excludedDevices().contains(identifier)
        device.features = features
        device.rssi = rssi
        device.smoothRssi = smooth.smooth
        device.trend = smooth.trend
        device.lastSeen = Date()
        device.remark = prefs.remark(for: identifier)
        identify(&device)
        upsert(device)
        if proximityPhase == .baseline || proximityPhase == .approach {
            proximitySamples[identifier, default: []].append(device.smoothRssi)
        }

        log.add("INFO", "扫描 \(device.displayName)（\(device.identifierShort)）RSSI \(rssi) dBm，平滑 \(smooth.smooth) \(smooth.trend)")
        checkSmart(device)
    }

    func upsert(_ device: BleDevice) {
        if let index = devices.firstIndex(where: { $0.identifier == device.identifier }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
    }

    func upsertRow(_ row: GattRow) {
        if let index = gattRows.firstIndex(where: { $0.id == row.id }) {
            gattRows[index] = row
        } else {
            gattRows.append(row)
        }
    }

    func finishDiscovery() {
        guard let peripheral = peripheral else { return }
        connectTimer?.invalidate()
        connectTimer = nil
        isConnected = true
        isConnecting = false
        statusText = "已连接：\(displayName(for: peripheral))"
        log.add("INFO", "服务发现完成，共 \(gattRows.count) 个特征", device: peripheral.identifier.uuidString)
        if pendingGate != nil {
            if configuring { startRssiPolling() } else { checkGateConfiguration() }
        } else { startRssiPolling() }
    }

    func startRssiPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: rssiPollInterval, repeats: true) { [weak self] _ in
            guard let self = self, let peripheral = self.peripheral, self.isConnected else { return }
            peripheral.readRSSI()
        }
    }

    func displayName(for peripheral: CBPeripheral) -> String {
        if let index = devices.firstIndex(where: { $0.identifier == peripheral.identifier.uuidString }) {
            return devices[index].displayName
        }
        return peripheral.name ?? peripheral.identifier.uuidString
    }
}
