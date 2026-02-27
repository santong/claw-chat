import Foundation

// MARK: - OpenClaw Provider

/// OpenClaw / Kimi Claw 服务提供商实现
/// 支持通过 WebSocket 连接本地或云端的 OpenClaw 实例
actor OpenClawProvider: AIProvider {
    static let identifier = "openclaw"
    static let displayName = "OpenClaw / Kimi Claw"
    
    static var supportedModels: [AIModel] {
        [
            AIModel(
                id: "claw-default",
                name: "OpenClaw Default",
                description: "使用 OpenClaw 配置的默认模型",
                maxTokens: Int.max,
                capabilities: [.text, .markdown, .code, .voice, .image, .file]
            ),
            AIModel(
                id: "kimi-k2.5",
                name: "Kimi K2.5",
                description: "Kimi Claw 默认模型",
                maxTokens: 256000,
                capabilities: [.text, .markdown, .code, .longContext]
            )
        ]
    }
    
    private let configuration: AIProviderConfiguration
    private var webSocketTask: URLSessionWebSocketTask?
    private let session: URLSession
    
    /// 消息回调（用于接收 OpenClaw 的主动推送）
    private var messageHandler: ((OpenClawMessage) -> Void)?
    
    init(configuration: AIProviderConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }
    
    // MARK: - WebSocket Connection
    
    /// 建立 WebSocket 连接
    func connect() async throws {
        guard let baseURL = configuration.baseURL else {
            throw AIError.needsConfiguration
        }
        
        // OpenClaw 默认 WebSocket 端口 18789
        let wsURL = baseURL.replacingOccurrences(of: "http://", with: "ws://")
                          .replacingOccurrences(of: "https://", with: "wss://")
        
        guard let url = URL(string: "\(wsURL)/ws") else {
            throw AIError.invalidConfiguration("Invalid WebSocket URL")
        }
        
        var request = URLRequest(url: url)
        
        // 添加认证 Token
        if let token = configuration.apiKey {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        // 添加自定义 Headers
        configuration.customHeaders?.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        
        webSocketTask = session.webSocketTask(with: request)
        
        // 设置消息处理
        receiveMessage()
        
        webSocketTask?.resume()
    }
    
    /// 断开连接
    func disconnect() {
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
    }
    
    /// 接收 WebSocket 消息
    private func receiveMessage() {
        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }
            
            switch result {
            case .success(let message):
                Task {
                    await self.handleWebSocketMessage(message)
                }
                // 继续接收
                self.receiveMessage()
                
            case .failure(let error):
                print("[OpenClaw] WebSocket error: \(error)")
            }
        }
    }
    
    /// 处理接收到的消息
    private func handleWebSocketMessage(_ message: URLSessionWebSocketTask.Message) async {
        switch message {
        case .string(let text):
            guard let data = text.data(using: .utf8),
                  let clawMessage = try? JSONDecoder().decode(OpenClawMessage.self, from: data) else {
                return
            }
            messageHandler?(clawMessage)
            
        case .data(let data):
            // 处理二进制数据（如图片、文件）
            print("[OpenClaw] Received binary data: \(data.count) bytes")
            
        @unknown default:
            break
        }
    }
    
    /// 发送消息到 OpenClaw
    private func sendWebSocketMessage(_ message: OpenClawOutgoingMessage) async throws {
        let data = try JSONEncoder().encode(message)
        guard let text = String(data: data, encoding: .utf8) else {
            throw AIError.encodingError
        }
        
        try await webSocketTask?.send(.string(text))
    }
    
    // MARK: - AIProvider Protocol
    
    func sendMessage(_ request: AIRequest) async throws -> AIResponse {
        // 确保已连接
        if webSocketTask?.state != .running {
            try await connect()
        }
        
        // 构建 OpenClaw 消息格式
        let messages = request.messages.map { msg -> OpenClawContent in
            OpenClawContent(
                type: "text",
                text: msg.content,
                role: msg.role.rawValue
            )
        }
        
        let outgoingMessage = OpenClawOutgoingMessage(
            type: "message",
            sessionId: nil,  // 使用默认 session
            content: messages,
            metadata: OpenClawMetadata(
                model: request.model,
                temperature: request.temperature,
                systemPrompt: request.systemPrompt
            )
        )
        
        // 发送消息
        try await sendWebSocketMessage(outgoingMessage)
        
        // 等待响应（通过回调机制）
        return try await withCheckedThrowingContinuation { continuation in
            self.messageHandler = { [weak self] message in
                guard let self = self else { return }
                
                if message.type == "response",
                   let content = message.content?.first?.text {
                    continuation.resume(returning: AIResponse(
                        id: message.id ?? UUID().uuidString,
                        content: content,
                        model: request.model,
                        usage: nil,
                        finishReason: .stop
                    ))
                    self.messageHandler = nil
                } else if message.type == "error" {
                    continuation.resume(throwing: AIError.serverError(message.error ?? "Unknown error"))
                    self.messageHandler = nil
                }
            }
        }
    }
    
    func sendMessageStream(_ request: AIRequest) -> AsyncThrowingStream<AIStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    // 确保已连接
                    if self.webSocketTask?.state != .running {
                        try await self.connect()
                    }
                    
                    // 设置流式回调
                    self.messageHandler = { message in
                        switch message.type {
                        case "response.chunk":
                            if let text = message.content?.first?.text {
                                continuation.yield(.content(text))
                            }
                            
                        case "response.done":
                            if let text = message.content?.first?.text {
                                continuation.yield(.content(text))
                            }
                            continuation.yield(.finish(.stop))
                            continuation.finish()
                            
                        case "error":
                            continuation.yield(.error(.serverError(message.error ?? "Unknown")))
                            continuation.finish()
                            
                        default:
                            break
                        }
                    }
                    
                    // 发送消息
                    let messages = request.messages.map { msg -> OpenClawContent in
                        OpenClawContent(
                            type: "text",
                            text: msg.content,
                            role: msg.role.rawValue
                        )
                    }
                    
                    let outgoingMessage = OpenClawOutgoingMessage(
                        type: "message.stream",
                        sessionId: nil,
                        content: messages,
                        metadata: OpenClawMetadata(
                            model: request.model,
                            temperature: request.temperature,
                            systemPrompt: request.systemPrompt
                        )
                    )
                    
                    try await self.sendWebSocketMessage(outgoingMessage)
                    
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
        
        do {
            try await connect()
            // 发送一个 ping 测试
            let pingMessage = OpenClawOutgoingMessage(
                type: "ping",
                sessionId: nil,
                content: [],
                metadata: nil
            )
            try await sendWebSocketMessage(pingMessage)
            
            // 等待 pong 响应
            return try await withCheckedThrowingContinuation { continuation in
                self.messageHandler = { [weak self] message in
                    if message.type == "pong" {
                        continuation.resume(returning: .valid)
                    } else if message.type == "error" {
                        continuation.resume(returning: .invalid(message.error ?? "Connection failed"))
                    }
                    self?.messageHandler = nil
                }
                
                // 超时处理
                Task {
                    try? await Task.sleep(nanoseconds: 5_000_000_000) // 5秒超时
                    continuation.resume(returning: .invalid("Connection timeout"))
                }
            }
        } catch {
            return .invalid(error.localizedDescription)
        }
    }
    
    // MARK: - OpenClaw Specific Methods
    
    /// 执行 OpenClaw Skill
    func executeSkill(_ skillName: String, parameters: [String: String]? = nil) async throws -> String {
        let message = OpenClawOutgoingMessage(
            type: "skill.execute",
            sessionId: nil,
            content: [OpenClawContent(type: "text", text: skillName)],
            metadata: OpenClawMetadata(
                skill: skillName,
                parameters: parameters
            )
        )
        
        try await sendWebSocketMessage(message)
        
        return try await withCheckedThrowingContinuation { continuation in
            self.messageHandler = { [weak self] message in
                if message.type == "skill.result",
                   let result = message.content?.first?.text {
                    continuation.resume(returning: result)
                    self?.messageHandler = nil
                } else if message.type == "error" {
                    continuation.resume(throwing: AIError.serverError(message.error ?? "Skill execution failed"))
                    self?.messageHandler = nil
                }
            }
        }
    }
    
    /// 设置定时任务
    func scheduleTask(
        description: String,
        schedule: String,
        outputFormat: String? = nil
    ) async throws {
        let message = OpenClawOutgoingMessage(
            type: "cron.schedule",
            sessionId: nil,
            content: [OpenClawContent(type: "text", text: description)],
            metadata: OpenClawMetadata(
                schedule: schedule,
                outputFormat: outputFormat
            )
        )
        
        try await sendWebSocketMessage(message)
    }
}

