import SwiftUI

/// 控制页：扫描开关 + 长按开闸 + 已发现设备列表。
struct ConsoleView: View {
    @ObservedObject var model: GateModel

    @State private var showCommandEditor = false
    @State private var showTrialWrite = false
    @State private var remarkTarget: BleDevice?
    @State private var remarkText = ""

    private var smartEnabled: Bool { model.prefs.smart().enabled }

    var body: some View {
        List {
            Section {
                Toggle("蓝牙扫描", isOn: Binding(
                    get: { model.isScanning },
                    set: { newValue in
                        if newValue { model.startScan() } else { model.stopScan() }
                    }
                ))
                Text("扫描 30 秒后自动停止。校验＝自动 · 开闸 / 关闸需长按 \(String(format: "%.1f", model.longPressSeconds)) 秒 · 未连接时按钮无效。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                if model.centralState != .poweredOn {
                    Text(model.bluetoothHint)
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            }

            Section("道闸操作") {
                HStack(spacing: 12) {
                    LongPressGateButton(title: "打开道闸", systemImage: "arrow.up.square", tint: .green, enabled: model.isConnected, seconds: model.longPressSeconds) {
                        _ = model.sendCommand("open")
                    } onTooShort: {
                        model.notify("要长按 \(String(format: "%.1f", model.longPressSeconds)) 秒才开闸")
                    }

                    LongPressGateButton(title: "关闭道闸", systemImage: "arrow.down.square", tint: .orange, enabled: model.isConnected, seconds: model.longPressSeconds) {
                        model.sendCommand("close")
                    } onTooShort: {
                        model.notify("要长按 \(String(format: "%.1f", model.longPressSeconds)) 秒才关闸")
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

                HStack(spacing: 12) {
                    Button {
                        model.sendCommand("trigger")
                    } label: {
                        Label("触发识别", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.isConnected)

                    Button {
                        var config = model.prefs.smart()
                        config.enabled.toggle()
                        model.applySmart(config)
                        model.notify(config.enabled ? "靠近自动开闸已开启" : "靠近自动开闸已关闭")
                    } label: {
                        Label(smartEnabled ? "靠近自动：开" : "靠近自动：关",
                              systemImage: smartEnabled ? "bolt.fill" : "bolt.slash")
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    showCommandEditor = true
                } label: {
                    Label("指令编辑（服务 / 特征 UUID、指令字节）", systemImage: "slider.horizontal.3")
                }
            }

            Section {
                Button {
                    showTrialWrite = true
                } label: {
                    Label("一键试写：自动找开闸指令", systemImage: "wand.and.stars")
                }
                Text("连上道闸后点一下：自动挑可写特征 → 挨个试常见开闸字节 → 你看到闸机动了就点「开了」，它立刻停下、记住这条，还能一键设为这里的开闸指令。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section {
                if model.devices.isEmpty {
                    Text(model.isScanning ? "正在扫描，稍等设备出现…" : "还没扫到设备，打开上面的「蓝牙扫描」开关")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                ForEach(model.devices) { device in
                    DeviceRow(model: model, device: device) {
                        remarkText = model.prefs.remark(for: device.identifier)
                        remarkTarget = device
                    }
                }
            } header: {
                HStack {
                    Text("已发现设备（\(model.devices.count)）")
                    Spacer()
                    Button("重新搜索") { model.rescan() }
                        .font(.caption)
                }
            }
        }
        .listStyle(.insetGrouped)
        .sheet(isPresented: $showCommandEditor) {
            NavigationStack { CommandEditorView(model: model) }
        }
        .sheet(isPresented: $showTrialWrite) {
            TrialWriteView(model: model)
        }
        .alert("设备备注", isPresented: Binding(
            get: { remarkTarget != nil },
            set: { if !$0 { remarkTarget = nil } }
        )) {
            TextField("例如：小区东门", text: $remarkText)
            Button("保存") {
                if let target = remarkTarget {
                    model.saveRemark(remarkText, for: target.identifier)
                }
                remarkTarget = nil
            }
            Button("取消", role: .cancel) { remarkTarget = nil }
        } message: {
            Text("备注只存在本机，用来区分多个同类设备。")
        }
    }
}

/// 指令编辑：服务 UUID / 特征 UUID / 写入方式 / 指令字节，全部可改，默认是占位值。
struct CommandEditorView: View {
    @ObservedObject var model: GateModel
    @Environment(\.dismiss) private var dismiss

    @State private var list: [CommandSpec] = []

    var body: some View {
        Group {
            List {
                Section {
                    Text("下面四条都是**占位值**，跟真实道闸无关。请照自家道闸的文档，把服务 UUID、特征 UUID、写入方式、指令字节改成真实值；改完去「调试」页对着枚举出来的特征核对一遍。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    HStack {
                        Button("按当前连接填入 UUID") { fillFromConnection() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Spacer()
                        Button("恢复占位默认值") { list = CommandSpec.defaults() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }

                ForEach($list) { $command in
                    Section(command.name) {
                        Toggle("启用该指令", isOn: $command.enabled)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("服务 UUID").font(.caption).foregroundColor(.secondary)
                            TextField("服务 UUID", text: $command.serviceUuid)
                                .font(.system(.footnote, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("特征 UUID").font(.caption).foregroundColor(.secondary)
                            TextField("特征 UUID", text: $command.charUuid)
                                .font(.system(.footnote, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                        }

                        Picker("写入方式", selection: $command.writeType) {
                            ForEach(GateWriteType.allCases, id: \.self) { type in
                                Text(type.title).tag(type)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("指令字节（十六进制）").font(.caption).foregroundColor(.secondary)
                            TextField("如 01 00", text: $command.payloadHex)
                                .font(.system(.footnote, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                            Text(Hex.isValid(command.payloadHex)
                                 ? "字节格式 OK（\(Hex.parse(command.payloadHex)?.count ?? 0) 字节）"
                                 : "字节格式无效：只填十六进制，例如 01 00")
                                .font(.caption2)
                                .foregroundColor(Hex.isValid(command.payloadHex) ? .secondary : .red)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("指令编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        model.saveCommands(list)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            list = model.prefs.commands()
        }
    }

    /// 用当前连接枚举到的第一个可写特征，填进所有指令。
    private func fillFromConnection() {
        guard let row = model.gattRows.first(where: { $0.writable }) else {
            model.notify("当前没有可写特征，请先连接设备")
            return
        }
        for index in list.indices {
            list[index].serviceUuid = row.serviceUuid
            list[index].charUuid = row.charUuid
            if !row.properties.contains(.write) {
                list[index].writeType = .withoutResponse
            }
        }
        model.notify("已填入 \(row.charUuid)")
    }
}
