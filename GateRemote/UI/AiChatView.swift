import SwiftUI

/// AI 调试助手页（从顶栏 AI 按钮进入，占整屏 Sheet）。
struct AiChatView: View {
    @ObservedObject var model: GateModel
    @ObservedObject var chat: AiChatModel

    @Environment(\.dismiss) private var dismiss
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
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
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

    @State private var revealKey = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("接口地址（中转站，会自动补 /responses）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("https://…/v1", text: $chat.baseUrl)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("模型名")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("如 gpt-6.1-sol", text: $chat.model)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Key（只存 Keychain）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        HStack {
                            if revealKey {
                                TextField("sk-…", text: $chat.apiKey)
                                    .font(.system(.footnote, design: .monospaced))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                            } else {
                                SecureField("sk-…", text: $chat.apiKey)
                                    .font(.system(.footnote, design: .monospaced))
                            }
                            Button(revealKey ? "隐藏" : "显示") { revealKey.toggle() }
                                .font(.caption)
                        }
                        Text("实际请求：\(chat.endpointPreview)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("模型接口")
                } footer: {
                    Text("Key 由你在这里填，App 源码里没有任何密钥，也不会把 Key 写进日志或对话内容。")
                }

                Section {
                    TextEditor(text: $chat.systemPrompt)
                        .frame(minHeight: 160)
                        .font(.footnote)
                    Button("恢复默认提示词") { chat.resetPrompt() }
                        .font(.footnote)
                } header: {
                    Text("系统提示词")
                }

                Section {
                    Button("保存") {
                        chat.saveSettings()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .navigationTitle("AI 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
