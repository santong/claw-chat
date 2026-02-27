import Foundation
import SwiftData

// MARK: - Modern Repository (No Actor)

@MainActor
final class MessageRepository {
    private let context: ModelContext
    
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ message: Message) throws {
        let model = MessageModel(from: message)
        context.insert(model)
        try context.save()
    }
    
    func update(_ message: Message) throws {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == message.id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        // Update fields
        model.stateRaw = message.state.rawValue
        model.serverId = message.serverId
        
        try context.save()
    }
    
    func updateState(id: UUID, to state: MessageState) throws {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        model.stateRaw = state.rawValue
        try context.save()
    }
    
    func fetch(byId id: UUID) throws -> Message? {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == id && !$0.isDeleted }
        )
        
        return try context.fetch(descriptor).first?.toMessage()
    }
    
    func fetch(byClientId clientId: UUID) throws -> Message? {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.clientId == clientId && !$0.isDeleted }
        )
        
        return try context.fetch(descriptor).first?.toMessage()
    }
    
    func fetchMessages(
        conversationId: UUID,
        before: Date? = nil,
        limit: Int = 50
    ) throws -> [Message] {
        var descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate {
                $0.conversationId == conversationId && !$0.isDeleted
            },
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        
        if let before = before {
            descriptor.predicate = #Predicate {
                $0.conversationId == conversationId &&
                $0.timestamp < before &&
                !$0.isDeleted
            }
        }
        
        descriptor.fetchLimit = limit
        
        return try context.fetch(descriptor).map { $0.toMessage() }
    }
    
    func fetchPendingMessages() throws -> [Message] {
        let pendingRaw = MessageState.pending.rawValue
        let retryingRaw = MessageState.retrying.rawValue
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate {
                ($0.stateRaw == pendingRaw ||
                 $0.stateRaw == retryingRaw) &&
                !$0.isDeleted
            }
        )
        
        let results = try context.fetch(descriptor)
        return results.sorted { $0.timestamp < $1.timestamp }.map { $0.toMessage() }
    }
    
    func delete(_ id: UUID) throws {
        let descriptor = FetchDescriptor<MessageModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        model.isDeleted = true
        try context.save()
    }
}

@MainActor
final class ConversationRepository {
    private let context: ModelContext
    
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ conversation: Conversation) throws {
        let model = ConversationModel(from: conversation)
        context.insert(model)
        try context.save()
    }
    
    func update(_ conversation: Conversation) throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == conversation.id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        model.title = conversation.title
        model.lastMessageId = conversation.lastMessageId
        model.unreadCount = conversation.unreadCount
        model.isPinned = conversation.isPinned
        model.updatedAt = conversation.updatedAt
        
        try context.save()
    }
    
    func fetch(byId id: UUID) throws -> Conversation? {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        return try context.fetch(descriptor).first?.toConversation()
    }
    
    func fetchAll() throws -> [Conversation] {
        let descriptor = FetchDescriptor<ConversationModel>()
        let results = try context.fetch(descriptor)
        // Manual sort: pinned first, then by updatedAt descending
        return results.sorted {
            if $0.isPinned != $1.isPinned {
                return $0.isPinned && !$1.isPinned
            }
            return $0.updatedAt > $1.updatedAt
        }.map { $0.toConversation() }
    }
    
    func updateSyncToken(_ id: UUID, token: String?) throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        model.syncToken = token
        try context.save()
    }
    
    func delete(_ id: UUID) throws {
        let descriptor = FetchDescriptor<ConversationModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        context.delete(model)
        try context.save()
    }
}

@MainActor
final class AgentRepository {
    private let context: ModelContext
    
    init(context: ModelContext) {
        self.context = context
    }
    
    func save(_ agent: Agent) throws {
        let model = AgentModel(from: agent)
        context.insert(model)
        try context.save()
    }
    
    func update(_ agent: Agent) throws {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == agent.id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        model.name = agent.name
        model.isOnline = agent.isOnline
        model.healthStatusRaw = agent.healthStatus.rawValue
        model.lastSeen = agent.lastSeen
        
        try context.save()
    }
    
    func fetch(byId id: UUID) throws -> Agent? {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        return try context.fetch(descriptor).first?.toAgent()
    }
    
    func fetchAll() throws -> [Agent] {
        let descriptor = FetchDescriptor<AgentModel>(
            sortBy: [SortDescriptor(\.lastSeen, order: .reverse)]
        )
        
        return try context.fetch(descriptor).map { $0.toAgent() }
    }
    
    func updateHealthStatus(_ id: UUID, status: HealthStatus) throws {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        model.healthStatusRaw = status.rawValue
        try context.save()
    }
    
    func delete(_ id: UUID) throws {
        let descriptor = FetchDescriptor<AgentModel>(
            predicate: #Predicate { $0.id == id }
        )
        
        guard let model = try context.fetch(descriptor).first else {
            throw RepositoryError.notFound
        }
        
        context.delete(model)
        try context.save()
    }
}

// MARK: - Errors

enum RepositoryError: LocalizedError {
    case notFound
    case saveFailed(Error)
    
    var errorDescription: String? {
        switch self {
        case .notFound:
            return "数据不存在"
        case .saveFailed(let error):
            return "保存失败: \(error.localizedDescription)"
        }
    }
}