import Foundation

// MARK: - OpenClaw Instance Repository

protocol OpenClawInstanceRepository: Actor {
    func save(_ instance: OpenClawInstance) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> OpenClawInstance?
    func fetchAll() async throws -> [OpenClawInstance]
}

// MARK: - Agent Repository

protocol AgentRepository: Actor {
    func save(_ agent: Agent) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> Agent?
    func fetchByInstance(_ instanceId: UUID) async -> [Agent]
    func fetchAll() async throws -> [Agent]
    func updateOnlineStatus(_ id: UUID, isOnline: Bool) async throws
}

// MARK: - Conversation Repository

protocol ConversationRepository: Actor {
    func save(_ conversation: Conversation) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> Conversation?
    func fetchAll() async throws -> [Conversation]
    func updateLastMessage(_ id: UUID, messageId: UUID) async throws
    func updateUnreadCount(_ id: UUID, count: Int) async throws
}

// MARK: - Message Repository

protocol MessageRepository: Actor {
    func save(_ message: Message) async throws
    func delete(_ id: UUID) async throws
    func fetch(byId id: UUID) async -> Message?
    func fetchMessages(conversationId: UUID, before: Date?, limit: Int) async throws -> [Message]
    func fetchLatest(in conversationId: UUID, limit: Int) async throws -> [Message]
    func updateState(_ id: UUID, to state: MessageState) async throws
}

// MARK: - Repository Error

enum RepositoryError: Error, Sendable, CustomStringConvertible {
    case notFound
    case saveFailed(String)
    case deleteFailed(String)
    case fetchFailed(String)
    case encodingFailed
    case decodingFailed
    
    var localizedDescription: String {
        switch self {
        case .notFound:
            return "数据不存在"
        case .saveFailed(let reason):
            return "保存失败: \(reason)"
        case .deleteFailed(let reason):
            return "删除失败: \(reason)"
        case .fetchFailed(let reason):
            return "获取失败: \(reason)"
        case .encodingFailed:
            return "编码失败"
        case .decodingFailed:
            return "解码失败"
        }
    }
    
    var description: String {
        localizedDescription
    }
}
