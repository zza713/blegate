import Foundation
import SwiftUI
import UIKit

/// 「一键试写向导」界面：一个按钮开始，闸机动了就点一下，立刻停下并记住这条。
/// 傻瓜化到底：能自动做的（挑可写特征、挨个试、记住结果、写回控制页）全自动做，人只负责反馈「动了没有」。
struct TrialWriteView: View {
    @ObservedObject var model: GateModel
    @Environment(\.dismiss) private var dismiss

    @StateObject private var wizard: TrialWriteWizard
    @State private var copied = false
    private let autoStart: Bool
    private let onHit: ((TrialHit) -> Void)?
    private let showTechnicalDetails: Bool

    init(model: GateModel,
         restorePreviousHit: Bool = true,
         autoStart: Bool = false,
         onHit: ((TrialHit) -> Void)? = nil,
         showTechnicalDetails: Bool = true) {
        self.model = model
        self.autoStart = autoStart
        self.onHit = onHit
        self.showTechnicalDetails = showTechnicalDetails
        _wizard = StateObject(wrappedValue: TrialWriteWizard(model: model,
                                                              restorePreviousHit: restorePreviousHit))
    }

    var body: some View {
        NavigationStack {
            List {
                statusSection
                actionSection
                if let hit = wizard.hit {
                    hitSection(hit)
                }
                if showTechnicalDetails {
                    candidateSection
                    explainSection
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("一键试写向导")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            if autoStart && wizard.phase == .idle { wizard.start() }
        }
        .onChange(of: model.isConnected) { connected in
            if !connected && wizard.phase.isRunning {
                wizard.stop(reason: "连接断了，试写已停")
            }
        }
        .onChange(of: wizard.phase) { phase in
            guard phase == .succeeded, let hit = wizard.hit else { return }
            onHit?(hit)
        }
    }

    // MARK: - 状态

    @ViewBuilder
    private var statusSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(wizard.statusText)
                    .font(.headline)
                Text(showTechnicalDetails ? wizard.detailText : "盯着闸机看，闸一动立刻点下面绿色按钮。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if wizard.phase.isRunning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("第 \(wizard.currentStep) / \(max(wizard.totalSteps, 1)) 步 · 正在试 \(wizard.currentPayloadText)")
                            .font(.system(.footnote, design: .monospaced))
                    }
                }

                if showTechnicalDetails, let target = wizard.currentTarget, wizard.phase.isRunning {
                    Text("目标特征 \(target.charUuid)（\(target.writeType.title)）")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                if !wizard.targets.isEmpty {
                    Text("可写特征 \(wizard.targets.count) 个 · 候选 \(wizard.candidates.count) 条 · 最多 \(wizard.totalSteps) 步")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - 主按钮 / 反馈按钮

    @ViewBuilder
    private var actionSection: some View {
        Section {
            switch wizard.phase {
            case .preparing, .writing:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在枚举 / 试写…")
                        .font(.footnote)
                    Spacer()
                    Button("停止") { wizard.stop() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

            case .awaitingFeedback:
                Button {
                    wizard.confirmHit()
                } label: {
                    Label("闸机开了！就这条", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                Button {
                    wizard.rejectCurrent()
                } label: {
                    Label("没反应，试下一条", systemImage: "arrow.right.circle")
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered)

                HStack {
                    Button("这个特征都不行，换下一个") { wizard.skipTarget() }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    Spacer()
                    Button("停止试写", role: .destructive) { wizard.stop() }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }

            default:
                Button {
                    wizard.start()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "wand.and.stars")
                            .font(.title3)
                        Text("一键试写（自动找开闸指令）")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 76)
                    .foregroundColor(.white)
                    .background(Color.accentColor.opacity(model.isConnected ? 0.9 : 0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.isConnected)

                if !model.isConnected {
                    Text("还没连上道闸。先回控制页打开扫描、点设备的「连接」，再回来点这个按钮。")
                        .font(.footnote)
                        .foregroundColor(.orange)
                }
            }
        }
    }

    // MARK: - 命中结果

    @ViewBuilder
    private func hitSection(_ hit: TrialHit) -> some View {
        Section {
            if showTechnicalDetails {
                detailRow("服务 UUID", hit.serviceUuid)
                detailRow("特征 UUID", hit.charUuid)
                detailRow("写入方式", hit.writeTypeTitle)
                detailRow("指令字节", hit.payloadHex)
                detailRow("设备", hit.deviceName)
            } else {
                Text("已经找到能让闸机动作的指令，正在进入起名保存。")
                    .font(.headline)
            }

            HStack(spacing: 8) {
                Button(copied ? "已复制" : "复制这几项") {
                    UIPasteboard.general.string = "服务 UUID：\(hit.serviceUuid)\n特征 UUID：\(hit.charUuid)\n写入方式：\(hit.writeTypeTitle)\n指令字节：\(hit.payloadHex)"
                    copied = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(wizard.appliedToCommands ? "已设为开闸指令" : "设为控制页开闸指令") {
                    wizard.applyHitToCommands()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(wizard.appliedToCommands)
            }

            Text(showTechnicalDetails ? "设好之后回控制页，长按「打开道闸」\(String(format: "%.1f", model.longPressSeconds)) 秒即可开闸。关闸 / 触发识别那两条仍是占位值，可照这条特征自己去「指令编辑」里改。" : "确认后会回到添加向导，给这台闸起名并保存。")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("试出的开闸指令")
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 候选列表

    @ViewBuilder
    private var candidateSection: some View {
        Section {
            if wizard.candidates.isEmpty {
                Text("候选列表是空的，点右上角「编辑」加几条。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            ForEach(wizard.candidates) { item in
                HStack {
                    Text(item.hex)
                        .font(.system(.footnote, design: .monospaced))
                    if !item.note.isEmpty {
                        Text(item.note)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(Hex.isValid(item.hex) ? "OK" : "无效")
                        .font(.caption2)
                        .foregroundColor(Hex.isValid(item.hex) ? .secondary : .red)
                }
            }
        } header: {
            HStack {
                Text("候选指令（\(wizard.candidates.count)）")
                Spacer()
                NavigationLink("编辑") {
                    TrialCandidateEditorView(wizard: wizard)
                }
                .font(.caption)
                .disabled(wizard.phase.isRunning)
            }
        } footer: {
            Text("候选就是「挨个试」的字节清单，顺序即试写顺序。这些都是常见的小帧写法，与真实协议无关，闸机认哪条全靠试。")
        }
    }

    @ViewBuilder
    private var explainSection: some View {
        Section {
            Text("只往你自己连上的这台设备、且 properties 里带 write / writeWithoutResponse 的可写特征写候选字节；每条写完都等你确认，你说「开了」立刻停；不做鉴权绕过、不碰别人的设备。")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("一轮全试完都没命中：可去「调试」页用「手动十六进制指令」自己试长帧，或照自家道闸文档在「指令编辑」里直接填真实 UUID 与字节。")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("说明与边界")
        }
    }
}

/// 候选指令编辑：加 / 删 / 改候选帧，顺序调整不了（就按列表从上到下试）。
struct TrialCandidateEditorView: View {
    @ObservedObject var wizard: TrialWriteWizard
    @Environment(\.dismiss) private var dismiss

    @State private var list: [TrialCandidate] = []
    @State private var newHex = ""

    var body: some View {
        List {
            Section {
                Text("格式只填十六进制，如 01 00 / A0 01 / 55 AA。列表从上到下就是试写顺序，越常见的帧越放前面。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section {
                HStack {
                    TextField("如 A0 01", text: $newHex)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                    Button("加入") {
                        list.append(TrialCandidate(hex: newHex))
                        newHex = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!Hex.isValid(newHex))
                }
            } header: {
                Text("新增一条")
            }

            Section {
                ForEach($list) { $item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            TextField("如 01 00", text: $item.hex)
                                .font(.system(.footnote, design: .monospaced))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.characters)
                            Text(Hex.isValid(item.hex) ? "OK" : "无效")
                                .font(.caption2)
                                .foregroundColor(Hex.isValid(item.hex) ? .secondary : .red)
                            Button {
                                list.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        TextField("备注（可留空）", text: $item.note)
                            .font(.caption)
                    }
                }
            } header: {
                Text("候选（\(list.count)）")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("候选指令")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("恢复默认") { list = wizard.resetCandidatesToDefault() }
                    .font(.caption)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("保存") {
                    wizard.setCandidates(list)
                    dismiss()
                }
                .fontWeight(.semibold)
                .disabled(list.isEmpty)
            }
        }
        .onAppear { list = wizard.candidates }
    }
}
