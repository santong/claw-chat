import Foundation

// MARK: - Message Queue

actor MessageQueue {
    static let shared = MessageQueue()
    
    private var isProcessing = false
    private let retryIntervals: [TimeInterval] = [1, 2, 5, 10, 30]
    private let maxRetries = 5
    
    private var messageRepository: MessageRepository?
    private var sendUseCase: SendMessageUseCase?
    
    func configure(
        messageRepository: MessageRepository,
        sendUseCase: SendMessageUseCase
    ) {
        self.messageRepository = messageRepository
        self.sendUseCase = sendUseCase
    }
    
    /// 将消息加入队列
    func enqueue(_ messageId: UUID) {
        Task {
            await processQueue()
        }
    }
    
    /// 网络恢复后恢复发送
    func resumeAfterNetworkRecovery() async {
        guard !isProcessing else { return }
        await processQueue()
    }
    
    // MARK: - Private
    
    private func processQueue() async {
        guard let messageRepository = messageRepository,
              let sendUseCase = sendUseCase else {
            return
        }
        
        isProcessing = true
        defer { isProcessing = false }
        
        let pendingMessages = (try? await messageRepository.fetchPendingMessages()) ?? []
        
        print("[Network] Processing \(pendingMessages.count) pending messages")
        
        for message in pendingMessages {
            // 检查是否应该处理（根据重试计划）
            guard await shouldProcess(message) else { continue }
            
            do {
                try await attemptSend(message, using: sendUseCase)
            } catch {
                await scheduleRetry(message, error: error)
            }
        }
    }
    
    private func shouldProcess(_ message: Message) async -> Bool {
        // TODO: 检查重试计划，如果设置了 nextRetryAt，需要等待
        return true
    }
    
    private func attemptSend(
        _ message: Message,
        using useCase: SendMessageUseCase
    ) async throws {
        print("[Network] Retrying message: \(message.id)")
        _ = try await useCase.retry(message)
    }
    
    private func scheduleRetry(_ message: Message, error: Error) async {
        guard let messageRepository = messageRepository else { return }
        
        // 获取当前重试次数
        let retryCount = await getRetryCount(for: message.id)
        
        guard retryCount < maxRetries else {
            // 超过最大重试次数，标记为永久失败
            print("[Network] Message \(message.id) exceeded max retries")
            try? await messageRepository.updateState(id: message.id, to: .failed)
            return
        }
        
        // 计算下次重试时间（指数退避）
        let delay = retryIntervals[min(retryCount, retryIntervals.count - 1)]
        let nextRetry = Date().addingTimeInterval(delay)
        
        print("[Network] Scheduling retry for message \(message.id) in \(delay)s")
        
        await updateRetrySchedule(messageId: message.id, count: retryCount + 1, nextRetry: nextRetry)
        
        // 延迟后重试
        Task {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            enqueue(message.id)
        }
    }
    
    private func getRetryCount(for messageId: UUID) async -> Int {
        // TODO: 从 PendingOperation 表中查询
        return 0
    }
    
    private func updateRetrySchedule(
        messageId: UUID,
        count: Int,
        nextRetry: Date
    ) async {
        // TODO: 保存到 PendingOperation 表
    }
}

// MARK: - Network Monitor

import Network

actor NetworkMonitor {
    static let shared = NetworkMonitor()
    
    private(set) var isOnline = true
    private(set) var connectionType: ConnectionType = .unknown
    
    private var monitor: NWPathMonitor?
    
    enum ConnectionType {
        case wifi
        case cellular
        case ethernet
        case unknown
    }
    
    func startMonitoring() {
        monitor = NWPathMonitor()
        monitor?.pathUpdateHandler = { [weak self] path in
            Task {
                await self?.handlePathUpdate(path)
            }
        }
        monitor?.start(queue: DispatchQueue.global())
    }
    
    func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
    }
    
    private func handlePathUpdate(_ path: NWPath) async {
        let wasOnline = isOnline
        
        isOnline = path.status == .satisfied
        
        if path.usesInterfaceType(.wifi) {
            connectionType = .wifi
        } else if path.usesInterfaceType(.cellular) {
            connectionType = .cellular
        } else if path.usesInterfaceType(.wiredEthernet) {
            connectionType = .ethernet
        } else {
            connectionType = .unknown
        }
        
        print("[Network] Network status: \(isOnline ? "online" : "offline") (\(connectionType))")
        
        if !wasOnline && isOnline {
            // 网络恢复，触发同步
            print("[Network] Network recovered, resuming message queue")
            await MessageQueue.shared.resumeAfterNetworkRecovery()
        } else if wasOnline && !isOnline {
            // 网络断开
            print("[Network] Network disconnected")
        }
    }
}

// MARK: - Event Bus

actor EventBus {
    static let shared = EventBus()
    
    private var handlers: [String: [(Any) async -> Void]] = [:]
    
    func subscribe<T>(to event: Event<T>, handler: @escaping (T) async -> Void) {
        let key = String(describing: event)
        if handlers[key] == nil {
            handlers[key] = []
        }
        handlers[key]?.append { value in
            if let typedValue = value as? T {
                await handler(typedValue)
            }
        }
    }
    
    func publish<T>(_ event: Event<T>, value: T) async {
        let key = String(describing: event)
        guard let eventHandlers = handlers[key] else { return }
        
        for handler in eventHandlers {
            await handler(value)
        }
    }
}

struct Event<T> {
    let name: String
}

extension Event {
    static var networkStatusChanged: Event<NetworkStatus> {
        Event<NetworkStatus>(name: "networkStatusChanged")
    }
    static var agentBecameUnavailable: Event<UUID?> {
        Event<UUID?>(name: "agentBecameUnavailable")
    }
    static var conflictResolved: Event<UUID> {
        Event<UUID>(name: "conflictResolved")
    }
}

enum NetworkStatus {
    case online
    case offline
}
