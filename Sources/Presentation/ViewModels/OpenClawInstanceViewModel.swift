import Foundation

// MARK: - OpenClaw Instance ViewModel

@Observable
final class OpenClawInstanceViewModel {
    private let repository: OpenClawInstanceRepository
    private let connectionPool: OpenClawConnectionPool
    private let eventBus: EventBus
    
    var instances: [OpenClawInstance] = []
    var isLoading = false
    var errorMessage: String?
    var showPairingCode: String?
    var selectedInstance: OpenClawInstance?
    
    init(
        repository: OpenClawInstanceRepository,
        connectionPool: OpenClawConnectionPool = .shared,
        eventBus: EventBus = .shared
    ) {
        self.repository = repository
        self.connectionPool = connectionPool
        self.eventBus = eventBus
    }
    
    // MARK: - Public Methods
    
    @MainActor
    func loadInstances() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            instances = try await repository.fetchAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func addInstance(name: String, baseURL: String, authToken: String?) async {
        let instance = OpenClawInstance(
            name: name,
            baseURL: baseURL,
            authToken: authToken
        )
        
        do {
            try await repository.save(instance)
            
            // 注册并连接
            await connectionPool.register(instance, autoConnect: true)
            
            await loadInstances()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func deleteInstance(_ instance: OpenClawInstance) async {
        do {
            // 断开连接
            await connectionPool.unregister(instance.id)
            
            // 删除存储
            try await repository.delete(instance.id)
            
            await loadInstances()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    @MainActor
    func connect(_ instance: OpenClawInstance) async {
        await connectionPool.register(instance, autoConnect: true)
        await loadInstances()
    }
    
    @MainActor
    func disconnect(_ instance: OpenClawInstance) async {
        await connectionPool.unregister(instance.id)
        await loadInstances()
    }
    
    @MainActor
    func getConnectionState(for instance: OpenClawInstance) async -> ConnectionState {
        await connectionPool.state(for: instance.id)
    }
    
    @MainActor
    func setupEventHandlers() async {
        // 监听配对请求
        _ = await eventBus.subscribe(PairingRequiredEvent.self) { [weak self] event in
            await MainActor.run {
                self?.showPairingCode = event.pairingCode
            }
        }
        
        // 监听连接状态变化
        _ = await eventBus.subscribe(ConnectionStateChangedEvent.self) { [weak self] _ in
            await MainActor.run {
                guard let self = self else { return }
                Task {
                    await self.loadInstances()
                }
            }
        }
    }
}
