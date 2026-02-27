import Foundation

// MARK: - AI Chat Service

/// 高层次的 AI 聊天服务，封装 Provider 管理
actor AIChatService {
    static let shared = AIChatService()
    
    private var activeProvider: (any AIProvider)?
    private var currentAgent: Agent?
    
    // MARK: - Agent Management
    
    /// 设置当前 Agent
    func setAgent(_ agent: Agent) async {
        self.currentAgent = agent
        
        // 根据 Agent 配置创建或获取 Provider
        let factory = AIProviderFactory.shared
        
        // 检查是否有对应的 Provider 配置
        let configs = await factory.getConfigurations()
        let matchingConfig = configs.first { config in
            config.providerType == agent.providerType && config.isEnabled
        }
        
        if let config = matchingConfig {
            activeProvider = await factory.provider(for: config)
        } else {
            // 创建临时配置
            let tempConfig = AIProviderConfiguration(
                providerType: agent.providerType,
                name: agent.name,
                apiKey: nil, // 需要在设置中配置
                baseURL: agent.webhookURL,
                defaultModel: agent.model,
                defaultTemperature: agent.temperature,
                isEnabled: true
            )
            activeProvider = factory.createProvider(for: tempConfig)
        }
    }
    
    /// 发送消息
    func sendMessage(_ content: String) async throws -> AIResponse {
        guard let provider = activeProvider else {
            throw AIError.needsConfiguration
        }
        
        guard let agent = currentAgent else {
            throw AIError.needsConfiguration
        }
        
        // 构建消息历史（简化版，实际应该传入完整上下文）
        let messages: [AIMessage] = [
            AIMessage(role: .system, content: agent.systemPrompt ?? "You are a helpful assistant."),
            AIMessage(role: .user, content: content)
        ]
        
        let request = AIRequest(
            messages: messages,
            model: agent.model,
            temperature: agent.temperature,
            maxTokens: agent.maxTokens
        )
        
        return try await provider.sendMessage(request)
    }
    
    /// 流式发送消息
    func sendMessageStream(_ content: String) async throws -> AsyncThrowingStream<AIStreamEvent, Error> {
        guard let provider = activeProvider else {
            throw AIError.needsConfiguration
        }
        
        guard let agent = currentAgent else {
            throw AIError.needsConfiguration
        }
        
        let messages: [AIMessage] = [
            AIMessage(role: .system, content: agent.systemPrompt ?? "You are a helpful assistant."),
            AIMessage(role: .user, content: content)
        ]
        
        let request = AIRequest(
            messages: messages,
            model: agent.model,
            temperature: agent.temperature,
            maxTokens: agent.maxTokens
        )
        
        return provider.sendMessageStream(request)
    }
    
    /// 验证当前 Agent 配置
    func validateCurrentAgent() async -> ValidationResult {
        guard let provider = activeProvider else {
            return .needsConfiguration
        }
        
        return await provider.validateConfiguration()
    }
    
    /// 清除当前 Agent
    func clearAgent() {
        activeProvider = nil
        currentAgent = nil
    }
}

// MARK: - Usage Example

/*
使用示例：

// 1. 配置 Provider（在 App 启动时）
let kimiConfig = AIProviderConfiguration(
    providerType: .kimi,
    name: "Kimi",
    apiKey: "your-api-key",
    defaultModel: "moonshot-v1-8k"
)
await AIProviderFactory.shared.addConfiguration(kimiConfig)

// 2. 创建 Agent
let agent = Agent.kimi(
    name: "Kimi 助手",
    model: "moonshot-v1-32k",
    systemPrompt: "你是一个专业的编程助手。"
)

// 3. 设置当前 Agent
await AIChatService.shared.setAgent(agent)

// 4. 发送消息
let response = try await AIChatService.shared.sendMessage("Swift 中的 async/await 怎么用？")
print(response.content)

// 5. 流式响应（打字机效果）
let stream = try await AIChatService.shared.sendMessageStream("写一个冒泡排序")
for try await event in stream {
    switch event {
    case .content(let text):
        print(text, terminator: "")
    case .finish:
        print("\n[完成]")
    case .error(let error):
        print("错误: \(error)")
    default:
        break
    }
}
*/
