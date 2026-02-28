import Foundation

// MARK: - Collaboration Strategy Protocol

/// 协作策略协议
protocol CollaborationStrategy: Sendable {
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message]
    
    var name: String { get }
    var description: String { get }
}

// MARK: - Broadcast Strategy

/// 广播模式（默认）：发送给所有 Agents，各自独立回复
actor BroadcastStrategy: CollaborationStrategy {
    let name = "broadcast"
    let description = "发送给所有 Agents，各自独立回复"
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        try await router.broadcastToAllAgents(message: message, in: conversation)
    }
}

// MARK: - Mention Based Strategy

/// @触发模式：只有被 @ 的 Agent 回复
actor MentionBasedStrategy: CollaborationStrategy {
    let name = "mention"
    let description = "只有被 @ 的 Agent 回复"
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        let targetAgents = message.mentions.isEmpty
            ? conversation.agentIds
            : message.mentions
        
        return try await router.sendToAgents(
            message: message,
            agentIds: targetAgents,
            in: conversation
        )
    }
}

// MARK: - Round Robin Strategy

/// 轮询模式：按顺序询问每个 Agent
actor RoundRobinStrategy: CollaborationStrategy {
    let name = "round_robin"
    let description = "按顺序询问每个 Agent"
    
    private var lastIndex: [UUID: Int] = [:]  // conversationId -> last agent index
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        let agents = conversation.agentIds
        guard !agents.isEmpty else { return [] }
        
        let lastIdx = lastIndex[conversation.id] ?? -1
        let nextIdx = (lastIdx + 1) % agents.count
        lastIndex[conversation.id] = nextIdx
        
        let targetAgent = agents[nextIdx]
        
        return try await router.sendToAgents(
            message: message,
            agentIds: [targetAgent],
            in: conversation
        )
    }
}

// MARK: - Leader Follower Strategy

/// 主从模式：指定一个 Leader Agent，其他辅助
actor LeaderFollowerStrategy: CollaborationStrategy {
    let name = "leader_follower"
    let description = "Leader 主导，Followers 辅助"
    
    struct LeaderConfig: Codable, Sendable {
        let leaderId: UUID
        let followerIds: [UUID]
        let aggregationPrompt: String  // 如何聚合 Follower 意见
    }
    
    // 存储每个对话的 Leader 配置
    private var configs: [UUID: LeaderConfig] = [:]
    
    func setConfig(_ config: LeaderConfig, for conversationId: UUID) {
        configs[conversationId] = config
    }
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        // 获取配置
        guard let config = configs[conversation.id] else {
            throw RouterError.leaderNotConfigured
        }
        
        // 1. 并发发送给所有 Followers 收集初步意见
        let followerMessages = try await router.sendToAgents(
            message: message,
            agentIds: config.followerIds,
            in: conversation,
            prefix: "[收集意见] "
        )
        
        // 2. 构建聚合上下文
        let aggregationContext = buildAggregationContext(
            originalMessage: message,
            followerResponses: followerMessages
        )
        
        // 3. 发送给 Leader 做最终决策
        let leaderMessage = try await router.sendToAgent(
            message: aggregationContext,
            agentId: config.leaderId,
            in: conversation,
            systemPrompt: config.aggregationPrompt
        )
        
        return followerMessages + [leaderMessage]
    }
    
    private func buildAggregationContext(
        originalMessage: Message,
        followerResponses: [Message]
    ) -> Message {
        var content = "原始问题：\(originalMessage.content.toText())\n\n"
        content += "团队成员意见：\n"
        
        for (index, response) in followerResponses.enumerated() {
            content += "[成员\(index + 1)]: \(response.content.toText())\n"
        }
        
        content += "\n请综合以上意见给出最终回答。"
        
        return Message(
            id: UUID(),
            conversationId: originalMessage.conversationId,
            senderId: originalMessage.senderId,
            senderType: .user,
            content: .text(content),
            state: .sending
        )
    }
}

// MARK: - Debate Strategy

/// 辩论模式（高级）：Agents 互相讨论后达成共识
actor DebateStrategy: CollaborationStrategy {
    let name = "debate"
    let description = "Agents 互相讨论后达成共识"
    
    struct DebateConfig: Sendable {
        let maxRounds: Int
        let consensusThreshold: Double
    }
    
    func route(
        message: Message,
        in conversation: Conversation,
        using router: MessageRouter
    ) async throws -> [Message] {
        let config = DebateConfig(maxRounds: 3, consensusThreshold: 0.8)
        var allMessages: [Message] = []
        var currentMessage = message
        
        for round in 0..<config.maxRounds {
            // 本轮所有 Agent 的发言
            let roundMessages = try await router.broadcastToAllAgents(
                message: currentMessage,
                in: conversation,
                prefix: "[讨论轮次 \(round + 1)] "
            )
            allMessages.append(contentsOf: roundMessages)
            
            // 检查是否达成共识
            if await hasConsensus(roundMessages, threshold: config.consensusThreshold) {
                break
            }
            
            // 构建下一轮的问题
            currentMessage = summarizeForNextRound(
                original: message,
                previousResponses: roundMessages
            )
        }
        
        return allMessages
    }
    
    private func hasConsensus(_ messages: [Message], threshold: Double) async -> Bool {
        // 使用 LLM 或规则判断是否达成共识
        // 简化实现：返回 false
        false
    }
    
    private func summarizeForNextRound(original: Message, previousResponses: [Message]) -> Message {
        // 构建总结
        original
    }
}
