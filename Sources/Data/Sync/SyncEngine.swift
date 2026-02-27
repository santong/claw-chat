import Foundation

// MARK: - Conflict Resolver

/// 冲突解决器 - 处理本地和远程消息的冲突
actor ConflictResolver {
    
    /// 解决消息冲突
    /// - Parameters:
    ///   - local: 本地消息
    ///   - remote: 远程消息
    /// - Returns: 解决后的消息
    func resolve(local: Message, remote: Message) -> Message {
        // 默认策略：以服务器为准，但保留本地编辑
        var resolved = remote
        // 如果本地有未同步的编辑，可以在这里合并
        return resolved
    }
}

// MARK: - Task Cancellable Support

protocol CancellableTask {
    func cancel()
}

// MARK: - Improved Sync Engine

actor SyncEngine {
    private let messageRepository: MessageRepository
    private let conversationRepository: ConversationRepository
    private let networkService: NetworkService
    private let conflictResolver: ConflictResolver
    
    private var isSyncing = false
    private var syncTask: Task<Void, Never>?
    
    init(
        messageRepository: MessageRepository,
        conversationRepository: ConversationRepository,
        networkService: NetworkService,
        conflictResolver: ConflictResolver = ConflictResolver()
    ) {
        self.messageRepository = messageRepository
        self.conversationRepository = conversationRepository
        self.networkService = networkService
        self.conflictResolver = conflictResolver
    }
    
    /// 启动自动同步
    func startAutoSync(interval: TimeInterval = AppConfiguration.defaultSyncInterval) {
        syncTask?.cancel()
        
        syncTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self else { break }
                
                await self.syncAllConversations()
                
                // 使用可取消的 sleep
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    // Task cancelled
                    break
                }
            }
        }
    }
    
    /// 停止自动同步
    func stopAutoSync() {
        syncTask?.cancel()
        syncTask = nil
    }
    
    /// 同步所有会话
    func syncAllConversations() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        
        let conversations = (try? await conversationRepository.fetchAll()) ?? []
        
        await withTaskGroup(of: Void.self) { group in
            for conversation in conversations {
                group.addTask { [weak self] in
                    guard let self = self else { return }
                    do {
                        try await self.syncConversation(conversation.id)
                    } catch {
                        print("[Sync] Failed to sync conversation \(conversation.id): \(error)")
                    }
                }
            }
        }
    }
    
    /// 同步指定会话
    func syncConversation(_ conversationId: UUID) async throws {
        // 检查取消
        try Task.checkCancellation()
        
        // 1. 推送本地更改
        try await pushLocalChanges(conversationId)
        
        // 检查取消
        try Task.checkCancellation()
        
        // 2. 拉取服务器更新
        try await pullServerChanges(conversationId)
    }
    
    /// 处理服务器推送的消息
    func handleServerPush(_ serverMessage: Message) async {
        await processIncomingMessage(serverMessage)
    }
    
    // MARK: - Private Methods
    
    private func pushLocalChanges(_ conversationId: UUID) async throws {
        let pendingMessages = (try? await messageRepository.fetchPendingMessages()) ?? []
        
        for message in pendingMessages where message.conversationId == conversationId {
            // 检查取消
            try Task.checkCancellation()
            
            do {
                // 构建端点
                let endpoint = try Endpoint(
                    baseURL: AppConfiguration.defaultWebhookBaseURL,
                    path: "/webhook/\(message.conversationId)",
                    method: .post,
                    body: try JSONEncoder().encode(message)
                )
                
                let response: ServerMessageResponse = try await networkService.request(endpoint)
                
                // 更新本地状态为已同步
                var syncedMessage = message
                syncedMessage.state = .delivered
                syncedMessage.serverId = response.id
                try await messageRepository.update(syncedMessage)
                
            } catch {
                // 保留 pending 状态，下次再试
                print("[Sync] Failed to push message \(message.id): \(error)")
            }
        }
    }
    
    private func pullServerChanges(_ conversationId: UUID) async throws {
        guard let conversation = try? await conversationRepository.fetch(byId: conversationId) else {
            return
        }
        
        // 检查取消
        try Task.checkCancellation()
        
        // TODO: 实现分页拉取
        print("[Sync] Pulling changes for conversation \(conversationId), \(conversation.title)")
    }
    
    private func processIncomingMessage(_ serverMessage: Message) async {
        // 1. 检查本地是否已存在
        if let localMessage = try? await messageRepository.fetch(byClientId: serverMessage.clientId) {
            // 2. 冲突检测与解决
            if serverMessage.version > localMessage.version {
                // 服务器版本更新，覆盖本地
                try? await messageRepository.update(serverMessage)
                print("[Sync] Updated message \(serverMessage.id) with server version")
                
            } else if serverMessage.version == localMessage.version {
                // 版本相同但内容不同（并发修改）
                let resolved = await conflictResolver.resolve(
                    local: localMessage,
                    remote: serverMessage
                )
                try? await messageRepository.update(resolved)
                
                // 通知 UI 有冲突被解决
                await EventBus.shared.publish(.conflictResolved, value: resolved.id)
                
            } else {
                // 本地版本更新，忽略服务器
                print("[Sync] Ignoring older server version for message \(serverMessage.id)")
            }
        } else {
            // 3. 本地不存在，直接保存
            try? await messageRepository.save(serverMessage)
            print("[Sync] Saved new message \(serverMessage.id) from server")
        }
    }
}

// MARK: - Server Response Models

struct ServerMessageResponse: Codable {
    let id: String
    let clientId: String
    let timestamp: TimeInterval
}