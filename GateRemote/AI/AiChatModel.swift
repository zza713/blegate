import Foundation
import Combine

/// AI 调试助手页面的状态与请求编排。
/// key 存 Keychain；baseUrl / model / 系统提示词存 UserDefaults；代码里没有任何密钥。
final class AiChatModel: ObservableObject {

    @Published private(set) var messages: [AiMessage] = []
    @Published var input = ""
    @Published private(set) var statusText = ""
    @Published private(set) var isStreaming = false

    @Published private(set) var baseUrl = ""
    @Published private(set) var model = ""
    @Published private(set) var apiKey = ""
    @Published private(set) var systemPrompt = ""
    @Published private(set) var presets: [AiPreset] = []
    @Published private(set) var activeID: UUID?
    @Published private(set) var storageError: String?
    private var requestID = UUID()

    static let defaultPrompt = """
你是「道闸遥控」App 里的调试助手，服务对象是设备所有者本人。你只帮忙做这几类事：蓝牙广播识别（服务 UUID、厂商数据、RSSI 判断）、GATT 特征排查（哪个特征能写、写入方式对不对）、核对设备厂家提供的配置、连接稳定性与靠近自动开闸参数调优。
边界：只针对用户自己的设备；不提供破解、伪造、干扰或控制他人设备的做法，遇到这类请求直接拒绝并说明原因。
回答用简体中文，先给结论，再给 1-3 条可执行步骤，尽量短，必要时用列表。
"""

    private enum Key {
        static let presets = "blegate.ai.presets"
        static let active = "blegate.ai.active"
        static let baseUrl = "blegate.ai.baseUrl"
        static let model = "blegate.ai.model"
        static let prompt = "blegate.ai.prompt"
        static let apiAccount = "ai.apiKey"
    }

    private let client = AiClient()
    private let defaults = UserDefaults.standard
    private weak var gate: GateModel?

    init() {
        systemPrompt = defaults.string(forKey: Key.prompt) ?? Self.defaultPrompt
        loadPresets()
    }

    // MARK: - 迁移和切换。空数组表示已删除全部预设，避免重新迁移。

    func loadPresets() {
        storageError = nil
        if let data = defaults.data(forKey: Key.presets) {
            guard let saved = try? JSONDecoder().decode([AiPreset].self, from: data) else {
                storageError = "预设读取失败，已保留原始数据。"; return
            }
            presets = saved
        } else {
            guard let old = Keychain.get(account: Key.apiAccount) else {
                storageError = "暂时无法读取旧密钥，请解锁后重试。"; return
            }
            let url = defaults.string(forKey: Key.baseUrl) ?? ""
            let modelName = defaults.string(forKey: Key.model) ?? ""
            if !url.isEmpty || !modelName.isEmpty || !old.isEmpty {
                let first = AiPreset(name: "默认中转站", baseUrl: AiClient.clean(url), model: modelName)
                guard old.isEmpty || Keychain.set(old, account: first.account) else {
                    storageError = "密钥迁移失败，旧设置已保留，请重试。"; return
                }
                presets = [first]
            }
            persist()
        }
        let active = defaults.string(forKey: Key.active)
        activate(presets.first { $0.id.uuidString == active } ?? presets.first)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: Key.presets) }
    }

    func activate(_ preset: AiPreset?) {
        var secret: String? = ""
        if let preset = preset { secret = Keychain.get(account: preset.account) }
        guard let value = secret else { storageError = "无法读取密钥，请解锁后重试。"; return }
        if activeID != preset?.id || baseUrl != (preset?.baseUrl ?? "") || apiKey != value || model != (preset?.model ?? "") {
            clear()
            input = ""
        }
        activeID = preset?.id
        defaults.set(activeID?.uuidString, forKey: Key.active)
        baseUrl = preset?.baseUrl ?? ""
        model = preset?.model ?? ""
        apiKey = value
        statusText = isConfigured ? "就绪" : "请点「设置」配置中转站"
    }

    func save(_ preset: AiPreset, key: String, prompt: String) -> String? {
        guard storageError == nil else { return storageError }
        guard !preset.name.isEmpty else { return "请填写预设名称" }
        if let issue = AiClient.validate(preset, key: key) { return issue }
        guard ![preset.name, preset.baseUrl, preset.model, prompt].contains(where: { $0.contains(key) }) else {
            return "密钥只能填写在 API Key 栏中"
        }
        guard Keychain.set(key, account: preset.account) else { return "密钥保存失败，请解锁后重试" }
        if let index = presets.firstIndex(where: { $0.id == preset.id }) { presets[index] = preset }
        else { presets.append(preset) }
        persist()
        systemPrompt = prompt
        defaults.set(prompt, forKey: Key.prompt)
        activate(preset)
        return storageError
    }

    func delete(_ preset: AiPreset) {
        guard Keychain.remove(account: preset.account) else { storageError = "密钥删除失败，请解锁后重试。"; return }
        presets.removeAll { $0.id == preset.id }
        persist()
        if activeID == preset.id { activate(nil); activate(presets.first) }
    }

    func key(for preset: AiPreset) -> String { Keychain.get(account: preset.account) ?? "" }

    func attach(_ gate: GateModel) {
        self.gate = gate
    }

    var isConfigured: Bool {
        AiClient.validate(AiPreset(name: "", baseUrl: baseUrl, model: model), key: apiKey) == nil
    }

    var endpointPreview: String {
        AiClient.endpoint(from: baseUrl)?.absoluteString ?? "（地址无效）"
    }

    // MARK: - 对话

    func clear() {
        requestID = UUID()
        client.cancel()
        isStreaming = false
        messages.removeAll()
        statusText = isConfigured ? "就绪" : "请点「设置」配置中转站"
    }

    func cancel() {
        requestID = UUID()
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
            statusText = "请点「设置」检查中转站、模型和密钥"
            return
        }
        messages.append(AiMessage(role: .user, text: text))
        requestAnswer()
    }

    private func requestAnswer() {
        messages.append(AiMessage(role: .assistant, text: ""))
        isStreaming = true
        statusText = "正在请求…"

        let request = UUID()
        requestID = request
        client.stream(
            config: AiConfig(baseUrl: baseUrl, model: model, apiKey: apiKey),
            systemPrompt: systemPrompt,
            messages: Array(messages.dropLast()),
            onDelta: { [weak self] delta in
                guard let self = self, self.requestID == request, !self.messages.isEmpty else { return }
                let index = self.messages.count - 1
                var message = self.messages[index]
                message.text += delta
                self.messages[index] = message
            },
            onDone: { [weak self] in
                guard let self = self, self.requestID == request else { return }
                self.isStreaming = false
                self.statusText = self.messages.last?.text.isEmpty == false ? "完成" : "接口没有返回内容"
            },
            onError: { [weak self] message in
                guard let self = self, self.requestID == request else { return }
                self.isStreaming = false
                self.statusText = message
            }
        )
    }
}
