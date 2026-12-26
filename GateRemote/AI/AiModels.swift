import Foundation

/// 聊天角色。
enum AiRole: String {
    case user
    case assistant
}

/// 一条对话消息。
struct AiMessage: Identifiable {
    let id = UUID()
    let role: AiRole
    var text: String
}

/// AI 连接配置。
/// apiKey 默认留空，由用户在设置里填；只存进 Keychain，不写进代码、不回传聊天。
struct AiConfig {
    var baseUrl: String
    var model: String
    var apiKey: String
}

// MARK: - 仅持久化公开字段

struct AiPreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var baseUrl: String
    var model: String
    var account: String { "ai.preset.\(id.uuidString)" }
}
