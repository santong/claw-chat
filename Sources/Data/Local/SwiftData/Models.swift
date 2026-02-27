import Foundation
import SwiftData

// MARK: - SwiftData Models (Proper Usage)

@Model
final class MessageModel {
    @Attribute(.unique) var id: UUID
    var clientId: UUID
    var conversationId: UUID
    var agentId: UUID?
    var senderType: SenderTypeRaw
    var contentType: ContentTypeRaw
    var textContent: String?
    var markdownContent: String?
    var timestamp: Date
    var deviceId: String
    var versionTimestamp: TimeInterval
    var versionSequence: Int
    var stateRaw: String
    var serverId: String?
    var replyToId: UUID?
    var mentionIds: [UUID]
    var isDeleted: Bool
    
    init(from message: Message) {
        self.id = message.id
        self.clientId = message.clientId
        self.conversationId = message.conversationId
        self.agentId = message.agentId
        self.senderType = SenderTypeRaw(message.senderType)
        self.contentType = ContentTypeRaw(message.content)
        (self.textContent, self.markdownContent) = Self.extractContent(message.content)
        self.timestamp = message.timestamp
        self.deviceId = message.version.deviceId
        self.versionTimestamp = message.version.timestamp
        self.versionSequence = message.version.sequence
        self.stateRaw = message.state.rawValue
        self.serverId = message.serverId
        self.replyToId = message.replyTo
        self.mentionIds = message.mentions
        self.isDeleted = false
    }
    
    func toMessage() -> Message {
        Message(
            id: id,
            clientId: clientId,
            conversationId: conversationId,
            agentId: agentId,
            senderType: senderType.toSenderType(),
            content: restoreContent(),
            timestamp: timestamp,
            version: VersionVector(
                deviceId: deviceId,
                timestamp: versionTimestamp,
                sequence: versionSequence
            ),
            state: MessageState(rawValue: stateRaw) ?? .pending,
            serverId: serverId,
            replyTo: replyToId,
            mentions: mentionIds
        )
    }
    
    private static func extractContent(_ content: MessageContent) -> (String?, String?) {
        switch content {
        case .text(let text): return (text, nil)
        case .markdown(let md): return (nil, md)
        default: return (nil, nil)
        }
    }
    
    private func restoreContent() -> MessageContent {
        if let md = markdownContent {
            return .markdown(md)
        }
        return .text(textContent ?? "")
    }
}

@Model
final class ConversationModel {
    @Attribute(.unique) var id: UUID
    var typeRaw: String
    var title: String
    var agentIds: [UUID]
    var lastMessageId: UUID?
    var unreadCount: Int
    var isPinned: Bool
    var createdAt: Date
    var updatedAt: Date
    var syncToken: String?
    
    init(from conversation: Conversation) {
        self.id = conversation.id
        self.typeRaw = conversation.type.rawValue
        self.title = conversation.title
        self.agentIds = conversation.agentIds
        self.lastMessageId = conversation.lastMessageId
        self.unreadCount = conversation.unreadCount
        self.isPinned = conversation.isPinned
        self.createdAt = conversation.createdAt
        self.updatedAt = conversation.updatedAt
        self.syncToken = conversation.syncToken
    }
    
    func toConversation() -> Conversation {
        Conversation(
            id: id,
            type: ConversationType(rawValue: typeRaw) ?? .single,
            title: title,
            agentIds: agentIds,
            lastMessageId: lastMessageId,
            unreadCount: unreadCount,
            isPinned: isPinned,
            createdAt: createdAt,
            updatedAt: updatedAt,
            syncToken: syncToken
        )
    }
}

@Model
final class AgentModel {
    @Attribute(.unique) var id: UUID
    var name: String
    var avatarEmoji: String
    var avatarGradient: [String]
    
    // AI Provider 配置（新架构）
    var providerTypeRaw: String
    var providerConfigId: UUID?
    var model: String
    var systemPrompt: String?
    var temperature: Double
    var maxTokens: Int?
    
    // 兼容旧配置
    var webhookURL: String?
    var apiKeyReference: String?
    
    var capabilities: [String]
    var isOnline: Bool
    var lastSeen: Date?
    var healthStatusRaw: String
    
    init(from agent: Agent) {
        self.id = agent.id
        self.name = agent.name
        self.avatarEmoji = agent.avatar.emoji
        self.avatarGradient = agent.avatar.gradient
        self.providerTypeRaw = agent.providerType.rawValue
        self.providerConfigId = agent.providerConfigId
        self.model = agent.model
        self.systemPrompt = agent.systemPrompt
        self.temperature = agent.temperature
        self.maxTokens = agent.maxTokens
        self.webhookURL = agent.webhookURL
        self.apiKeyReference = agent.apiKeyReference
        self.capabilities = agent.capabilities.map { $0.rawValue }
        self.isOnline = agent.isOnline
        self.lastSeen = agent.lastSeen
        self.healthStatusRaw = agent.healthStatus.rawValue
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
            providerType: AIProviderType(rawValue: providerTypeRaw) ?? .kimi,
            providerConfigId: providerConfigId,
            model: model,
            systemPrompt: systemPrompt,
            temperature: temperature,
            maxTokens: maxTokens,
            webhookURL: webhookURL,
            apiKeyReference: apiKeyReference,
            capabilities: capabilities.compactMap { Capability(rawValue: $0) },
            isOnline: isOnline,
            lastSeen: lastSeen,
            healthStatus: HealthStatus(rawValue: healthStatusRaw) ?? .unknown
        )
    }
}

// MARK: - Raw Enums for SwiftData

enum SenderTypeRaw: String, Codable {
    case user, agent, system
    
    init(_ type: SenderType) {
        self = SenderTypeRaw(rawValue: type.rawValue) ?? .user
    }
    
    func toSenderType() -> SenderType {
        SenderType(rawValue: rawValue) ?? .user
    }
}

enum ContentTypeRaw: String, Codable {
    case text, markdown, image, video, file, voice, link
    
    init(_ content: MessageContent) {
        switch content {
        case .text: self = .text
        case .markdown: self = .markdown
        case .image: self = .image
        case .video: self = .video
        case .file: self = .file
        case .voice: self = .voice
        case .link: self = .link
        }
    }
}