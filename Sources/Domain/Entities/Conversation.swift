import Foundation

// MARK: - Conversation

/// 对话实体（单聊/群聊）
struct Conversation: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    var type: ConversationType
    var title: String
    var agentIds: [UUID]                 // 参与的 Agents
    var instanceIds: [UUID]              // 涉及的 OpenClaw 实例（用于重连）
    var lastMessageId: UUID?
    var unreadCount: Int
    var createdAt: Date
    var updatedAt: Date
    var collaborationStrategy: CollaborationStrategyType  // 群聊协作策略
    
    init(
        id: UUID = UUID(),
        type: ConversationType,
        title: String,
        agentIds: [UUID],
        instanceIds: [UUID] = [],
        lastMessageId: UUID? = nil,
        unreadCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        collaborationStrategy: CollaborationStrategyType = .broadcast
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.agentIds = agentIds
        self.instanceIds = instanceIds
        self.lastMessageId = lastMessageId
        self.unreadCount = unreadCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.collaborationStrategy = collaborationStrategy
    }
}

// MARK: - Conversation Type

enum ConversationType: String, Codable, Sendable, CaseIterable {
    case single   // 单聊：用户 ↔ 单个 Agent
    case group    // 群聊：用户 ↔ 多个 Agents（Agent 间协作）
    
    var displayName: String {
        switch self {
        case .single: return "单聊"
        case .group: return "群聊"
        }
    }
}

// MARK: - Collaboration Strategy Type

enum CollaborationStrategyType: String, Codable, Sendable, CaseIterable {
    case broadcast      // 广播：消息发给所有 Agents，各自独立回复
    case roundRobin     // 轮询：按顺序询问每个 Agent
    case mentionBased   // @触发：只有被 @ 的 Agent 回复
    case leaderFollower // 主从：指定一个 Leader Agent，其他辅助
    case debate         // 辩论：Agents 互相讨论后达成共识
    
    var displayName: String {
        switch self {
        case .broadcast: return "广播模式"
        case .roundRobin: return "轮询模式"
        case .mentionBased: return "@触发模式"
        case .leaderFollower: return "主从模式"
        case .debate: return "辩论模式"
        }
    }
    
    var description: String {
        switch self {
        case .broadcast:
            return "消息发给所有 Agents，各自独立回复"
        case .roundRobin:
            return "按顺序询问每个 Agent"
        case .mentionBased:
            return "只有被 @ 的 Agent 回复"
        case .leaderFollower:
            return "Leader 主导，Followers 辅助"
        case .debate:
            return "Agents 互相讨论后达成共识"
        }
    }
}
