import Foundation
import SwiftData

// MARK: - Chat ViewModel

@Observable
final class ChatViewModel {
    let conversation: Conversation
    private let router: MessageRouter
    private let messageRepository: MessageRepository
    private let agentRepository: AgentRepository
    private let skillExecutor: SkillExecutor
    private let eventBus: EventBus
    
    var messages: [Message] = []
    var inputText: String = ""
    var isLoading = false
    var isTyping = false
    var typingAgentId: UUID?
    var collaborationMode: CollaborationStrategyType
    var errorMessage: String?
    
    // 事件订阅
    private var messageReceivedHandler: String?
    private var typingHandler: String?
    
    init(
        conversation: Conversation,
        router: MessageRouter,
        messageRepository: MessageRepository,
        agentRepository: AgentRepository,
        skillExecutor: SkillExecutor,
        eventBus: EventBus = .shared
    ) {
        self.conversation = conversation
        self.router = router
        self.messageRepository = messageRepository
        self.agentRepository = agentRepository
        self.skillExecutor = skillExecutor
        self.eventBus = eventBus
        self.collaborationMode = conversation.collaborationStrategy
    }
    
    /// 清理资源 - 在视图消失时调用
    func cleanup() async {
        if let handler = messageReceivedHandler {
            await eventBus.unsubscribe(MessageReceivedEvent.self, handlerId: handler)
            messageReceivedHandler = nil
        }
        if let handler = typingHandler {
            await eventBus.unsubscribe(MessageTypingEvent.self, handlerId: handler)
            typingHandler = nil
        }
    }
    
    // MARK: - Public Methods
    
    @MainActor
    func setupEventHandlers() async {
        // 订阅消息接收事件
        messageReceivedHandler = await eventBus.subscribe(MessageReceivedEvent.self) { [weak self] event in
            guard let self = self else { return }
            if event.message.conversationId == self.conversation.id {
                await MainActor.run {
                    if !self.messages.contains(where: { $0.id == event.message.id }) {
                        self.messages.append(event.message)
                    }
                    self.isTyping = false
                    self.typingAgentId = nil
                }
            }
        }
        
        // 订阅打字机效果事件
        typingHandler = await eventBus.subscribe(MessageTypingEvent.self) { [weak self] event in
            guard let self = self else { return }
            if event.conversationId == self.conversation.id {
                await MainActor.run {
                    self.isTyping = true
                    self.typingAgentId = event.agentId
                    // 更新最后一条消息的内容（如果是同一条消息）
                    if let lastIndex = self.messages.indices.last,
                       self.messages[lastIndex].senderId == event.agentId {
                        var updated = self.messages[lastIndex]
                        updated.content = .text(event.currentText)
                        self.messages[lastIndex] = updated
                    }
                }
            }
        }
    }
    
    @MainActor
    func loadMessages() async {
        do {
            messages = try await messageRepository.fetchMessages(
                conversationId: conversation.id,
                before: nil,
                limit: 100
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func sendMessage() async {
        guard !inputText.isEmpty else { return }
        
        // 检查是否是 Skill 命令
        if inputText.hasPrefix("/") {
            await executeSkillCommand(inputText)
            return
        }
        
        let content = MessageContent.text(inputText)
        let textToSend = inputText
        inputText = ""
        
        isLoading = true
        defer { isLoading = false }
        
        do {
            switch conversation.type {
            case .single:
                _ = try await router.sendSingleMessage(
                    content: content,
                    in: conversation
                )
            case .group:
                // 解析 mentions
                let mentions = parseMentions(from: textToSend)
                _ = try await router.sendGroupMessage(
                    content: content,
                    in: conversation,
                    mentions: mentions,
                    customStrategy: collaborationMode.rawValue
                )
            }
            
            // 刷新消息列表
            await loadMessages()
        } catch {
            errorMessage = error.localizedDescription
            // 恢复输入文本
            inputText = textToSend
        }
    }
    
    @MainActor
    func executeSkill(_ skillName: String, parameters: [String: String]) async {
        guard let agentId = conversation.agentIds.first else {
            errorMessage = "对话中没有 Agent"
            return
        }
        
        guard let agent = await agentRepository.fetch(byId: agentId) else {
            errorMessage = "Agent 不存在"
            return
        }
        
        isLoading = true
        defer { isLoading = false }
        
        do {
            let context = ExecutionContext(
                conversationId: conversation.id,
                instanceId: agent.instanceId,
                agentId: agentId,
                userId: User.current.id
            )
            
            let execution = try await skillExecutor.execute(
                skillName: skillName,
                parameters: parameters,
                context: context
            )
            
            // 显示执行结果
            if let result = execution.result {
                let skillMessage = Message(
                    conversationId: conversation.id,
                    senderId: agentId,
                    senderType: .agent,
                    content: .skillResult(result)
                )
                try await messageRepository.save(skillMessage)
                messages.append(skillMessage)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func changeCollaborationMode(_ mode: CollaborationStrategyType) async {
        collaborationMode = mode
        do {
            try await router.setStrategy(mode.rawValue, for: conversation.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    // MARK: - Private Methods
    
    private func executeSkillCommand(_ command: String) async {
        // 解析命令: /skill_name param1 param2
        let components = command.dropFirst().split(separator: " ", maxSplits: 1)
        guard let skillName = components.first?.description else { return }
        
        var parameters: [String: String] = [:]
        if components.count > 1 {
            let args = components[1].split(separator: " ")
            for (index, arg) in args.enumerated() {
                parameters["arg\(index + 1)"] = arg.description
            }
        }
        
        await executeSkill(skillName, parameters: parameters)
    }
    
    private func parseMentions(from text: String) -> [UUID] {
        // 简单实现：从文本中提取 @agent_name
        // 实际应该根据 agent 名称查找对应的 ID
        return []
    }
}
