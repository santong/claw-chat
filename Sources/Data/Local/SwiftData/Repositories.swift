import Foundation
import SwiftData

// MARK: - OpenClaw Instance Repository

actor SwiftDataOpenClawInstanceRepository: OpenClawInstanceRepository {
    private let context: ModelContext
    
    /// 注意：ModelContext 不是 Sendable，这在 Swift 6 中会有警告
    /// 但在实际使用中，Repository 和 ModelContext 都在主线程使用
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ instance: OpenClawInstance) async throws {
        let descriptor = FetchDescriptor<OpenClawInstanceModel>(
            predicate: #Predicate { $0.id == instance.id }
        )
        
        if let existing = try context.fetch(descriptor).first {
            existing.update(from: instance)
        } else {
            let model = OpenClawInstanceModel(from: instance)
            context.insert(model)
        }
        
        try context.save()
    }
    
    func delete(_ id: UUID) async throws {
        let descriptor = FetchDescriptor<OpenClawInstanceModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            context.delete(model)
            try context.save()
        }
    }
    
    func fetch(byId id: UUID) async -> OpenClawInstance? {
        let descriptor = FetchDescriptor<OpenClawInstanceModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try? context.fetch(descriptor).first else {
            return nil
        }
        
        return model.toOpenClawInstance()
    }
    
    func fetchAll() async throws -> [OpenClawInstance] {
        let descriptor = FetchDescriptor<OpenClawInstanceModel>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        
        let models = try context.fetch(descriptor)
        return models.map { $0.toOpenClawInstance() }
    }
}

// MARK: - Agent Repository

actor SwiftDataAgentRepository: AgentRepository {
    private let context: ModelContext
    
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ agent: Agent) async throws {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == agent.id }
        )
        
        if let existing = try context.fetch(descriptor).first {
            existing.update(from: agent)
        } else {
            let model = AgentModel(from: agent)
            context.insert(model)
        }
        
        try context.save()
    }
    
    func delete(_ id: UUID) async throws {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            context.delete(model)
            try context.save()
        }
    }
    
    func fetch(byId id: UUID) async -> Agent? {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try? context.fetch(descriptor).first else {
            return nil
        }
        
        return model.toAgent()
    }
    
    func fetchByInstance(_ instanceId: UUID) async -> [Agent] {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.instanceId == instanceId }
        )
        
        let models = (try? context.fetch(descriptor)) ?? []
        return models.map { $0.toAgent() }
    }
    
    func fetchAll() async throws -> [Agent] {
        let descriptor = FetchDescriptor<AgentModel>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        
        let models = try context.fetch(descriptor)
        return models.map { $0.toAgent() }
    }
    
    func updateOnlineStatus(_ id: UUID, isOnline: Bool) async throws {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            model.isOnline = isOnline
            if isOnline {
                model.lastSeen = Date()
            }
            try context.save()
        }
    }
}

// MARK: - Conversation Repository

actor SwiftDataConversationRepository: ConversationRepository {
    private let context: ModelContext
    
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ conversation: Conversation) async throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == conversation.id }
        )
        
        if let existing = try context.fetch(descriptor).first {
            existing.update(from: conversation)
            
            // 更新关联的 agents
            let agentDescriptor = FetchDescriptor<AgentModel>(
                predicate: #Predicate { conversation.agentIds.contains($0.id) }
            )
            existing.agents = try context.fetch(agentDescriptor)
        } else {
            let model = ConversationModel(from: conversation)
            
            // 关联 agents
            let agentDescriptor = FetchDescriptor<AgentModel>(
                predicate: #Predicate { conversation.agentIds.contains($0.id) }
            )
            model.agents = try context.fetch(agentDescriptor)
            
            context.insert(model)
        }
        
        try context.save()
    }
    
    func delete(_ id: UUID) async throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            context.delete(model)
            try context.save()
        }
    }
    
    func fetch(byId id: UUID) async -> Conversation? {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try? context.fetch(descriptor).first else {
            return nil
        }
        
        let agentIds = model.agents?.map { $0.id } ?? []
        // 从 agents 中获取 instanceIds
        let instanceIds = model.agents?.compactMap { $0.instanceId } ?? []
        
        return model.toConversation(
            agentIds: agentIds,
            instanceIds: Array(Set(instanceIds))  // 去重
        )
    }
    
    func fetchAll() async throws -> [Conversation] {
        let descriptor = FetchDescriptor<ConversationModel>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        
        let models = try context.fetch(descriptor)
        return models.map { model in
            let agentIds = model.agents?.map { $0.id } ?? []
            let instanceIds = model.agents?.compactMap { $0.instanceId } ?? []
            return model.toConversation(
                agentIds: agentIds,
                instanceIds: Array(Set(instanceIds))
            )
        }
    }
    
    func updateLastMessage(_ id: UUID, messageId: UUID) async throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            model.lastMessageId = messageId
            model.updatedAt = Date()
            try context.save()
        }
    }
    
    func updateUnreadCount(_ id: UUID, count: Int) async throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            model.unreadCount = count
            try context.save()
        }
    }
}

// MARK: - Message Repository

actor SwiftDataMessageRepository: MessageRepository {
    private let context: ModelContext
    
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ message: Message) async throws {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == message.id }
        )
        
        if let existing = try context.fetch(descriptor).first {
            existing.update(from: message)
        } else {
            let model = MessageModel(from: message)
            context.insert(model)
            
            // 关联到 conversation
            let conversationDescriptor = FetchDescriptor<ConversationModel>(
                predicate: #Predicate { $0.id == message.conversationId }
            )
            if let conversation = try context.fetch(conversationDescriptor).first {
                model.conversation = conversation
                conversation.messages?.append(model)
            }
        }
        
        try context.save()
    }
    
    func delete(_ id: UUID) async throws {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            context.delete(model)
            try context.save()
        }
    }
    
    func fetch(byId id: UUID) async -> Message? {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try? context.fetch(descriptor).first else {
            return nil
        }
        
        return model.toMessage()
    }
    
    func fetchMessages(conversationId: UUID, before: Date?, limit: Int) async throws -> [Message] {
        var descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.conversationId == conversationId }
        )
        
        // 注意：SwiftData 的 #Predicate 目前不支持可选值的复杂比较
        // 这里简化处理，如果需要 before 过滤，在内存中进行
        descriptor.sortBy = [SortDescriptor(\.timestamp, order: .reverse)]
        descriptor.fetchLimit = limit * 2  // 多取一些以便过滤
        
        var models = try context.fetch(descriptor)
        
        if let before = before {
            models = models.filter { $0.timestamp < before }
        }
        
        if models.count > limit {
            models = Array(models.prefix(limit))
        }
        
        return models.reversed().map { $0.toMessage() }
    }
    
    func fetchLatest(in conversationId: UUID, limit: Int) async throws -> [Message] {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.conversationId == conversationId }
        )
        
        var models = try context.fetch(descriptor)
        models.sort { $0.timestamp < $1.timestamp }
        
        if models.count > limit {
            models = Array(models.suffix(limit))
        }
        
        return models.map { $0.toMessage() }
    }
    
    func updateState(_ id: UUID, to state: MessageState) async throws {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        if let model = try context.fetch(descriptor).first {
            model.stateRaw = state.rawValue
            try context.save()
        }
    }
}
