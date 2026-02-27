import Foundation

// MARK: - AI Provider Factory

/// AI Provider 工厂，管理所有 AI 服务提供商
actor AIProviderFactory {
    static let shared = AIProviderFactory()
    
    private var providers: [String: any AIProvider] = [:]
    private var configurations: [AIProviderConfiguration] = []
    
    // MARK: - Provider Management
    
    /// 创建 Provider 实例
    func createProvider(for configuration: AIProviderConfiguration) -> any AIProvider {
        switch configuration.providerType {
        case .kimi:
            return KimiProvider(configuration: configuration)
        case .openAI:
            // TODO: 实现 OpenAIProvider
            return KimiProvider(configuration: configuration) // 临时使用 Kimi 作为 fallback
        case .claude:
            // TODO: 实现 ClaudeProvider
            return KimiProvider(configuration: configuration)
        case .azureOpenAI:
            // TODO: 实现 AzureOpenAIProvider
            return KimiProvider(configuration: configuration)
        case .openClaw:
            return OpenClawProvider(configuration: configuration)
        case .customWebhook:
            return CustomWebhookProvider(configuration: configuration)
        case .localLLM:
            // TODO: 实现 LocalLLMProvider
            return KimiProvider(configuration: configuration)
        }
    }
    
    /// 获取或创建 Provider
    func provider(for configuration: AIProviderConfiguration) -> any AIProvider {
        let key = configuration.id.uuidString
        
        if let existingProvider = providers[key] {
            return existingProvider
        }
        
        let newProvider = createProvider(for: configuration)
        providers[key] = newProvider
        return newProvider
    }
    
    /// 移除 Provider
    func removeProvider(for configurationId: UUID) {
        providers.removeValue(forKey: configurationId.uuidString)
    }
    
    /// 清除所有 Provider
    func clearProviders() {
        providers.removeAll()
    }
    
    // MARK: - Configuration Management
    
    /// 保存配置列表
    func saveConfigurations(_ configs: [AIProviderConfiguration]) {
        self.configurations = configs
        // TODO: 持久化到本地存储
    }
    
    /// 获取所有配置
    func getConfigurations() -> [AIProviderConfiguration] {
        return configurations
    }
    
    /// 获取启用的配置
    func getEnabledConfigurations() -> [AIProviderConfiguration] {
        return configurations.filter { $0.isEnabled }
    }
    
    /// 添加配置
    func addConfiguration(_ config: AIProviderConfiguration) {
        configurations.append(config)
        // TODO: 持久化
    }
    
    /// 更新配置
    func updateConfiguration(_ config: AIProviderConfiguration) {
        if let index = configurations.firstIndex(where: { $0.id == config.id }) {
            configurations[index] = config
            // 清除旧的 Provider 实例，下次会重新创建
            removeProvider(for: config.id)
        }
    }
    
    /// 删除配置
    func deleteConfiguration(id: UUID) {
        configurations.removeAll { $0.id == id }
        removeProvider(for: id)
    }
    
    // MARK: - Default Configurations
    
    /// 获取默认配置模板
    func getDefaultConfiguration(for type: AIProviderType) -> AIProviderConfiguration {
        let defaultModel: String
        
        switch type {
        case .kimi:
            defaultModel = "moonshot-v1-8k"
        case .openAI:
            defaultModel = "gpt-4"
        case .claude:
            defaultModel = "claude-3-sonnet-20240229"
        case .azureOpenAI:
            defaultModel = "gpt-4"
        case .customWebhook:
            defaultModel = "default"
        case .localLLM:
            defaultModel = "llama2"
        }
        
        return AIProviderConfiguration(
            providerType: type,
            name: type.displayName,
            apiKey: nil,
            baseURL: type.defaultBaseURL.isEmpty ? nil : type.defaultBaseURL,
            defaultModel: defaultModel,
            defaultTemperature: 0.7,
            isEnabled: true
        )
    }
}

// MARK: - Custom Webhook Provider

/// 自定义 Webhook Provider（兼容旧版 Agent webhook 配置）
actor CustomWebhookProvider: AIProvider {
    static let identifier = "custom_webhook"
    static let displayName = "Custom Webhook"
    
    static var supportedModels: [AIModel] {
        [AIModel(
            id: "default",
            name: "Default",
            description: "使用自定义 Webhook 端点",
            maxTokens: Int.max,
            capabilities: [.text, .markdown]
        )]
    }
    
    private let configuration: AIProviderConfiguration
    private let session: URLSession
    
    init(configuration: AIProviderConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }
    
    func sendMessage(_ request: AIRequest) async throws -> AIResponse {
        guard let baseURL = configuration.baseURL, !baseURL.isEmpty else {
            throw AIError.needsConfiguration
        }
        
        let url = URL(string: "\(baseURL)/chat")!
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        if let apiKey = configuration.apiKey {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        
        configuration.customHeaders?.forEach { key, value in
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        
        // 构建自定义 Webhook 请求格式
        let webhookRequest = CustomWebhookRequest(
            messages: request.messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            model: request.model,
            systemPrompt: request.systemPrompt
        )
        
        urlRequest.httpBody = try JSONEncoder().encode(webhookRequest)
        
        let (data, response) = try await session.data(for: urlRequest)
        
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw AIError.serverError("Webhook request failed")
        }
        
        // 尝试解析标准格式
        if let webhookResponse = try? JSONDecoder().decode(CustomWebhookResponse.self, from: data) {
            return AIResponse(
                id: webhookResponse.id ?? UUID().uuidString,
                content: webhookResponse.content ?? "",
                model: request.model,
                usage: nil,
                finishReason: .stop
            )
        }
        
        // 如果解析失败，将原始响应作为内容返回
        if let string = String(data: data, encoding: .utf8) {
            return AIResponse(
                id: UUID().uuidString,
                content: string,
                model: request.model,
                usage: nil,
                finishReason: .stop
            )
        }
        
        throw AIError.decodingError
    }
    
    func sendMessageStream(_ request: AIRequest) -> AsyncThrowingStream<AIStreamEvent, Error> {
        // Webhook 暂不支持流式响应
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let response = try await sendMessage(request)
                    continuation.yield(.content(response.content))
                    continuation.yield(.finish(.stop))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    func validateConfiguration() async -> ValidationResult {
        guard let baseURL = configuration.baseURL, !baseURL.isEmpty else {
            return .needsConfiguration
        }
        
        // 尝试发送一个简单的验证请求
        let testRequest = AIRequest(
            messages: [AIMessage(role: .user, content: "Hi")],
            model: "default",
            maxTokens: 5
        )
        
        do {
            _ = try await sendMessage(testRequest)
            return .valid
        } catch {
            return .invalid(error.localizedDescription)
        }
    }
}

// MARK: - Custom Webhook Models

private struct CustomWebhookRequest: Codable {
    let messages: [[String: String]]
    let model: String
    let systemPrompt: String?
}

private struct CustomWebhookResponse: Codable {
    let id: String?
    let content: String?
    let error: String?
}
