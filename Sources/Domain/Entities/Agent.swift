import Foundation

// MARK: - Agent

/// AI Agent 配置（绑定到 OpenClaw 实例）
struct Agent: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    var name: String
    var avatar: AvatarConfig
    let instanceId: UUID                 // 所属 OpenClaw 实例
    var model: String                    // 使用的模型（如"kimi-k2.5"）
    var systemPrompt: String?            // 系统提示词
    var skills: [Skill]                  // 该 Agent 可用的技能
    var isOnline: Bool
    var lastSeen: Date?
    var capabilities: [Capability]
    var temperature: Double               // 温度参数
    var maxTokens: Int                    // 最大令牌数
    var createdAt: Date
    var updatedAt: Date
    
    init(
        id: UUID = UUID(),
        name: String,
        avatar: AvatarConfig = .default,
        instanceId: UUID,
        model: String = "kimi-k2.5",
        systemPrompt: String? = nil,
        skills: [Skill] = [],
        isOnline: Bool = false,
        lastSeen: Date? = nil,
        capabilities: [Capability] = [.text],
        temperature: Double = 0.7,
        maxTokens: Int = 2000,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.instanceId = instanceId
        self.model = model
        self.systemPrompt = systemPrompt
        self.skills = skills
        self.isOnline = isOnline
        self.lastSeen = lastSeen
        self.capabilities = capabilities
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Avatar Config

struct AvatarConfig: Codable, Sendable, Hashable {
    var type: AvatarType
    var emoji: String
    var gradient: [String]
    
    static let `default` = AvatarConfig(
        type: .emoji,
        emoji: "🤖",
        gradient: ["#667eea", "#764ba2"]
    )
    
    var gradientColors: [String] {
        gradient
    }
}

enum AvatarType: String, Codable, Sendable, CaseIterable {
    case emoji
    case image
}

// MARK: - Skill

struct Skill: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let parameters: [SkillParameter]
    let requiresApproval: Bool
    let dangerous: Bool  // 是否涉及文件操作、网络等
    let timeout: TimeInterval
    
    init(
        id: String? = nil,
        name: String,
        description: String,
        parameters: [SkillParameter] = [],
        requiresApproval: Bool = false,
        dangerous: Bool = false,
        timeout: TimeInterval = 30.0
    ) {
        self.id = id ?? "\(name)_\(UUID().uuidString.prefix(8))"
        self.name = name
        self.description = description
        self.parameters = parameters
        self.requiresApproval = requiresApproval
        self.dangerous = dangerous
        self.timeout = timeout
    }
}

// MARK: - Skill Parameter

struct SkillParameter: Codable, Sendable, Hashable {
    let name: String
    let type: ParameterType
    let description: String
    let required: Bool
    let defaultValue: String?
    
    init(
        name: String,
        type: ParameterType,
        description: String,
        required: Bool = false,
        defaultValue: String? = nil
    ) {
        self.name = name
        self.type = type
        self.description = description
        self.required = required
        self.defaultValue = defaultValue
    }
}

// MARK: - Parameter Type

enum ParameterType: Codable, Sendable, Hashable {
    case string
    case number
    case boolean
    case file
    case enum_(values: [String])
    
    enum CodingKeys: String, CodingKey {
        case type
        case values
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string:
            try container.encode("string", forKey: .type)
        case .number:
            try container.encode("number", forKey: .type)
        case .boolean:
            try container.encode("boolean", forKey: .type)
        case .file:
            try container.encode("file", forKey: .type)
        case .enum_(let values):
            try container.encode("enum", forKey: .type)
            try container.encode(values, forKey: .values)
        }
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "string": self = .string
        case "number": self = .number
        case "boolean": self = .boolean
        case "file": self = .file
        case "enum":
            let values = try container.decode([String].self, forKey: .values)
            self = .enum_(values: values)
        default:
            self = .string
        }
    }
    
    var displayName: String {
        switch self {
        case .string: return "字符串"
        case .number: return "数字"
        case .boolean: return "布尔值"
        case .file: return "文件"
        case .enum_: return "枚举"
        }
    }
}

// MARK: - Capability

enum Capability: String, Codable, Sendable, CaseIterable {
    case text
    case voice
    case image
    case code
    case markdown
    case file
    
    var displayName: String {
        switch self {
        case .text: return "文本"
        case .voice: return "语音"
        case .image: return "图片"
        case .code: return "代码"
        case .markdown: return "Markdown"
        case .file: return "文件"
        }
    }
    
    var icon: String {
        switch self {
        case .text: return "text.bubble"
        case .voice: return "mic"
        case .image: return "photo"
        case .code: return "code"
        case .markdown: return "doc.text"
        case .file: return "doc"
        }
    }
}
