import Foundation

// MARK: - Skill Executor

/// Skill 执行器
actor SkillExecutor {
    private let connectionPool: OpenClawConnectionPool
    private let registry: SkillRegistry
    private let approvalHandler: ApprovalHandler
    private let eventBus: EventBus
    
    // 执行中的任务
    private var activeExecutions: [String: Task<SkillResult, Error>] = [:]
    
    init(
        connectionPool: OpenClawConnectionPool,
        registry: SkillRegistry,
        approvalHandler: ApprovalHandler,
        eventBus: EventBus
    ) {
        self.connectionPool = connectionPool
        self.registry = registry
        self.approvalHandler = approvalHandler
        self.eventBus = eventBus
    }
    
    // MARK: - Skill Discovery
    
    func discoverSkills(for instanceId: UUID) async throws -> [Skill] {
        guard let connection = await connectionPool.connection(for: instanceId) else {
            throw SkillError.instanceNotConnected
        }
        
        let response: SkillsBinsResponse = try await connection.request(
            method: OpenClawMethod.skillsBins,
            params: EmptyParams()
        )
        
        let skills = response.bins.map { bin in
            Skill(
                name: bin.name,
                description: bin.description,
                parameters: bin.parameters.map { param in
                    SkillParameter(
                        name: param.name,
                        type: parseParameterType(param.type),
                        description: param.description,
                        required: param.required,
                        defaultValue: param.default
                    )
                },
                requiresApproval: bin.requiresApproval ?? false,
                dangerous: bin.dangerous ?? false,
                timeout: bin.timeout ?? 30.0
            )
        }
        
        await registry.updateSkills(for: instanceId, skills: skills)
        return skills
    }
    
    // MARK: - Skill Execution
    
    func execute(
        skillName: String,
        parameters: [String: String],
        context: ExecutionContext
    ) async throws -> SkillExecution {
        let executionId = UUID().uuidString
        
        // 获取 Skill 信息
        guard let skill = await registry.getSkill(
            name: skillName,
            in: context.instanceId
        ) else {
            throw SkillError.skillNotFound(skillName)
        }
        
        // 验证参数
        try validateParameters(skill: skill, provided: parameters)
        
        // 检查是否需要审批
        if skill.requiresApproval || skill.dangerous {
            let approved = try await approvalHandler.requestApproval(
                executionId: executionId,
                skill: skill,
                parameters: parameters,
                context: context
            )
            
            guard approved else {
                return SkillExecution(
                    id: executionId,
                    skillName: skillName,
                    status: .cancelled,
                    result: nil,
                    startedAt: Date(),
                    completedAt: Date()
                )
            }
        }
        
        // 创建执行任务
        let task = Task {
            try await performExecution(
                executionId: executionId,
                skill: skill,
                parameters: parameters,
                context: context
            )
        }
        
        activeExecutions[executionId] = task
        
        // 发布开始事件
        await eventBus.publish(SkillExecutionStartedEvent(
            executionId: executionId,
            skillName: skillName,
            parameters: parameters,
            context: context
        ))
        
        do {
            let result = try await task.value
            activeExecutions.removeValue(forKey: executionId)
            
            await eventBus.publish(SkillExecutionCompletedEvent(
                executionId: executionId,
                skillName: skillName,
                result: result
            ))
            
            return SkillExecution(
                id: executionId,
                skillName: skillName,
                status: .completed,
                result: result,
                startedAt: Date(),
                completedAt: Date()
            )
        } catch {
            activeExecutions.removeValue(forKey: executionId)
            
            await eventBus.publish(SkillExecutionFailedEvent(
                executionId: executionId,
                skillName: skillName,
                error: error.localizedDescription
            ))
            
            throw error
        }
    }
    
    func cancel(executionId: String) async {
        activeExecutions[executionId]?.cancel()
        activeExecutions.removeValue(forKey: executionId)
    }
    
    // MARK: - Private Methods
    
    private func performExecution(
        executionId: String,
        skill: Skill,
        parameters: [String: String],
        context: ExecutionContext
    ) async throws -> SkillResult {
        guard let connection = await connectionPool.connection(for: context.instanceId) else {
            throw SkillError.instanceNotConnected
        }
        
        // 构建执行参数
        let execParams = SkillExecuteParams(
            name: skill.name,
            args: parameters,
            timeout: skill.timeout,
            context: [
                "conversation_id": context.conversationId.uuidString,
                "execution_id": executionId
            ]
        )
        
        // 发送执行请求
        let response: SkillExecuteResponse = try await withTimeout(skill.timeout) {
            try await connection.request(
                method: OpenClawMethod.skillExecute,
                params: execParams
            )
        }
        
        let artifacts = response.artifacts?.map { artifact in
            Artifact(
                type: ArtifactType(rawValue: artifact.type) ?? .file,
                name: artifact.name,
                url: artifact.url,
                data: artifact.data?.data(using: .utf8)
            )
        }
        
        return SkillResult(
            success: response.success,
            output: response.output,
            error: response.error,
            artifacts: artifacts
        )
    }
    
    private func validateParameters(skill: Skill, provided: [String: String]) throws {
        for param in skill.parameters where param.required {
            guard provided[param.name] != nil else {
                throw SkillError.missingRequiredParameter(param.name)
            }
        }
    }
    
    private func parseParameterType(_ type: String) -> ParameterType {
        switch type {
        case "string": return .string
        case "number": return .number
        case "boolean": return .boolean
        case "file": return .file
        default: return .string
        }
    }
    
    private func withTimeout<T>(
        _ timeout: TimeInterval,
        operation: @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw SkillError.executionTimeout
            }
            
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}

