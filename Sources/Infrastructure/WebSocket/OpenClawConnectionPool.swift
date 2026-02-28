import Foundation

// MARK: - OpenClaw Connection Pool

/// OpenClaw 连接池，管理多个 OpenClaw 实例的连接
actor OpenClawConnectionPool {
    static let shared = OpenClawConnectionPool()
    
    private var connections: [UUID: OpenClawConnection] = [:]
    private var connectionStates: [UUID: ConnectionState] = [:]
    private var instanceRepository: OpenClawInstanceRepository?
    private var eventBus: EventBus?
    
    // 订阅状态变化
    private var stateUpdateTask: Task<Void, Never>?
    
    // MARK: - Initialization
    
    func initialize(
        repository: OpenClawInstanceRepository,
        eventBus: EventBus
    ) async {
        self.instanceRepository = repository
        self.eventBus = eventBus
        
        // 监听连接事件 - 使用 AsyncStream
        stateUpdateTask = Task {
            let stream = await eventBus.subscribe(ConnectionStateChangedEvent.self)
            for await event in stream {
                await handleStateUpdate(event)
            }
        }
    }
    
    // MARK: - Connection Management
    
    func register(_ instance: OpenClawInstance, autoConnect: Bool = true) async {
        let connection = OpenClawConnection(
            instance: instance,
            secureStorage: SecureStorage.shared,
            eventBus: eventBus ?? .shared
        )
        connections[instance.id] = connection
        
        if autoConnect && instance.isEnabled {
            do {
                try await connection.connect()
                connectionStates[instance.id] = .connected(session: SessionInfo(
                    deviceToken: "",
                    tickIntervalMs: 15000,
                    connectedAt: Date()
                ))
            } catch {
                connectionStates[instance.id] = .error(.handshakeFailed(error.localizedDescription))
            }
        }
    }
    
    func unregister(_ instanceId: UUID) async {
        await connections[instanceId]?.disconnect()
        connections.removeValue(forKey: instanceId)
        connectionStates.removeValue(forKey: instanceId)
    }
    
    func connection(for instanceId: UUID) -> OpenClawConnection? {
        connections[instanceId]
    }
    
    func connection(forAgent agentId: UUID) async -> OpenClawConnection? {
        guard let repository = instanceRepository else { return nil }
        
        // 获取所有连接
        for (instanceId, connection) in connections {
            // 这里假设我们可以通过 instance 找到关联的 agent
            // 实际实现可能需要查询 AgentRepository
            if let instance = await repository.fetch(byId: instanceId) {
                // 简化处理：返回第一个可用连接
                _ = instance
                return connection
            }
        }
        return nil
    }
    
    func allConnections() -> [UUID: OpenClawConnection] {
        connections
    }
    
    func connectedInstances() -> [UUID] {
        connectionStates.compactMap { id, state in
            state.isConnected ? id : nil
        }
    }
    
    func state(for instanceId: UUID) -> ConnectionState {
        connectionStates[instanceId] ?? .disconnected
    }
    
    // MARK: - Batch Operations
    
    func connectAll() async {
        guard let repository = instanceRepository else { return }
        
        let instances = (try? await repository.fetchAll()) ?? []
        
        await withTaskGroup(of: Void.self) { group in
            for instance in instances where instance.isEnabled {
                group.addTask {
                    await self.register(instance, autoConnect: true)
                }
            }
        }
    }
    
    func disconnectAll() async {
        await withTaskGroup(of: Void.self) { group in
            for connection in connections.values {
                group.addTask {
                    await connection.disconnect()
                }
            }
        }
        connections.removeAll()
        connectionStates.removeAll()
    }
    
    func broadcast<T: Codable>(
        method: String,
        params: T
    ) async -> [UUID: Result<Data, Error>] {
        var results: [UUID: Result<Data, Error>] = [:]
        
        await withTaskGroup(of: (UUID, Result<Data, Error>).self) { group in
            for (instanceId, connection) in connections {
                guard await connection.state.isConnected else { continue }
                
                group.addTask {
                    do {
                        let result: JSONRPCResponse<Data> = try await connection.request(
                            method: method,
                            params: params
                        )
                        if let payload = result.payload {
                            return (instanceId, .success(payload))
                        } else {
                            return (instanceId, .failure(ConnectionError.serverError("Empty payload")))
                        }
                    } catch {
                        return (instanceId, .failure(error))
                    }
                }
            }
            
            for await (instanceId, result) in group {
                results[instanceId] = result
            }
        }
        
        return results
    }
    
    // MARK: - Private Methods
    
    private func handleStateUpdate(_ event: ConnectionStateChangedEvent) async {
        connectionStates[event.instanceId] = event.newState
        
        // 自动重连逻辑
        if case .error(let error) = event.newState {
            if case .pairingRequired = error {
                // 需要配对，通知 UI
                await eventBus?.publish(PairingRequiredEvent(
                    instanceId: event.instanceId,
                    pairingCode: "EXTRACT_FROM_ERROR"
                ))
            }
        }
    }
}
