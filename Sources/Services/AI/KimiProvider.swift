import Foundation

// MARK: - Kimi AI Provider

/// Kimi (Moonshot) AI 服务提供商实现
actor KimiProvider: AIProvider {
    static let identifier = "kimi"
    static let displayName = "Kimi (Moonshot)"
    
    static var supportedModels: [AIModel] {
        [
            AIModel(
                id: "moonshot-v1-8k",
                name: "Moonshot V1 8K",
                description: "支持 8K 上下文，适合日常对话",
                maxTokens: 8192,
                capabilities: [.text, .markdown, .code]
            ),
            AIModel(
                id: "moonshot-v1-32k",
                name: "Moonshot V1 32K",
                description: "支持 32K 上下文，适合长文档处理",
                maxTokens: 32768,
                capabilities: [.text, .markdown, .code, .longContext]
            ),
            AIModel(
                id: "moonshot-v1-128k",
                name: "Moonshot V1 128K",
                description: "支持 128K 上下文，适合超长文档分析",
                maxTokens: 131072,
                capabilities: [.text, .markdown, .code, .longContext]
            )
        ]
    }
    
    private let configuration: AIProviderConfiguration
    private let session: URLSession
    
    init(configuration: AIProviderConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }
    
    // MARK: - Send Message
    
    func sendMessage(_ request: AIRequest) async throws -> AIResponse {
        guard let apiKey = configuration.apiKey, !apiKey.isEmpty else {
            throw AIError.invalidAPIKey
        }
        
        let url = URL(string: "\(configuration.baseURL ?? AIProviderType.kimi.defaultBaseURL)/chat/completions")!
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        
        // 添加自定义 Headers
        configuration.customHeaders?.forEach { key, value in
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        
        // 构建请求体
        let requestBody = KimiRequest(
            model: request.model,
            messages: request.messages.map { KimiMessage(role: $0.role.rawValue, content: $0.content) },
            temperature: request.temperature,
            max_tokens: request.maxTokens
        )
        
        urlRequest.httpBody = try JSONEncoder().encode(requestBody)
        
        let (data, response) = try await session.data(for: urlRequest)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIError.networkError(URLError(.badServerResponse))
        }
        
        // 处理 HTTP 错误
        if httpResponse.statusCode != 200 {
            if let errorResponse = try? JSONDecoder().decode(KimiErrorResponse.self, from: data) {
                throw mapKimiError(errorResponse, statusCode: httpResponse.statusCode)
            }
            throw AIError.serverError("HTTP \(httpResponse.statusCode)")
        }
        
        do {
            let kimiResponse = try JSONDecoder().decode(KimiResponse.self, from: data)
            return mapToAIResponse(kimiResponse)
        } catch {
            throw AIError.decodingError
        }
    }
    
    // MARK: - Stream Message
    
    func sendMessageStream(_ request: AIRequest) -> AsyncThrowingStream<AIStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                guard let apiKey = self.configuration.apiKey, !apiKey.isEmpty else {
                    continuation.finish(throwing: AIError.invalidAPIKey)
                    return
                }
                
                let url = URL(string: "\(self.configuration.baseURL ?? AIProviderType.kimi.defaultBaseURL)/chat/completions")!
                
                var urlRequest = URLRequest(url: url)
                urlRequest.httpMethod = "POST"
                urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                
                // 请求流式响应
                let requestBody = KimiRequest(
                    model: request.model,
                    messages: request.messages.map { KimiMessage(role: $0.role.rawValue, content: $0.content) },
                    temperature: request.temperature,
                    max_tokens: request.maxTokens,
                    stream: true
                )
                
                urlRequest.httpBody = try? JSONEncoder().encode(requestBody)
                
                do {
                    let (bytes, response) = try await self.session.bytes(for: urlRequest)
                    
                    guard let httpResponse = response as? HTTPURLResponse,
                          httpResponse.statusCode == 200 else {
                        continuation.finish(throwing: AIError.serverError("Stream request failed"))
                        return
                    }
                    
                    var accumulatedContent = ""
                    
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data: ") else { continue }
                        
                        let jsonString = String(line.dropFirst(6))
                        
                        if jsonString == "[DONE]" {
                            continuation.yield(.finish(.stop))
                            break
                        }
                        
                        guard let data = jsonString.data(using: .utf8),
                              let chunk = try? JSONDecoder().decode(KimiStreamChunk.self, from: data) else {
                            continue
                        }
                        
                        if let delta = chunk.choices?.first?.delta?.content {
                            accumulatedContent += delta
                            continuation.yield(.content(delta))
                        }
                        
                        if let usage = chunk.usage {
                            continuation.yield(.usage(AIResponse.TokenUsage(
                                promptTokens: usage.prompt_tokens,
                                completionTokens: usage.completion_tokens,
                                totalTokens: usage.total_tokens
                            )))
                        }
                    }
                    
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
    
    // MARK: - Validation
    
    func validateConfiguration() async -> ValidationResult {
        guard let apiKey = configuration.apiKey, !apiKey.isEmpty else {
            return .needsConfiguration
        }
        
        // 发送一个简单的验证请求
        let testRequest = AIRequest(
            messages: [AIMessage(role: .user, content: "Hello")],
            model: configuration.defaultModel,
            maxTokens: 5
        )
        
        do {
            _ = try await sendMessage(testRequest)
            return .valid
        } catch let error as AIError {
            switch error {
            case .invalidAPIKey:
                return .invalid("API Key 无效")
            case .insufficientQuota:
                return .invalid("账户余额不足")
            default:
                return .invalid(error.localizedDescription ?? "验证失败")
            }
        } catch {
            return .invalid(error.localizedDescription)
        }
    }
    
    // MARK: - Private Methods
    
    private func mapToAIResponse(_ response: KimiResponse) -> AIResponse {
        let choice = response.choices?.first
        
        return AIResponse(
            id: response.id ?? UUID().uuidString,
            content: choice?.message?.content ?? "",
            model: response.model ?? "",
            usage: response.usage.map { usage in
                AIResponse.TokenUsage(
                    promptTokens: usage.prompt_tokens,
                    completionTokens: usage.completion_tokens,
                    totalTokens: usage.total_tokens
                )
            },
            finishReason: choice?.finish_reason.flatMap { mapFinishReason($0) }
        )
    }
    
    private func mapFinishReason(_ reason: String) -> AIResponse.FinishReason? {
        switch reason {
        case "stop": return .stop
        case "length": return .length
        case "content_filter": return .contentFilter
        case "tool_calls": return .toolCalls
        default: return nil
        }
    }
    
    private func mapKimiError(_ error: KimiErrorResponse, statusCode: Int) -> AIError {
        switch statusCode {
        case 401:
            return .invalidAPIKey
        case 429:
            return .rateLimited(retryAfter: nil)
        case 500...599:
            return .serverError(error.error?.message ?? "Server error")
        default:
            return .unknown(error.error?.message ?? "Unknown error")
        }
    }
}

