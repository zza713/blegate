import Foundation

/// OpenAI 兼容接口客户端：POST {baseUrl}/responses，stream = true，按 SSE 逐段回包。
/// 只对接大哥自己的中转站；baseUrl / model / key 全在 App 设置里填，代码里没有任何硬编码密钥。
final class AiClient {

    /// 带一个浏览器 UA，避免中转站前面的 Cloudflare 直接拒绝（与安卓版一致）。
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.2 Mobile/15E148 Safari/604.1"

    private let session: URLSession
    private var task: Task<Void, Never>?

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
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
                    let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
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
                        await MainActor.run { onError("接口报错：\(message)") }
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

    /// baseUrl 末尾补 /responses，去掉多余的斜杠。
    static func endpoint(from baseUrl: String) -> URL? {
        var text = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text + "/responses")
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