// MARK: - Skill Registry

actor SkillRegistry {
    private var skills: [UUID: [Skill]] = [:]  // instanceId -> skills
    private var lastUpdate: [UUID: Date] = [:]
    
    func updateSkills(for instanceId: UUID, skills: [Skill]) {
        self.skills[instanceId] = skills
        self.lastUpdate[instanceId] = Date()
    }
    
    func getSkills(for instanceId: UUID) -> [Skill] {
        skills[instanceId] ?? []
    }
    
    func getSkill(name: String, in instanceId: UUID) -> Skill? {
        skills[instanceId]?.first { $0.name == name }
    }
    
    func needsRefresh(for instanceId: UUID) -> Bool {
        guard let last = lastUpdate[instanceId] else { return true }
        return Date().timeIntervalSince(last) > 3600  // 1小时刷新
    }
}

// MARK: - Approval Handler

actor ApprovalHandler {
    private var pendingApprovals: [String: PendingApproval] = [:]
    
    struct PendingApproval {
        let executionId: String
        let skill: Skill
        let parameters: [String: String]
        let context: ExecutionContext
        let continuation: CheckedContinuation<Bool, Error>
        let createdAt: Date
    }
    
    func requestApproval(
        executionId: String,
        skill: Skill,
        parameters: [String: String],
        context: ExecutionContext
    ) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            let approval = PendingApproval(
                executionId: executionId,
                skill: skill,
                parameters: parameters,
                context: context,
                continuation: continuation,
                createdAt: Date()
            )
            
            pendingApprovals[executionId] = approval
            
            // 发布审批请求事件（UI 监听）
            Task {
                await EventBus.shared.publish(ApprovalRequestedEvent(
                    executionId: executionId,
                    skill: skill,
                    parameters: parameters,
                    context: context,
                    timeout: 300  // 5分钟超时
                ))
                
                // 设置超时
                Task {
                    try? await Task.sleep(nanoseconds: 300 * 1_000_000_000)
                    await self.timeout(executionId: executionId)
                }
            }
        }
    }
    
    func resolve(executionId: String, approved: Bool) {
        guard let pending = pendingApprovals.removeValue(forKey: executionId) else {
            return
        }
        pending.continuation.resume(returning: approved)
    }
    
    private func timeout(executionId: String) async {
        guard let pending = pendingApprovals.removeValue(forKey: executionId) else {
            return
        }
        pending.continuation.resume(throwing: SkillError.approvalTimeout)
    }
}

// MARK: - Skill Execution

struct SkillExecution: Sendable {
    let id: String
    let skillName: String
    let status: ExecutionStatus
    let result: SkillResult?
    let startedAt: Date
    let completedAt: Date?
}

enum ExecutionStatus: String, Sendable {
    case pending
    case running
    case awaitingApproval
    case completed
    case failed
    case cancelled
}

// MARK: - Skill Error

enum SkillError: Error, CustomStringConvertible {
    case instanceNotConnected
    case skillNotFound(String)
    case missingRequiredParameter(String)
    case approvalTimeout
    case executionTimeout
    case invalidParameterType(String, expected: String, got: String)
    
    var localizedDescription: String {
        switch self {
        case .instanceNotConnected:
            return "实例未连接"
        case .skillNotFound(let name):
            return "Skill 不存在: \(name)"
        case .missingRequiredParameter(let name):
            return "缺少必需参数: \(name)"
        case .approvalTimeout:
            return "审批超时"
        case .executionTimeout:
            return "执行超时"
        case .invalidParameterType(let name, let expected, let got):
            return "参数类型错误: \(name) (期望: \(expected), 实际: \(got))"
        }
    }
    
    var description: String {
        localizedDescription
    }
}