// MARK: - Kimi API Models

private struct KimiRequest: Codable {
    let model: String
    let messages: [KimiMessage]
    let temperature: Double?
    let max_tokens: Int?
    let stream: Bool?
    
    init(model: String, messages: [KimiMessage], temperature: Double?, max_tokens: Int?, stream: Bool? = false) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.max_tokens = max_tokens
        self.stream = stream
    }
}

private struct KimiMessage: Codable {
    let role: String
    let content: String
}

private struct KimiResponse: Codable {
    let id: String?
    let object: String?
    let created: Int?
    let model: String?
    let choices: [KimiChoice]?
    let usage: KimiUsage?
}

private struct KimiChoice: Codable {
    let index: Int?
    let message: KimiMessage?
    let finish_reason: String?
}

private struct KimiUsage: Codable {
    let prompt_tokens: Int
    let completion_tokens: Int
    let total_tokens: Int
}

private struct KimiStreamChunk: Codable {
    let id: String?
    let object: String?
    let created: Int?
    let model: String?
    let choices: [KimiStreamChoice]?
    let usage: KimiUsage?
}

private struct KimiStreamChoice: Codable {
    let index: Int?
    let delta: KimiMessage?
    let finish_reason: String?
}

private struct KimiErrorResponse: Codable {
    let error: KimiErrorDetail?
}

private struct KimiErrorDetail: Codable {
    let message: String
    let type: String?
    let param: String?
    let code: String?
}
