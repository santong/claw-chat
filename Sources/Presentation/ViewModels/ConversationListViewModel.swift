import Foundation
import SwiftData

// MARK: - Conversation List ViewModel

@Observable
final class ConversationListViewModel {
    private let conversationRepository: ConversationRepository
    private let agentRepository: AgentRepository
    private let connectionPool: OpenClawConnectionPool
    
    var conversations: [Conversation] = []
    var isLoading = false
    var errorMessage: String?
    
    init(
        conversationRepository: ConversationRepository,
        agentRepository: AgentRepository,
        connectionPool: OpenClawConnectionPool = .shared
    ) {
        self.conversationRepository = conversationRepository
        self.agentRepository = agentRepository
        self.connectionPool = connectionPool
    }
    
    // MARK: - Public Methods
    
    @MainActor
    func loadConversations() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            conversations = try await conversationRepository.fetchAll()
            
            // 更新各对话中 Agent 的在线状态
            for (index, conversation) in conversations.enumerated() {
                for agentId in conversation.agentIds {
                    if let agent = await agentRepository.fetch(byId: agentId) {
                        // 检查连接状态
                        let isConnected = await connectionPool.state(for: agent.instanceId).isConnected
                        if agent.isOnline != isConnected {
                            var updatedAgent = agent
                            updatedAgent.isOnline = isConnected
                            try? await agentRepository.save(updatedAgent)
                        }
                    }
                }
                
                // 刷新显示
                if let updated = await conversationRepository.fetch(byId: conversation.id) {
                    conversations[index] = updated
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func createConversation(type: ConversationType, title: String, agentIds: [UUID]) async {
        do {
            // 获取 agents 以确定 instanceIds
            var instanceIds: [UUID] = []
            for agentId in agentIds {
                if let agent = await agentRepository.fetch(byId: agentId) {
                    instanceIds.append(agent.instanceId)
                }
            }
            
            let conversation = Conversation(
                type: type,
                title: title,
                agentIds: agentIds,
                instanceIds: Array(Set(instanceIds))  // 去重
            )
            
            try await conversationRepository.save(conversation)
            await loadConversations()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func deleteConversation(_ conversation: Conversation) async {
        do {
            try await conversationRepository.delete(conversation.id)
            await loadConversations()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func markAsRead(_ conversation: Conversation) async {
        do {
            try await conversationRepository.updateUnreadCount(conversation.id, count: 0)
            if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
                var updated = conversation
                updated.unreadCount = 0
                conversations[index] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
