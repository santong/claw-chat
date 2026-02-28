import Foundation
import SwiftData

// MARK: - OpenClaw Instance Model

@Model
final class OpenClawInstanceModel {
    @Attribute(.unique) var id: UUID
    var name: String
    var baseURL: String
    var authToken: String?           // 加密存储
    var deviceToken: String?         // 加密存储
    var isEnabled: Bool
    var capabilities: [String]
    var createdAt: Date
    var updatedAt: Date
    
    init(from instance: OpenClawInstance) {
        self.id = instance.id
        self.name = instance.name
        self.baseURL = instance.baseURL
        self.authToken = instance.authToken
        self.deviceToken = instance.deviceCredential?.deviceToken
        self.isEnabled = instance.isEnabled
        self.capabilities = instance.capabilities.map { $0.rawValue }
        self.createdAt = instance.createdAt
        self.updatedAt = instance.updatedAt
    }
    
    func toOpenClawInstance() -> OpenClawInstance {
        let credential: DeviceCredential? = deviceToken.map {
            DeviceCredential(
                deviceToken: $0,
                role: .operator_,
                scopes: [.read, .write],
                issuedAt: createdAt
            )
        }
        
        return OpenClawInstance(
            id: id,
            name: name,
            baseURL: baseURL,
            authToken: authToken,
            deviceCredential: credential,
            isEnabled: isEnabled,
            capabilities: capabilities.compactMap { GatewayCapability(rawValue: $0) },
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
    
    func update(from instance: OpenClawInstance) {
        self.name = instance.name
        self.baseURL = instance.baseURL
        self.authToken = instance.authToken
        self.deviceToken = instance.deviceCredential?.deviceToken
        self.isEnabled = instance.isEnabled
        self.capabilities = instance.capabilities.map { $0.rawValue }
        self.updatedAt = Date()
    }
}

// MARK: - Agent Model

@Model
final class AgentModel {
    @Attribute(.unique) var id: UUID
    var name: String
    var avatarEmoji: String
    var avatarGradient: [String]
    var instanceId: UUID             // 所属 OpenClaw 实例
    var model: String
    var systemPrompt: String?
    var isOnline: Bool
    var capabilities: [String]
    var lastSeen: Date?
    var createdAt: Date
    var updatedAt: Date
    
    @Relationship(inverse: \ConversationModel.agents)
    var conversations: [ConversationModel]?
    
    init(from agent: Agent) {
        self.id = agent.id
        self.name = agent.name
        self.avatarEmoji = agent.avatar.emoji
        self.avatarGradient = agent.avatar.gradient
        self.instanceId = agent.instanceId
        self.model = agent.model
        self.systemPrompt = agent.systemPrompt
        self.isOnline = agent.isOnline
        self.capabilities = agent.capabilities.map { $0.rawValue }
        self.lastSeen = agent.lastSeen
        self.createdAt = agent.createdAt
        self.updatedAt = agent.updatedAt
    }
    
    func toAgent() -> Agent {
        Agent(
            id: id,
            name: name,
            avatar: AvatarConfig(
                type: .emoji,
                emoji: avatarEmoji,
                gradient: avatarGradient
            ),
            instanceId: instanceId,
            model: model,
            systemPrompt: systemPrompt,
            skills: [],  // Skills 需要单独加载
            isOnline: isOnline,
            lastSeen: lastSeen,
            capabilities: capabilities.compactMap { Capability(rawValue: $0) },
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
    
    func update(from agent: Agent) {
        self.name = agent.name
        self.avatarEmoji = agent.avatar.emoji
        self.avatarGradient = agent.avatar.gradient
        self.instanceId = agent.instanceId
        self.model = agent.model
        self.systemPrompt = agent.systemPrompt
        self.isOnline = agent.isOnline
        self.capabilities = agent.capabilities.map { $0.rawValue }
        self.lastSeen = agent.lastSeen
        self.updatedAt = Date()
    }
}

// MARK: - Conversation Model

@Model
final class ConversationModel {
    @Attribute(.unique) var id: UUID
    var typeRaw: String              // "single" | "group"
    var title: String
    var unreadCount: Int
    var collaborationStrategy: String
    var createdAt: Date
    var updatedAt: Date
    var lastMessageId: UUID?
    
    @Relationship(inverse: \MessageModel.conversation)
    var messages: [MessageModel]?
    
    @Relationship
    var agents: [AgentModel]?
    
    init(from conversation: Conversation) {
        self.id = conversation.id
        self.typeRaw = conversation.type.rawValue
        self.title = conversation.title
        self.unreadCount = conversation.unreadCount
        self.collaborationStrategy = conversation.collaborationStrategy.rawValue
        self.createdAt = conversation.createdAt
        self.updatedAt = conversation.updatedAt
        self.lastMessageId = conversation.lastMessageId
    }
    
    func toConversation(agentIds: [UUID], instanceIds: [UUID]) -> Conversation {
        Conversation(
            id: id,
            type: ConversationType(rawValue: typeRaw) ?? .single,
            title: title,
            agentIds: agentIds,
            instanceIds: instanceIds,
            lastMessageId: lastMessageId,
            unreadCount: unreadCount,
            createdAt: createdAt,
            updatedAt: updatedAt,
            collaborationStrategy: CollaborationStrategyType(rawValue: collaborationStrategy) ?? .broadcast
        )
    }
    
    func update(from conversation: Conversation) {
        self.typeRaw = conversation.type.rawValue
        self.title = conversation.title
        self.unreadCount = conversation.unreadCount
        self.collaborationStrategy = conversation.collaborationStrategy.rawValue
        self.updatedAt = Date()
        self.lastMessageId = conversation.lastMessageId
    }
}

// MARK: - Message Model

@Model
final class MessageModel {
    @Attribute(.unique) var id: UUID
    var conversationId: UUID
    var senderId: UUID
    var senderTypeRaw: String
    var contentTypeRaw: String
    var textContent: String?
    var timestamp: Date
    var stateRaw: String
    var serverMessageId: String?
    var replyToId: UUID?
    var mentionIds: [UUID]
    var sourceInstanceId: UUID?
    
    @Relationship
    var conversation: ConversationModel?
    
    init(from message: Message) {
        self.id = message.id
        self.conversationId = message.conversationId
        self.senderId = message.senderId
        self.senderTypeRaw = message.senderType.rawValue
        self.contentTypeRaw = Self.extractContentType(message.content)
        self.textContent = message.content.toText()
        self.timestamp = message.timestamp
        self.stateRaw = message.state.rawValue
        self.serverMessageId = message.serverMessageId
        self.replyToId = message.replyTo
        self.mentionIds = message.mentions
        self.sourceInstanceId = message.sourceInstanceId
    }
    
    func toMessage() -> Message {
        Message(
            id: id,
            conversationId: conversationId,
            senderId: senderId,
            senderType: SenderType(rawValue: senderTypeRaw) ?? .user,
            content: restoreContent(),
            timestamp: timestamp,
            state: MessageState(rawValue: stateRaw) ?? .pending,
            serverMessageId: serverMessageId,
            replyTo: replyToId,
            mentions: mentionIds,
            sourceInstanceId: sourceInstanceId
        )
    }
    
    func update(from message: Message) {
        self.senderTypeRaw = message.senderType.rawValue
        self.contentTypeRaw = Self.extractContentType(message.content)
        self.textContent = message.content.toText()
        self.stateRaw = message.state.rawValue
        self.serverMessageId = message.serverMessageId
        self.replyToId = message.replyTo
        self.mentionIds = message.mentions
        self.sourceInstanceId = message.sourceInstanceId
    }
    
    private static func extractContentType(_ content: MessageContent) -> String {
        switch content {
        case .text: return "text"
        case .markdown: return "markdown"
        case .skillInvocation: return "skill_invocation"
        case .skillResult: return "skill_result"
        case .image: return "image"
        case .voice: return "voice"
        case .file: return "file"
        }
    }
    
    private func restoreContent() -> MessageContent {
        switch contentTypeRaw {
        case "markdown":
            return .markdown(textContent ?? "")
        case "skill_invocation", "skill_result":
            return .text(textContent ?? "")
        default:
            return .text(textContent ?? "")
        }
    }
}
