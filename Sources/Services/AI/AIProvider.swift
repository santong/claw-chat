import Foundation

// MARK: - AI Provider Protocol

/// AI 服务提供商协议
protocol AIProvider: Actor {
    /// Provider 唯一标识
    static var identifier: String { get }
    
    /// Provider 显示名称
    static var displayName: String { get }
    
    /// 支持的模型列表
    static var supportedModels: [AIModel] { get }
    
    /// 发送聊天请求
    func sendMessage(_ request: AIRequest) async throws -> AIResponse
    
    /// 流式响应（支持打字机效果）
    func sendMessageStream(_ request: AIRequest) -> AsyncThrowingStream<AIStreamEvent, Error>
    
    /// 验证配置是否有效
    func validateConfiguration() async -> ValidationResult
}

// MARK: - Request/Response Models

struct AIRequest: Codable, Sendable {
    let messages: [AIMessage]
    let model: String
    let temperature: Double?
    let maxTokens: Int?
    let systemPrompt: String?
    
    init(
        messages: [AIMessage],
        model: String,
        temperature: Double? = 0.7,
        maxTokens: Int? = nil,
        systemPrompt: String? = nil
    ) {
        self.messages = messages
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.systemPrompt = systemPrompt
    }
}

struct AIMessage: Codable, Sendable {
    let role: MessageRole
    let content: String
    
    enum MessageRole: String, Codable, Sendable {
        case system
        case user
        case assistant
    }
}

struct AIResponse: Codable, Sendable {
    let id: String
    let content: String
    let model: String
    let usage: TokenUsage?
    let finishReason: FinishReason?
    
    struct TokenUsage: Codable, Sendable {
        let promptTokens: Int
        let completionTokens: Int
        let totalTokens: Int
    }
    
    enum FinishReason: String, Codable, Sendable {
        case stop
        case length
        case contentFilter
        case toolCalls
    }
}

enum AIStreamEvent: Sendable {
    case content(String)      // 新增文本内容
    case usage(TokenUsage)    // Token 使用统计
    case finish(FinishReason) // 结束原因
    case error(AIError)       // 错误
}

// MARK: - Models

struct AIModel: Identifiable, Codable, Sendable, Hashable {
    let id: String
    let name: String
    let description: String
    let maxTokens: Int
    let capabilities: [Capability]
    
    static let kimiMoonshotV1 = AIModel(
        id: "moonshot-v1-8k",
        name: "Kimi Moonshot V1",
        description: "Kimi 8K 上下文模型",
        maxTokens: 8192,
        capabilities: [.text, .markdown, .code]
    )
    
    static let kimiMoonshotV132K = AIModel(
        id: "moonshot-v1-32k",
        name: "Kimi Moonshot V1 32K",
        description: "Kimi 32K 上下文模型",
        maxTokens: 32768,
        capabilities: [.text, .markdown, .code, .longContext]
    )
    
    static let gpt4 = AIModel(
        id: "gpt-4",
        name: "GPT-4",
        description: "OpenAI GPT-4",
        maxTokens: 8192,
        capabilities: [.text, .markdown, .code]
    )
    
    static let claude3Sonnet = AIModel(
        id: "claude-3-sonnet-20240229",
        name: "Claude 3 Sonnet",
        description: "Anthropic Claude 3 Sonnet",
        maxTokens: 200000,
        capabilities: [.text, .markdown, .code, .image, .longContext]
    )
}

// MARK: - Configuration

struct AIProviderConfiguration: Codable, Sendable, Identifiable {
    let id: UUID
    var providerType: AIProviderType
    var name: String
    var apiKey: String?          // 加密存储
    var baseURL: String?
    var defaultModel: String
    var defaultTemperature: Double
    var customHeaders: [String: String]?
    var isEnabled: Bool
    
    init(
        id: UUID = UUID(),
        providerType: AIProviderType,
        name: String,
        apiKey: String? = nil,
        baseURL: String? = nil,
        defaultModel: String,
        defaultTemperature: Double = 0.7,
        customHeaders: [String: String]? = nil,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.providerType = providerType
        self.name = name
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.defaultModel = defaultModel
        self.defaultTemperature = defaultTemperature
        self.customHeaders = customHeaders
        self.isEnabled = isEnabled
    }
}

// AIProviderType is defined in Domain/Entities/Message.swift

enum ValidationResult: Sendable {
    case valid
    case invalid(String)
    case needsConfiguration
}

enum AIError: LocalizedError, Sendable {
    case invalidAPIKey
    case rateLimited(retryAfter: TimeInterval?)
    case insufficientQuota
    case modelNotAvailable
    case contextLengthExceeded
    case serverError(String)
    case networkError(Error)
    case decodingError
    case unknown(String)
    
    var errorDescription: String? {
        switch self {
        case .invalidAPIKey:
            return "API Key 无效或已过期"
        case .rateLimited(let retryAfter):
            if let seconds = retryAfter {
                return "请求过于频繁，请 \(Int(seconds)) 秒后再试"
            }
            return "请求过于频繁，请稍后再试"
        case .insufficientQuota:
            return "API 配额不足，请检查账户余额"
        case .modelNotAvailable:
            return "所选模型不可用"
        case .contextLengthExceeded:
            return "上下文长度超过模型限制"
        case .serverError(let msg):
            return "服务器错误: \(msg)"
        case .networkError(let error):
            return "网络错误: \(error.localizedDescription)"
        case .decodingError:
            return "响应解析失败"
        case .unknown(let msg):
            return "未知错误: \(msg)"
        }
    }
}

// MARK: - Capability Extensions

extension Capability {
    static let longContext = Capability(rawValue: "long_context")
}
