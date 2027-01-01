import SwiftUI
import CoreBluetooth

// MARK: - 常用道闸

struct HomeView: View {
    @ObservedObject var model: GateModel
    @ObservedObject var chat: AiChatModel
    let showTool: (GateTool) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var settings = false
    @State private var adding = false
    @State private var replacement: SavedGate?
    @State private var nextTool: GateTool?
    @State private var confirmation: SavedGate?
    @State private var editing: SavedGate?
    @State private var deletion: SavedGate?
    @State private var newName = ""

    var body: some View {
        Group {
            if let gate = model.primaryGate {
                List {
                    Section {
                        Button { confirmation = gate } label: {
                            VStack(spacing: 10) {
                                Text(gate.isDefault ? "默认道闸" : "最近添加或使用").font(.caption)
                                Text(gate.name).font(.title2.bold())
                                Label("一键开闸", systemImage: "lock.open.fill").font(.largeTitle.bold())
                                Text("轻点后需再次确认").font(.footnote)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 24)
                            .foregroundColor(.white)
                            .background(LinearGradient(colors: [Color(red: 0.04, green: 0.37, blue: 0.46),
                                                                Color(red: 0.06, green: 0.24, blue: 0.43)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("长按道闸卡片可以设为默认、改名或重新配对。")
                    }
                    ForEach(model.savedGates) { item in
                        Section { card(item) }
                    }
                }
                .listStyle(.insetGrouped)
                .disabled(model.openingID != nil)
            } else {
                VStack(spacing: 24) {
                    Image(systemName: "door.garage.closed").font(.system(size: 62)).foregroundColor(.teal)
                    Text("还没有配道闸，点下面添加，站在闸机旁边配一次就行")
                        .font(.title3.weight(.medium)).multilineTextAlignment(.center)
                }.padding(36).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                if !model.homeStatus.isEmpty && !model.savedGates.isEmpty {
                    HStack {
                        if model.openingID != nil { ProgressView() }
                        Text(model.homeStatus).font(.subheadline)
                        if model.openingID != nil { Button("取消") { model.cancelOpening() } }
                    }
                }
                Button {
                    replacement = nil
                    adding = true
                } label: {
                    Label("添加道闸", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.openingID != nil)
            }.padding().background(.regularMaterial)
        }
        .navigationTitle("我的道闸")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { settings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("AI 设置").disabled(model.openingID != nil)
            }
        }
        .sheet(isPresented: $settings) { AiSettingsView(chat: chat) }
        .sheet(isPresented: $adding, onDismiss: {
            model.endSetup()
            if let tool = nextTool { nextTool = nil; showTool(tool) }
        }) {
            GateSetupView(model: model, previous: replacement) { tool in
                nextTool = tool
                adding = false
            }
        }
        .alert("确定打开「\(confirmation?.name ?? "")」？", isPresented: presented($confirmation), presenting: confirmation) { gate in
            Button("确认开闸") { if phase == .active { model.openGate(gate) } }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("请确认闸杆附近没有行人或障碍物。") }
        .alert("修改道闸名称", isPresented: presented($editing), presenting: editing) { gate in
            TextField("道闸名称", text: $newName)
            Button("保存") { model.renameGate(gate.id, to: newName) }
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert("删除道闸？", isPresented: presented($deletion), presenting: deletion) { gate in
            Button("删除", role: .destructive) { model.deleteGate(gate) }
            Button("取消", role: .cancel) {}
        } message: { gate in Text("将删除「\(gate.name)」的配置，并从白名单中移除。") }
        .onChange(of: phase) { value in
            if value != .active { confirmation = nil; model.cancelOpening() }
        }
        .onDisappear { model.cancelOpening() }
    }

    private func presented(_ gate: Binding<SavedGate?>) -> Binding<Bool> {
        Binding(get: { gate.wrappedValue != nil }, set: { if !$0 { gate.wrappedValue = nil } })
    }

    private func card(_ gate: SavedGate) -> some View {
        let device = model.devices.first { $0.identifier == gate.deviceIdentifier }
        let connected = model.connectedIdentifier == gate.deviceIdentifier && model.isConnected
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if gate.isDefault { Image(systemName: "star.fill").foregroundColor(.orange).accessibilityLabel("默认") }
                Text(gate.name).font(.headline)
                Spacer()
                Menu { actions(gate) } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                    .accessibilityLabel("管理\(gate.name)")
            }
            HStack {
                Label(connected ? "已连接" : "未连接", systemImage: "antenna.radiowaves.left.and.right")
                if let device = device, device.rssi != 127 {
                    Text(connected || model.isScanning ? device.rssiText : "上次信号 \(device.rssiText)")
                }
            }.font(.caption).foregroundColor(connected ? Color.green : Color.secondary)
            Text(gate.lastUsedAt.map { "上次使用：" + $0.formatted(date: .abbreviated, time: .shortened) } ?? "尚未使用")
                .font(.caption).foregroundColor(.secondary)
            Button { confirmation = gate } label: {
                Text("开闸").font(.headline).frame(maxWidth: .infinity)
            }.buttonStyle(.bordered).controlSize(.large).accessibilityLabel("打开\(gate.name)，需确认")
        }.padding(.vertical, 6).contextMenu { actions(gate) }
    }

    @ViewBuilder private func actions(_ gate: SavedGate) -> some View {
        Button("设为默认") { model.makeDefault(gate.id) }.disabled(gate.isDefault)
        Button("改名") { newName = gate.name; editing = gate }
        Button("重新配对") { replacement = gate; adding = true }
        Button("删除", role: .destructive) { deletion = gate }
    }
}

// MARK: - 选闸、自动试写找指令、命名

private struct GateSetupView: View {
    @ObservedObject var model: GateModel
    let previous: SavedGate?
    let go: (GateTool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: BleDevice?
    @State private var name = ""
    @State private var started = false
    @State private var trialPresented = false
    @State private var trialStarted = false
    @State private var showOtherDevices = false
    @State private var showExcludedDevices = false
    @State private var findingGate = false
    private var step: Int { chosen == nil ? 1 : (model.verifiedGate == nil ? 2 : 3) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        ForEach(1...3, id: \.self) { index in
                            Text("\(index) " + ["选闸", "自动试指令", "起名保存"][index - 1])
                                .font(.footnote.bold()).foregroundColor(index == step ? Color.accentColor : Color.secondary)
                            if index < 3 { Spacer(); Image(systemName: "chevron.right").font(.caption2); Spacer() }
                        }
                    }
                    ProgressView(value: Double(step), total: 3)
                }
                if let device = chosen {
                    if model.verifiedGate != nil { naming(device) } else { verification(device) }
                } else { picker }
            }
            .navigationTitle(previous == nil ? "添加道闸" : "重新配对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .onAppear { if !started { started = true; model.beginSetup() } }
        .onChange(of: model.isConnected) { connected in
            if connected { presentTrialIfNeeded() }
        }
        .onChange(of: model.verifiedGate) { gate in if let gate = gate { name = gate.name } }
        .sheet(isPresented: $trialPresented) {
            if chosen != nil {
                TrialWriteView(model: model,
                               restorePreviousHit: false,
                               autoStart: true,
                               onHit: { hit in
                                   guard let device = chosen, model.acceptTrialHit(hit, for: device) else { return }
                                   trialPresented = false
                               },
                               showTechnicalDetails: false)
            }
        }
    }

    private func reasons(_ device: BleDevice) -> [String] {
        var labels: [String] = []
        if model.prefs.isTarget(identifier: device.identifier) { labels.append("已在白名单") }
        let text = (device.name ?? device.displayName).lowercased()
        if ["gate", "道闸", "车牌", "蓝牙", "u-rf"].contains(where: { text.contains($0) }) { labels.append("名称像道闸") }
        let moduleName = ["ble", "uart", "spp", "hc-", "hm-", "jdy", "at-"].contains { text.contains($0) }
        if moduleName && device.features.connectable == true { labels.append("可连接串口模块") }
        let serialServices = ["FFE0", "FFE1", "FFF0", "FFF1", "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"]
        if device.features.serviceUuids.contains(where: { uuid in serialServices.contains { uuid.uppercased().contains($0) } }) {
            labels.append("蓝牙串口服务")
        }
        if device.verdict != .unknown || device.score >= model.prefs.identifyConfig().scoreCandidate {
            labels.append("符合识别规则（\(device.score) 分）")
        }
        return labels
    }

    private var nearby: [BleDevice] {
        let candidates = model.devices.filter { previous == nil || $0.identifier == previous?.deviceIdentifier }
            .filter { !$0.excluded && !reasons($0).isEmpty }
        guard findingGate, !model.proximityResults.isEmpty else {
            return candidates.sorted { $0.smoothRssi == $1.smoothRssi ? $0.identifier < $1.identifier : $0.smoothRssi > $1.smoothRssi }
        }
        let ranks = Dictionary(uniqueKeysWithValues: model.proximityResults.enumerated().map { ($0.element.identifier, $0.offset) })
        return candidates.sorted {
            let left = ranks[$0.identifier]
            let right = ranks[$1.identifier]
            if let left = left, let right = right, left != right { return left < right }
            if left != nil { return true }
            if right != nil { return false }
            return $0.smoothRssi == $1.smoothRssi ? $0.identifier < $1.identifier : $0.smoothRssi > $1.smoothRssi
        }
    }

    private func proximityResult(for device: BleDevice) -> GateModel.ProximityResult? {
        model.proximityResults.first { $0.identifier == device.identifier }
    }

    private var otherDevices: [BleDevice] {
        model.devices.filter { previous == nil || $0.identifier == previous?.deviceIdentifier }
            .filter { !$0.excluded && reasons($0).isEmpty }
            .sorted { $0.smoothRssi > $1.smoothRssi }
    }

    private var excludedDevices: [BleDevice] { model.devices.filter(\.excluded) }

    private func distanceLabel(_ rssi: Int) -> String {
        if rssi >= -55 { return "很近" }
        if rssi >= -72 { return "较近" }
        return "较远"
    }

    private func signalBars(_ rssi: Int) -> Int {
        if rssi >= -55 { return 4 }
        if rssi >= -65 { return 3 }
        if rssi >= -75 { return 2 }
        return 1
    }

    private var picker: some View {
        let devices = nearby
        return Group {
            Section {
                Text("站在闸机旁，核对设备标签，只选自己有权使用的道闸。信号强弱仅供参考。")
                if previous != nil { Text("只显示原道闸。更换设备请另行添加。") }
                if model.centralState != .poweredOn { Text(model.bluetoothHint).foregroundColor(.orange) }
                else if model.isScanning { HStack { ProgressView(); Text("正在搜索附近设备…") } }
                else if devices.isEmpty { Text("没找到这台闸，靠近一点再试") }
                Button("重新搜索") { model.beginSetup() }
                Button("帮我找闸") { findingGate = true; model.startProximityBaseline() }
                Button("填写厂家提供的开闸指令") { go(.commands) }
            }
            if findingGate {
                Section("靠近识别") {
                    Text(model.proximitySecondsRemaining > 0
                         ? (model.proximityPhase == .baseline ? "第 1 步：在离闸机几米处保持不动，记录 10 秒基线（剩余 \(model.proximitySecondsRemaining) 秒）。" : "第 2 步：走到闸机旁保持不动，测量 10 秒（剩余 \(model.proximitySecondsRemaining) 秒）。")
                         : (model.proximityPhase == .complete && model.proximityResults.isEmpty ? "基线已记录。现在走到闸机旁，再测一次。" : "按信号涨幅与最终强度综合排序；基线没出现的设备按新出现处理。"))
                    if model.proximitySecondsRemaining == 0 && model.proximityPhase == .complete && model.proximityResults.isEmpty {
                        Button("开始近处测量") { model.startProximityApproach() }
                    }
                    if let result = model.proximityResults.first,
                       let device = model.devices.first(where: { $0.identifier == result.identifier }) {
                        Text("最可能是：\(device.displayName)").foregroundColor(.accentColor)
                    }
                    Button("取消查找", role: .cancel) { findingGate = false; model.cancelProximitySearch() }
                }
            }
            Section("疑似道闸") {
                ForEach(devices, id: \.identifier) { device in
                    let tags = reasons(device)
                    let result = findingGate ? proximityResult(for: device) : nil
                    let isBestMatch = result != nil && result?.identifier == model.proximityResults.first?.identifier
                    let closest = !findingGate && device.identifier == devices.first?.identifier
                    let summary = tags + (closest ? ["离你最近，大概率是它"] : [])
                    Button {
                        chosen = device
                        model.verify(device, replacing: previous)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(device.displayName).font(.headline)
                                Spacer()
                                Text(device.rssi == 127 ? "信号未知" : "\(String(repeating: "▮", count: signalBars(device.smoothRssi)))  \(distanceLabel(device.smoothRssi)) · \(device.smoothRssi) dBm \(device.trend)").font(.footnote.monospacedDigit())
                            }
                            if let result = result {
                                Text(result.appearedDuringApproach
                                     ? "新出现 · 最终 \(result.finalRSSI) dBm"
                                     : "涨了 \(result.rise) dB · 最终 \(result.finalRSSI) dBm")
                                    .font(.subheadline.weight(.semibold)).foregroundColor(isBestMatch ? .accentColor : .secondary)
                            }
                            let proximityTag = isBestMatch ? ["最可能是它"] : []
                            Text("标识 \(device.identifierShort) · " + (summary + proximityTag).joined(separator: " · "))
                                .font(.caption).foregroundColor(.secondary)
                        }.foregroundColor(isBestMatch || !tags.isEmpty ? Color.accentColor : Color.primary)
                            .padding(.vertical, 4)
                            .padding(.horizontal, isBestMatch ? 8 : 0)
                            .background(isBestMatch ? Color.accentColor.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                    }.disabled(model.centralState != .poweredOn)
                    .contextMenu { Button("排除此设备", role: .destructive) { model.setExcluded(true, identifier: device.identifier) } }
                }
            }
            if !otherDevices.isEmpty {
                Section("其他蓝牙设备（\(otherDevices.count) 台）") {
                    DisclosureGroup("展开查看", isExpanded: $showOtherDevices) {
                        ForEach(otherDevices) { device in deviceRow(device) }
                    }
                }
            }
            if !excludedDevices.isEmpty {
                Section("已排除（\(excludedDevices.count) 台）") {
                    DisclosureGroup("查看并恢复", isExpanded: $showExcludedDevices) {
                        ForEach(excludedDevices) { device in
                            HStack { Text(device.displayName); Spacer(); Button("取消排除") { model.setExcluded(false, identifier: device.identifier) } }
                        }
                    }
                }
            }
        }
    }

    private func deviceRow(_ device: BleDevice) -> some View {
        Button { chosen = device; model.verify(device, replacing: previous) } label: {
            HStack { Text(device.displayName); Spacer(); Text("\(device.smoothRssi) dBm \(device.trend)").font(.caption.monospacedDigit()) }
        }.contextMenu { Button("排除此设备", role: .destructive) { model.setExcluded(true, identifier: device.identifier) } }
    }

    @ViewBuilder private func verification(_ device: BleDevice) -> some View {
        Section(device.displayName) {
            Text("请站在闸机旁边，盯着闸机看。试写会挨个发送候选指令，闸可能开、关或动一下，都属正常；闸一动立刻点“闸机开了！就这条”。")
            Text("当前只会写入你选中并连接的这台设备的可写特征。")
            if let error = model.setupError {
                Text(error).foregroundColor(.orange)
                Button("靠近重试") { model.verify(device, replacing: previous) }
                Button("我知道指令，手动填") { go(.commands) }
                Button("前往调试页核对设备信息") { go(.debug) }
            } else if trialStarted {
                HStack { ProgressView(); Text("已连接，正在进入自动试写…") }
                Button("打开自动试写") { trialPresented = true }
            } else { HStack { ProgressView(); Text(model.statusText) } }
            Button("返回重新选闸") { chosen = nil; model.beginSetup() }
        }
    }

    @ViewBuilder private func naming(_ device: BleDevice) -> some View {
        Section("给道闸起个名字") {
            Text("已经找到能让这台闸动作的指令。起个名字保存，以后在首页点一下就能开。")
            TextField("自定义名称", text: $name)
            HStack {
                ForEach(["小区门", "车库", "公司门"], id: \.self) { label in
                    Button(label) { name = label }.buttonStyle(.bordered)
                }
            }
            if model.savedGates.contains(where: { $0.deviceIdentifier == device.identifier }) {
                Text("已保存过这台闸，继续将更新原配置。")
            }
            if model.prefs.smart().enabled { Text("靠近自动开闸已开启。保存后设备会加入白名单。 ").foregroundColor(.orange) }
            Button("保存并加入白名单") {
                if model.saveVerified(device, name: name) { dismiss() }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("重新选闸") { chosen = nil; model.beginSetup() }
        }
    }

    private func presentTrialIfNeeded() {
        guard chosen != nil, model.verifiedGate == nil, !trialStarted, !trialPresented else { return }
        trialStarted = true
        trialPresented = true
    }
}
