import SwiftUI

/// 调试页：只读枚举当前连接设备的服务 / 特征，外加手动十六进制试写。
struct DebugView: View {
    @ObservedObject var model: GateModel

    @State private var hexInput = "01 00"
    @State private var writeType: GateWriteType = .withResponse
    @State private var showWizard = false
    @State private var showTrialWrite = false

    private var targetHint: String {
        guard let row = model.gattRows.first(where: { $0.writable }) ?? model.gattRows.first else {
            return "暂无可用特征（先连接设备）"
        }
        return "\(row.charUuid)（\(row.capabilities)）"
    }

    var body: some View {
        List {
            Section {
                Button {
                    showWizard = true
                } label: {
                    Label("枚举 / 找信号向导", systemImage: "magnifyingglass")
                }
                Text("向导只做**只读**枚举：列出广播字段、GATT 服务 / 特征 / properties，用来生成候选档案。它不会向任何特征写数据，也不会干扰别人的设备。")
                    .font(.footnote)
                    .foregroundColor(.secondary)

                Button {
                    showTrialWrite = true
                } label: {
                    Label("一键试写：挨个试候选开闸字节", systemImage: "wand.and.stars")
                }
                Text("自动化的一键试写：挑出可写特征，挨个写候选字节；闸机动了你就点「开了」，它立刻停并记住这条。和上面那个向导不同，这一步**会写数据**，只写你自己的设备。")
                    .font(.footnote)
                    .foregroundColor(.orange)
            }

            Section {
                if model.gattRows.isEmpty {
                    Text("还没有特征。请先在「控制」页连接设备。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                ForEach(model.gattRows) { row in
                    GattRowView(model: model, row: row)
                }
            } header: {
                Text("GATT 服务与特征（\(model.gattRows.count)）")
            }

            Section("手动十六进制指令") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("指令字节")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("如 01 00", text: $hexInput)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                    Text(Hex.isValid(hexInput) ? "字节格式 OK" : "字节格式无效：只填十六进制")
                        .font(.caption2)
                        .foregroundColor(Hex.isValid(hexInput) ? .secondary : .red)
                }

                Picker("写入方式", selection: $writeType) {
                    ForEach(GateWriteType.allCases, id: \.self) { type in
                        Text(type.title).tag(type)
                    }
                }

                Button("发送到第一个可写特征") {
                    _ = model.sendManual(hex: hexInput, writeType: writeType)
                }
                .disabled(!model.isConnected)

                Text("发送目标：\(targetHint)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .sheet(isPresented: $showWizard) {
            EnumWizardView(model: model)
        }
        .sheet(isPresented: $showTrialWrite) {
            TrialWriteView(model: model)
        }
    }
}
