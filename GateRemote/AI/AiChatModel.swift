import Foundation
import Combine

/// AI 调试助手页面的状态与请求编排。
/// key 存 Keychain；baseUrl / model / 系统提示词存 UserDefaults；代码里没有任何密钥。
final class AiChatModel: ObservableObject {

    @Published private(set) var messages: [AiMessage] = []
    @Published var input = ""
    @Published private(set) var statusText = ""
    @Published private(set) var isStreaming = false

    @Published var baseUrl: String
    @Published var model: String
    @Published var apiKey: String
    @Published var systemPrompt: String

    static let defaultBaseUrl = "https://openminds.one/v1"
    static let defaultModel = "gpt-6.1-sol"
    static let defaultPrompt = """
你是「道闸遥控」App 里的调试助手，服务对象是设备所有者本人。你只帮忙做这几类事：蓝牙广播识别（服务 UUID、厂商数据、RSSI 判断）、GATT 特征排查（哪个特征能写、写入方式对不对）、指令字节的试错顺序、连接稳定性与靠近自动开闸参数调优。
边界：只针对用户自己的设备；不提供破解、伪造、干扰或控制他人设备的做法，遇到这类请求直接拒绝并说明原因。
回答用简体中文，先给结论，再给 1-3 条可执行步骤，尽量短，必要时用列表。
"""

    private enum Key {
        static let baseUrl = "blegate.ai.baseUrl"
        static let model = "blegate.ai.model"
        static let prompt = "blegate.ai.prompt"
        static let apiAccount = "ai.apiKey"
    }

    private let client = AiClient()
    private let defaults = UserDefaults.standard
    private weak var gate: GateModel?

    init() {
        baseUrl = defaults.string(forKey: Key.baseUrl) ?? AiChatModel.defaultBaseUrl
        model = defaults.string(forKey: Key.model) ?? AiChatModel.defaultModel
        systemPrompt = defaults.string(forKey: Key.prompt) ?? AiChatModel.defaultPrompt
        apiKey = Keychain.get(account: Key.apiAccount)
        statusText = apiKey.isEmpty ? "未配置 key，请点「设置」填写" : "就绪"
    }

    func attach(_ gate: GateModel) {
        self.gate = gate
    }

    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var endpointPreview: String {
        AiClient.endpoint(from: baseUrl)?.absoluteString ?? "（地址无效）"
    }

    // MARK: - 设置

    func saveSettings() {
        baseUrl = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(baseUrl, forKey: Key.baseUrl)
        defaults.set(model, forKey: Key.model)
        defaults.set(systemPrompt, forKey: Key.prompt)
        Keychain.set(apiKey, account: Key.apiAccount)
        apiKey = Keychain.get(account: Key.apiAccount)
        statusText = isConfigured ? "就绪" : "未配置 key，请点「设置」填写"
    }

    func resetPrompt() {
        systemPrompt = AiChatModel.defaultPrompt
    }

    // MARK: - 对话

    func clear() {
        client.cancel()
        isStreaming = false
        messages.removeAll()
        statusText = isConfigured ? "就绪" : "未配置 key，请点「设置」填写"
    }

    func cancel() {
        client.cancel()
        isStreaming = false
        statusText = "已取消"
    }

    func sendTyped() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input = ""
        send(text)
    }

    /// 一键求助：App 状态快照 + 提问模板。
    func sendHelp() {
        guard let gate = gate else { return }
        let context = AiContextBuilder.build(model: gate)
        send(context + "\n\n" + AiContextBuilder.askSuffix)
    }

    private func send(_ text: String) {
        guard isConfigured else {
            statusText = "请先点「设置」填写 API Key"
            return
        }
        messages.append(AiMessage(role: .user, text: text))
        requestAnswer()
    }

    private func requestAnswer() {
        messages.append(AiMessage(role: .assistant, text: ""))
        isStreaming = true
        statusText = "正在请求…"

        client.stream(
            config: AiConfig(baseUrl: baseUrl, model: model, apiKey: apiKey),
            systemPrompt: systemPrompt,
            messages: Array(messages.dropLast()),
            onDelta: { [weak self] delta in
                guard let self = self, !self.messages.isEmpty else { return }
                let index = self.messages.count - 1
                var message = self.messages[index]
                message.text += delta
                self.messages[index] = message
            },
            onDone: { [weak self] in
                guard let self = self else { return }
                self.isStreaming = false
                self.statusText = self.messages.last?.text.isEmpty == false ? "完成" : "接口没有返回内容"
            },
            onError: { [weak self] message in
                guard let self = self else { return }
                self.isStreaming = false
                self.statusText = message
            }
        )
    }
}
