import SwiftUI

/// AI 调试助手页（底部 AI 标签）。
struct AiChatView: View {
    @ObservedObject var model: GateModel
    @ObservedObject var chat: AiChatModel

    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if chat.messages.isEmpty {
                                emptyHint
                            }
                            ForEach(chat.messages) { message in
                                MessageBubble(message: message, streaming: chat.isStreaming)
                                    .id(message.id)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: chat.messages.count) { _ in
                        scrollToLast(proxy)
                    }
                    .onChange(of: chat.messages.last?.text) { _ in
                        scrollToLast(proxy)
                    }
                }

                Divider()
                inputBar
            }
            .navigationTitle("AI 调试助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button("设置") { showSettings = true }
                        Button("清空") { chat.clear() }
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                AiSettingsView(chat: chat)
            }
        }
        .onAppear { chat.attach(model) }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AI 调试助手")
                .font(.headline)
            Text("点「一键求助」会把 App 当前状态（扫描到的设备、GATT 特征、指令表、阈值、最近日志）打包发给模型，让它判断下一步查什么。")
                .font(.footnote)
                .foregroundColor(.secondary)
            Text("当前接口：\(chat.endpointPreview)\n模型：\(chat.model)\nKey：\(chat.apiKey.isEmpty ? "未填写" : "已填写（存 Keychain）")")
                .font(.caption2)
                .foregroundColor(.secondary)
            Text("密钥只存在本机 Keychain，既没有硬编码在代码里，也不会随日志外传。")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(.bottom, 8)
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            HStack {
                Text(chat.statusText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                Spacer()
                if chat.isStreaming {
                    Button("停止") { chat.cancel() }
                        .font(.caption)
                }
            }

            HStack(spacing: 8) {
                Button {
                    chat.sendHelp()
                } label: {
                    Label("一键求助", systemImage: "questionmark.circle")
                        .labelStyle(.titleOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(chat.isStreaming)

                TextField("问点什么…", text: $chat.input, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)

                Button {
                    chat.sendTyped()
                } label: {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(chat.isStreaming || chat.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
    }

    private func scrollToLast(_ proxy: ScrollViewProxy) {
        guard let last = chat.messages.last else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

/// 一条消息气泡。
struct MessageBubble: View {
    let message: AiMessage
    let streaming: Bool

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 40) }

            if message.text.isEmpty && message.role == .assistant {
                HStack(spacing: 6) {
                    ProgressView()
                    Text(streaming ? "正在生成…" : "没有内容")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding(10)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text(message.text)
                    .font(.footnote)
                    .textSelection(.enabled)
                    .padding(10)
                    .background(message.role == .user ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if message.role == .assistant { Spacer(minLength: 40) }
        }
    }
}

/// AI 设置：接口地址、模型、Key、系统提示词。
struct AiSettingsView: View {
    @ObservedObject var chat: AiChatModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: AiPreset?
    @State private var draft = AiPreset(name: "我的中转站", baseUrl: "", model: "")
    @State private var key = ""
    @State private var prompt = AiChatModel.defaultPrompt
    @State private var revealKey = false
    @State private var message = ""
    @State private var testing = false
    @State private var testTask: Task<Void, Never>?
    @State private var showDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("预设") {
                    Text("点选立即切换，保存也会启用当前预设。更换接口、模型或密钥会清空当前对话。")
                        .font(.caption).foregroundColor(.secondary)
                    if chat.presets.isEmpty { Text("还没有预设，请新增一套中转站。") .foregroundColor(.secondary) }
                    ForEach(chat.presets) { preset in
                        HStack {
                            Button {
                                load(preset)
                                chat.activate(preset)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name).foregroundColor(.primary)
                                    Text("\(preset.model.isEmpty ? "未填写模型" : preset.model) · \(preset.baseUrl.isEmpty ? "未填写地址" : preset.baseUrl)")
                                        .font(.caption).foregroundColor(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            if chat.activeID == preset.id { Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor) }
                            Menu { Button("编辑") { load(preset) }; Button("删除", role: .destructive) { selected = preset; showDelete = true } } label: { Image(systemName: "ellipsis.circle") }
                        }.buttonStyle(.borderless)
                    }
                    Button { newPreset() } label: { Label("新增中转站", systemImage: "plus") }
                }

                Section {
                    TextField("预设名称", text: $draft.name)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("中转站地址（只支持 http/https）").font(.caption).foregroundColor(.secondary)
                        TextField("https://your-relay.example/v1", text: addressBinding)
                            .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL)
                    }
                    TextField("模型名", text: $draft.model)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    HStack {
                        if revealKey { TextField("API Key", text: $key) } else { SecureField("API Key", text: $key) }
                        Button(revealKey ? "隐藏" : "显示") { revealKey.toggle() }.font(.caption)
                    }
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if draft.baseUrl.lowercased().hasPrefix("http://") {
                        Text("HTTP 会明文传输密钥，iOS 可能阻止请求。建议使用 HTTPS。").foregroundColor(.orange)
                    }
                    Text("密钥保存在本机钥匙串。更换地址需重新输入密钥。请只使用信任的中转站。")
                        .font(.caption2).foregroundColor(.secondary)
                } header: { Text("当前编辑") }

                Section {
                    HStack {
                        Button(testing ? "测试中…" : "测试连接") { test() }.disabled(testing)
                        if testing { ProgressView() }
                    }
                    if !message.isEmpty { Text(message).font(.footnote).foregroundColor(message.hasPrefix("连接成功") ? .green : .orange) }
                } footer: { Text("测试请求只调用中转站的 /models，不发送聊天内容。") }

                Section("系统提示词") {
                    TextEditor(text: $prompt).frame(minHeight: 130).font(.footnote)
                    Button("恢复默认提示词") { prompt = AiChatModel.defaultPrompt }
                }

                if let error = chat.storageError {
                    Section {
                        Text(error).foregroundColor(.orange)
                        Button("重新读取") {
                            chat.loadPresets()
                            if let current = chat.presets.first(where: { $0.id == chat.activeID }) { load(current) }
                        }
                    }
                }
            }
            .disabled(testing)
            .onChange(of: draft) { _ in message = "" }
            .onChange(of: key) { _ in message = "" }
            .onDisappear { testTask?.cancel(); revealKey = false }
            .navigationTitle("AI 中转站")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }.fontWeight(.semibold).disabled(testing)
                }
            }
            .alert("删除这套预设？", isPresented: $showDelete, presenting: selected) { preset in
                Button("删除", role: .destructive) { chat.delete(preset)
                    if draft.id == preset.id && chat.storageError == nil {
                        if let current = chat.presets.first(where: { $0.id == chat.activeID }) { load(current) }
                        else { newPreset() }
                    } }
                Button("取消", role: .cancel) {}
            } message: { preset in Text("同时删除「\(preset.name)」的 Keychain 密钥。") }
        }
        .onAppear {
            prompt = chat.systemPrompt
            if let current = chat.presets.first(where: { $0.id == chat.activeID }) { load(current) }
            else { newPreset() }
        }
    }

    // 用户修改站点时清空旧密钥，避免把原站点的密钥带到其他站点。
    private var addressBinding: Binding<String> {
        Binding(get: { draft.baseUrl }, set: { newValue in
            if AiClient.clean(newValue) != AiClient.clean(draft.baseUrl) {
                key = ""
                revealKey = false
            }
            draft.baseUrl = newValue
        })
    }

    private func load(_ preset: AiPreset) {
        revealKey = false
        selected = preset; draft = preset; key = chat.key(for: preset); prompt = chat.systemPrompt; message = ""
    }

    private func newPreset() {
        revealKey = false
        selected = nil
        draft = AiPreset(name: "我的中转站", baseUrl: "", model: "")
        prompt = chat.systemPrompt
        key = ""; message = ""
    }

    private func test() {
        let candidate = AiPreset(id: draft.id, name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                 baseUrl: AiClient.clean(draft.baseUrl), model: draft.model.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !testing else { return }
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = AiClient.validate(candidate, key: secret) { message = issue; return }
        testing = true
        message = ""
        testTask = Task { @MainActor in
            let result = await AiClient.test(candidate, key: secret)
            guard !Task.isCancelled else { return }
            message = result
            testing = false
        }
    }

    private func save() {
        let candidate = AiPreset(id: draft.id, name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                 baseUrl: AiClient.clean(draft.baseUrl), model: draft.model.trimmingCharacters(in: .whitespacesAndNewlines))
        if let error = chat.save(candidate, key: key.trimmingCharacters(in: .whitespacesAndNewlines), prompt: prompt) { message = error; return }
        dismiss()
    }
}
