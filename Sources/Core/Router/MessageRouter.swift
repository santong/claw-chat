import Foundation

// MARK: - Message Router

/// 消息路由引擎，处理单聊和群聊消息的路由
actor MessageRouter {
    // MARK: - Dependencies
    
    private let connectionPool: OpenClawConnectionPool
    private let messageRepository: MessageRepository
    private let conversationRepository: ConversationRepository
    private let agentRepository: AgentRepository
    private let eventBus: EventBus
    
    // MARK: - Strategy Registry
    
    private var strategies: [String: any CollaborationStrategy] = [:]
    private var conversationStrategies: [UUID: String] = [:]  // conversationId -> strategyName
    
    // MARK: - Concurrency Control
    
    private var activeRoutings: Set<UUID> = []  // 防止并发路由同一会话
    private var routingQueues: [UUID: [RoutingRequest]] = [:]  // 队列
    
    struct RoutingRequest {
        let message: Message
        let continuation: CheckedContinuation<[Message], Error>
    }
    
    // MARK: - Initialization
    
    init(
        connectionPool: OpenClawConnectionPool,
        messageRepository: MessageRepository,
        conversationRepository: ConversationRepository,
        agentRepository: AgentRepository,
        eventBus: EventBus
    ) {
        self.connectionPool = connectionPool
        self.messageRepository = messageRepository
        self.conversationRepository = conversationRepository
        self.agentRepository = agentRepository
        self.eventBus = eventBus
    }
    
    /// 初始化策略 - 在 actor 上下文外调用
    func initialize() async {
        await registerDefaultStrategies()
    }
    
    private func registerDefaultStrategies() async {
        strategies["broadcast"] = BroadcastStrategy()
        strategies["mention"] = MentionBasedStrategy()
        strategies["round_robin"] = RoundRobinStrategy()
        strategies["leader_follower"] = LeaderFollowerStrategy()
    }
    
    // MARK: - Public API
    
    func setStrategy(_ strategyName: String, for conversationId: UUID) async throws {
        guard strategies[strategyName] != nil else {
            throw RouterError.unknownStrategy(strategyName)
        }
        conversationStrategies[conversationId] = strategyName
    }
    
    func getStrategy(for conversationId: UUID) -> String {
        conversationStrategies[conversationId] ?? "broadcast"
    }
    
    // MARK: - Single Chat Routing
    
    func sendSingleMessage(
        content: MessageContent,
        in conversation: Conversation
    ) async throws -> Message {
        guard conversation.type == .single else {
            throw RouterError.invalidConversationType
        }
        
        guard let agentId = conversation.agentIds.first else {
            throw RouterError.noAgentsInConversation
        }
        
        // 创建用户消息
        let userMessage = Message(
            conversationId: conversation.id,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            state: .delivered
        )
        
        // 保存用户消息
        try await messageRepository.save(userMessage)
        await eventBus.publish(MessageReceivedEvent(message: userMessage))
        
        // 发送给 Agent
        let agentMessage = try await sendToAgent(
            message: userMessage,
            agentId: agentId,
            in: conversation
        )
        
        // 更新会话
        try await conversationRepository.updateLastMessage(
            conversation.id,
            messageId: agentMessage.id
        )
        
        return agentMessage
    }
    
    // MARK: - Group Chat Routing
    
    func sendGroupMessage(
        content: MessageContent,
        in conversation: Conversation,
        mentions: [UUID] = [],
        customStrategy: String? = nil
    ) async throws -> [Message] {
        guard conversation.type == .group else {
            throw RouterError.invalidConversationType
        }
        
        // 并发控制
        if activeRoutings.contains(conversation.id) {
            // 加入队列等待
            return try await enqueueAndWait(
                content: content,
                conversation: conversation,
                mentions: mentions
            )
        }
        
        activeRoutings.insert(conversation.id)
        defer { activeRoutings.remove(conversation.id) }
        
        // 创建用户消息
        let userMessage = Message(
            conversationId: conversation.id,
            senderId: User.current.id,
            senderType: .user,
            content: content,
            state: .delivered,
            mentions: mentions
        )
        
        try await messageRepository.save(userMessage)
        await eventBus.publish(MessageReceivedEvent(message: userMessage))
        
        // 选择策略
        let strategyName = customStrategy ?? getStrategy(for: conversation.id)
        guard let strategy = strategies[strategyName] else {
            throw RouterError.unknownStrategy(strategyName)
        }
        
        // 执行路由
        let startTime = Date()
        let agentMessages = try await strategy.route(
            message: userMessage,
            in: conversation,
            using: self
        )
        
        let duration = Date().timeIntervalSince(startTime)
        
        // 发布统计事件
        await eventBus.publish(RoutingCompletedEvent(
            conversationId: conversation.id,
            strategy: strategyName,
            agentCount: conversation.agentIds.count,
            responseCount: agentMessages.count,
            duration: duration
        ))
        
        // 更新会话
        if let lastMessage = agentMessages.last {
            try await conversationRepository.updateLastMessage(
                conversation.id,
                messageId: lastMessage.id
            )
        }
        
        // 处理队列中的下一个请求
        await processNextInQueue(for: conversation.id)
        
        return agentMessages
    }
    
    // MARK: - Internal Routing Methods (Called by Strategies)
    
    func broadcastToAllAgents(
        message: Message,
        in conversation: Conversation,
        prefix: String = ""
    ) async throws -> [Message] {
        try await sendToAgents(
            message: message,
            agentIds: conversation.agentIds,
            in: conversation,
            prefix: prefix
        )
    }
    
    func sendToAgents(
        message: Message,
        agentIds: [UUID],
        in conversation: Conversation,
        prefix: String = "",
        systemPrompt: String? = nil
    ) async throws -> [Message] {
        var results: [Message] = []
        var errors: [UUID: Error] = [:]
        
        await withTaskGroup(of: (UUID, Result<Message, Error>).self) { group in
            for agentId in agentIds {
                group.addTask {
                    do {
                        let msg = try await self.sendToAgent(
                            message: message,
                            agentId: agentId,
                            in: conversation,
                            prefix: prefix,
                            systemPrompt: systemPrompt
                        )
                        return (agentId, .success(msg))
                    } catch {
                        return (agentId, .failure(error))
                    }
                }
            }
            
            for await (agentId, result) in group {
                switch result {
                case .success(let msg):
                    results.append(msg)
                case .failure(let error):
                    errors[agentId] = error
                }
            }
        }
        
        // 如果有错误，发布事件
        if !errors.isEmpty {
            await eventBus.publish(RoutingPartialFailureEvent(
                conversationId: conversation.id,
                originalMessage: message,
                errors: errors
            ))
        }
        
        return results
    }
    
    func sendToAgent(
        message: Message,
        agentId: UUID,
        in conversation: Conversation,
        prefix: String = "",
        systemPrompt: String? = nil
    ) async throws -> Message {
        guard let connection = await connectionPool.connection(forAgent: agentId) else {
            throw RouterError.agentNotConnected(agentId)
        }
        
        guard let agent = await agentRepository.fetch(byId: agentId) else {
            throw RouterError.agentNotFound(agentId)
        }
        
        // 构建消息文本
        var messageText = prefix + message.content.toText()
        
        // 添加回复上下文
        if let replyTo = message.replyTo {
            if let repliedMessage = await messageRepository.fetch(byId: replyTo) {
                messageText = "[回复: \(repliedMessage.content.toText())]\n\(messageText)"
            }
        }
        
        // 构建历史上下文
        let history = try await messageRepository.fetchMessages(
            conversationId: conversation.id,
            before: message.timestamp,
            limit: 10
        )
        
        let chatContext = ChatContext(
            messages: history.map { msg in
                ContextMessage(
                    role: msg.senderType == .user ? "user" : "assistant",
                    content: msg.senderType == .agent && msg.senderId == agentId
                        ? msg.content.toText()
                        : "[其他成员] \(msg.content.toText())"
                )
            },
            systemPrompt: systemPrompt ?? agent.systemPrompt
        )
        
        // 发送并接收流式响应
        let stream = try await connection.sendStream(
            method: OpenClawMethod.agentChat,
            params: AgentChatParams(
                sessionId: conversation.id.uuidString,
                message: messageText,
                context: chatContext,
                stream: true
            )
        )
        
        var fullResponse = ""
        var hasError = false
        
        for try await event in stream {
            switch event {
            case .content(let text):
                fullResponse += text
                // 发布打字机效果事件
                await eventBus.publish(MessageTypingEvent(
                    conversationId: conversation.id,
                    agentId: agentId,
                    delta: text,
                    currentText: fullResponse
                ))
            case .error(let error):
                hasError = true
                await eventBus.publish(MessageErrorEvent(
                    conversationId: conversation.id,
                    agentId: agentId,
                    error: error
                ))
            case .done:
                break
            }
        }
        
        // 创建 Agent 消息
        let agentMessage = Message(
            conversationId: conversation.id,
            senderId: agentId,
            senderType: .agent,
            content: hasError ? .text("[错误: 回复生成失败]") : .text(fullResponse),
            state: hasError ? .failed : .delivered,
            replyTo: message.id,
            sourceInstanceId: agent.instanceId
        )
        
        try await messageRepository.save(agentMessage)
        await eventBus.publish(MessageReceivedEvent(message: agentMessage))
        
        return agentMessage
    }
    
    // MARK: - Queue Management
    
    private func enqueueAndWait(
        content: MessageContent,
        conversation: Conversation,
        mentions: [UUID]
    ) async throws -> [Message] {
        try await withCheckedThrowingContinuation { continuation in
            let request = RoutingRequest(
                message: Message(
                    conversationId: conversation.id,
                    senderId: User.current.id,
                    senderType: .user,
                    content: content,
                    state: .pending,
                    mentions: mentions
                ),
                continuation: continuation
            )
            
            routingQueues[conversation.id, default: []].append(request)
        }
    }
    
    private func processNextInQueue(for conversationId: UUID) async {
        guard var queue = routingQueues[conversationId], !queue.isEmpty else {
            return
        }
        
        let next = queue.removeFirst()
        routingQueues[conversationId] = queue
        
        Task {
            do {
                guard let conversation = await conversationRepository.fetch(byId: conversationId) else {
                    next.continuation.resume(throwing: RouterError.conversationNotFound)
                    return
                }
                
                let results = try await sendGroupMessage(
                    content: next.message.content,
                    in: conversation,
                    mentions: next.message.mentions
                )
                next.continuation.resume(returning: results)
            } catch {
                next.continuation.resume(throwing: error)
            }
        }
    }
}

// MARK: - Router Error

enum RouterError: Error, CustomStringConvertible {
    case invalidConversationType
    case noAgentsInConversation
    case agentNotConnected(UUID)
    case agentNotFound(UUID)
    case unknownStrategy(String)
    case conversationNotFound
    case leaderNotConfigured
    
    var localizedDescription: String {
        switch self {
        case .invalidConversationType:
            return "无效的对话类型"
        case .noAgentsInConversation:
            return "对话中没有 Agent"
        case .agentNotConnected(let id):
            return "Agent 未连接: \(id)"
        case .agentNotFound(let id):
            return "Agent 不存在: \(id)"
        case .unknownStrategy(let name):
            return "未知策略: \(name)"
        case .conversationNotFound:
            return "对话不存在"
        case .leaderNotConfigured:
            return "未配置 Leader"
        }
    }
    
    var description: String {
        localizedDescription
    }
}
