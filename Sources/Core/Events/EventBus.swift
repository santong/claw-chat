import Foundation

// MARK: - Event Bus

/// 全局事件总线，用于组件间通信
actor EventBus {
    static let shared = EventBus()
    
    private var handlers: [String: [EventHandler]] = [:]
    private var continuations: [String: [CheckedContinuation<any Sendable, Never>]] = [:]
    
    private struct EventHandler {
        let id: String
        let handler: (any Sendable) async -> Void
    }
    
    // MARK: - Publish
    
    func publish(_ event: some Sendable) async {
        let eventType = String(describing: type(of: event))
        
        // 调用注册的处理器
        if let handlers = handlers[eventType] {
            for handler in handlers {
                await handler.handler(event)
            }
        }
        
        // 恢复等待的 continuation
        if let waiting = continuations[eventType] {
            for continuation in waiting {
                continuation.resume(returning: event)
            }
            continuations.removeValue(forKey: eventType)
        }
    }
    
    // MARK: - Subscribe with AsyncStream (推荐)
    
    /// 订阅特定类型的事件，返回 AsyncStream
    /// 符合架构设计，支持 for await 语法
    func subscribe<T: Sendable>(_ eventType: T.Type) -> AsyncStream<T> {
        let eventTypeName = String(describing: eventType)
        
        return AsyncStream { continuation in
            // 创建存储容器以在闭包中保持引用
            let wrapper = EventHandlerWrapper()
            
            let handlerId = UUID().uuidString
            let eventHandler = EventHandler(id: handlerId) { event in
                if let typedEvent = event as? T {
                    continuation.yield(typedEvent)
                }
            }
            
            // 存储 handler
            wrapper.handlerId = handlerId
            wrapper.eventTypeName = eventTypeName
            handlers[eventTypeName, default: []].append(eventHandler)
            
            // 当 stream 结束时清理
            continuation.onTermination = { [weak self] _ in
                guard let self = self else { return }
                Task {
                    await self.removeHandler(handlerId, for: eventTypeName)
                }
            }
        }
    }
    
    /// 使用 handler 订阅（兼容旧代码）
    func subscribe<T: Sendable>(
        _ eventType: T.Type,
        handler: @escaping (T) async -> Void
    ) -> String {
        let eventTypeName = String(describing: eventType)
        let handlerId = UUID().uuidString
        
        let eventHandler = EventHandler(id: handlerId) { event in
            if let typedEvent = event as? T {
                await handler(typedEvent)
            }
        }
        
        handlers[eventTypeName, default: []].append(eventHandler)
        return handlerId
    }
    
    /// 取消订阅
    func unsubscribe<T: Sendable>(_ eventType: T.Type, handlerId: String) {
        let eventTypeName = String(describing: eventType)
        handlers[eventTypeName]?.removeAll { $0.id == handlerId }
    }
    
    /// 等待下一个事件（一次性）
    func waitFor<T: Sendable>(_ eventType: T.Type) async -> T {
        let eventTypeName = String(describing: eventType)
        
        return await withCheckedContinuation { continuation in
            Task {
                self.continuations[eventTypeName, default: []].append(continuation)
            }
        } as! T
    }
    
    // MARK: - Private Helpers
    
    private func addHandler(_ handler: EventHandler, for eventTypeName: String) {
        handlers[eventTypeName, default: []].append(handler)
    }
    
    private func removeHandler(_ handlerId: String, for eventTypeName: String) {
        handlers[eventTypeName]?.removeAll { $0.id == handlerId }
    }
}

// MARK: - Event Handler Wrapper

/// 用于在 AsyncStream 中保持 handler 引用的包装类
private final class EventHandlerWrapper: @unchecked Sendable {
    var handlerId: String?
    var eventTypeName: String?
    
    init() {}
}

// MARK: - Events

struct ConnectionStateChangedEvent: Sendable {
    let instanceId: UUID
    let newState: ConnectionState
}

struct PairingRequiredEvent: Sendable {
    let instanceId: UUID
    let pairingCode: String
}

struct ConnectionEstablishedEvent: Sendable {
    let instanceId: UUID
}

struct ConnectionClosedEvent: Sendable {
    let instanceId: UUID
    let reason: DisconnectReason
}

struct ProtocolErrorEvent: Sendable {
    let instanceId: UUID
    let rawData: String
}

struct OpenClawEvent: Sendable {
    let instanceId: UUID
    let event: String
    let payload: Data
}

struct MessageReceivedEvent: Sendable {
    let message: Message
}

struct MessageTypingEvent: Sendable {
    let conversationId: UUID
    let agentId: UUID
    let delta: String
    let currentText: String
}

struct MessageErrorEvent: Sendable {
    let conversationId: UUID
    let agentId: UUID
    let error: String
}

struct RoutingCompletedEvent: Sendable {
    let conversationId: UUID
    let strategy: String
    let agentCount: Int
    let responseCount: Int
    let duration: TimeInterval
}

struct RoutingPartialFailureEvent: Sendable {
    let conversationId: UUID
    let originalMessage: Message
    let errors: [UUID: Error]
}

struct SkillExecutionStartedEvent: Sendable {
    let executionId: String
    let skillName: String
    let parameters: [String: String]
    let context: ExecutionContext
}

struct SkillExecutionCompletedEvent: Sendable {
    let executionId: String
    let skillName: String
    let result: SkillResult
}

struct SkillExecutionFailedEvent: Sendable {
    let executionId: String
    let skillName: String
    let error: String
}

struct ApprovalRequestedEvent: Sendable {
    let executionId: String
    let skill: Skill
    let parameters: [String: String]
    let context: ExecutionContext
    let timeout: TimeInterval
}

struct ApprovalResolvedEvent: Sendable {
    let executionId: String
    let approved: Bool
}

// MARK: - Execution Context

struct ExecutionContext: Sendable {
    let conversationId: UUID
    let instanceId: UUID
    let agentId: UUID
    let userId: UUID
}
