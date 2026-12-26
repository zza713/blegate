import Foundation

/// OpenAI 兼容接口客户端：POST {baseUrl}/responses，stream = true，按 SSE 逐段回包。
/// 只对接大哥自己的中转站；baseUrl / model / key 全在 App 设置里填，代码里没有任何硬编码密钥。
final class AiClient {

    /// 带一个浏览器 UA，避免中转站前面的 Cloudflare 直接拒绝（与安卓版一致）。
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.2 Mobile/15E148 Safari/604.1"

    private let session: URLSession
    private var task: Task<Void, Never>?

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: RelayDelegate(), delegateQueue: nil)
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    /// 流式请求。回调都在主线程上执行。
    func stream(config: AiConfig,
                systemPrompt: String,
                messages: [AiMessage],
                onDelta: @escaping (String) -> Void,
                onDone: @escaping () -> Void,
                onError: @escaping (String) -> Void) {

        cancel()

        guard let url = AiClient.endpoint(from: config.baseUrl) else {
            onError("接口地址无效：\(config.baseUrl)")
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue(AiClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONSerialization.data(withJSONObject: AiClient.requestBody(config: config,
                                                                                           systemPrompt: systemPrompt,
                                                                                           messages: messages))

        let session = self.session
        task = Task {
            do {
                let (bytes, response) = try await session.bytes(for: request)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

                if statusCode != 200 {
                    var body = ""
                    for try await line in bytes.lines {
                        body += line
                        if body.count > 500 { break }
                    }
                    let detail = body.replacingOccurrences(of: config.apiKey, with: "[已隐藏]").trimmingCharacters(in: .whitespacesAndNewlines)
                    await MainActor.run {
                        onError("接口返回 HTTP \(statusCode)：\(detail.isEmpty ? "无响应内容" : detail)")
                    }
                    return
                }

                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if payload.isEmpty { continue }
                    if payload == "[DONE]" { break }
                    guard let data = payload.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                    if let error = object["error"] as? [String: Any],
                       let message = error["message"] as? String {
                        await MainActor.run { onError("接口报错：" + message.replacingOccurrences(of: config.apiKey, with: "[已隐藏]")) }
                        return
                    }

                    if let delta = AiClient.extractDelta(object), !delta.isEmpty {
                        await MainActor.run { onDelta(delta) }
                    }
                }

                await MainActor.run { onDone() }
            } catch is CancellationError {
                // 用户主动取消，不算错误
            } catch {
                await MainActor.run { onError("请求失败：\(error.localizedDescription)") }
            }
        }
    }

    // MARK: - 内部工具

    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    static func endpoint(from baseUrl: String) -> URL? {
        let text = clean(baseUrl)
        guard !text.contains(where: { $0.isWhitespace }),
              let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              ["https", "http"].contains(scheme), parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let url = parts.url else { return nil }
        return url.appendingPathComponent("responses")
    }

    static func validate(_ preset: AiPreset, key: String) -> String? {
        guard endpoint(from: preset.baseUrl) != nil else { return "请填写以 http:// 或 https:// 开头的地址，不含账号、查询参数或片段" }
        guard !preset.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "请填写模型名" }
        guard !key.isEmpty, !key.contains(where: { $0.isWhitespace || $0.isNewline }) else { return "请填写有效的 API Key，不能包含空格或换行" }
        return nil
    }

    // MARK: - 仅检查草稿中的模型列表，不发送聊天内容

    static func test(_ preset: AiPreset, key: String) async -> String {
        if let issue = validate(preset, key: key) { return issue }
        guard let endpoint = endpoint(from: preset.baseUrl) else { return "地址无效" }
        var request = URLRequest(url: endpoint.deletingLastPathComponent().appendingPathComponent("models"), timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: RelayDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return "连接失败：没有收到 HTTP 响应" }
            let code = http.statusCode
            guard data.count <= 4_194_304 else { return "HTTP \(code)：模型列表过大，请核对地址" }
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            guard (200...299).contains(code), let models = object?["data"] as? [[String: Any]] else {
                let error = object?["error"] as? [String: Any]
                let raw = (error?["message"] as? String) ?? (object?["message"] as? String) ?? String(decoding: data, as: UTF8.self)
                let summary = raw.replacingOccurrences(of: key, with: "[已隐藏]").trimmingCharacters(in: .whitespacesAndNewlines)
                let hint = [404, 405, 501].contains(code) || (200...299).contains(code) ? "；如不支持模型列表，请保存后在 AI 页发一条 hi 测试" : ""
                return "连接失败 HTTP \(code)：\(summary.isEmpty ? "无响应内容" : String(summary.prefix(120)))\(hint)"
            }
            let found = models.contains { ($0["id"] as? String) == preset.model }
            return "连接成功 HTTP \(code) · 共 \(models.count) 个模型 · " + (found ? "已找到所选模型" : "列表中未找到所选模型，请核对")
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            return "iOS 阻止了明文请求，请改用 HTTPS。"
        } catch { return "连接失败：\(error.localizedDescription)" }
    }

    static func requestBody(config: AiConfig, systemPrompt: String, messages: [AiMessage]) -> [String: Any] {
        let input: [[String: Any]] = messages.map { message in
            [
                "role": message.role.rawValue,
                "content": message.text
            ]
        }

        var body: [String: Any] = [
            "model": config.model,
            "stream": true,
            "input": input
        ]

        let prompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty {
            body["instructions"] = prompt
        }
        return body
    }

    /// 从一条 SSE 事件里取出增量文本（兼容 Responses 与 Chat Completions 两种写法）。
    static func extractDelta(_ object: [String: Any]) -> String? {
        if let type = object["type"] as? String {
            switch type {
            case "response.output_text.delta", "response.refusal.delta":
                return object["delta"] as? String
            default:
                break
            }
        }

        if let choices = object["choices"] as? [[String: Any]],
           let delta = choices.first?["delta"] as? [String: Any],
           let content = delta["content"] as? String {
            return content
        }

        return nil
    }
}

/// 不跟随中转站的自动跳转，避免密钥或对话转发到其他地址。
private final class RelayDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