// MARK: - OpenClaw Message Models

struct OpenClawMessage: Codable {
    let id: String?
    let type: String
    let sessionId: String?
    let content: [OpenClawContent]?
    let error: String?
    let timestamp: String?
}

struct OpenClawContent: Codable {
    let type: String
    let text: String?
    let role: String?
    let url: String?  // 用于图片、文件
    let mimeType: String?
}

struct OpenClawOutgoingMessage: Codable {
    let type: String
    let sessionId: String?
    let content: [OpenClawContent]
    let metadata: OpenClawMetadata?
}

struct OpenClawMetadata: Codable {
    let model: String?
    let temperature: Double?
    let systemPrompt: String?
    let skill: String?
    let parameters: [String: String]?
    let schedule: String?
    let outputFormat: String?
    
    init(
        model: String? = nil,
        temperature: Double? = nil,
        systemPrompt: String? = nil,
        skill: String? = nil,
        parameters: [String: String]? = nil,
        schedule: String? = nil,
        outputFormat: String? = nil
    ) {
        self.model = model
        self.temperature = temperature
        self.systemPrompt = systemPrompt
        self.skill = skill
        self.parameters = parameters
        self.schedule = schedule
        self.outputFormat = outputFormat
    }
}

// MARK: - AIError Extension

extension AIError {
    static let invalidConfiguration = { (msg: String) -> AIError in
        AIError.unknown("Invalid configuration: \(msg)")
    }
    static let encodingError = AIError.unknown("Message encoding failed")
}
