import Foundation

// MARK: - OpenClaw 连接配置

/// OpenClaw 实例配置
/// 代表一个可连接的 OpenClaw Gateway (ws://host:18789)
struct OpenClawInstance: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    var name: String                    // 显示名称（如"家里NAS"）
    var baseURL: String                 // ws://host:18789
    var authToken: String?              // 初始配对 Token
    var deviceCredential: DeviceCredential?  // 配对后的设备凭证
    var isEnabled: Bool
    var capabilities: [GatewayCapability]
    var createdAt: Date
    var updatedAt: Date
    
    init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        authToken: String? = nil,
        deviceCredential: DeviceCredential? = nil,
        isEnabled: Bool = true,
        capabilities: [GatewayCapability] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.authToken = authToken
        self.deviceCredential = deviceCredential
        self.isEnabled = isEnabled
        self.capabilities = capabilities
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Device Credential

/// 设备凭证（配对后获得）
struct DeviceCredential: Codable, Sendable, Hashable {
    let deviceToken: String
    let role: GatewayRole
    let scopes: [GatewayScope]
    let issuedAt: Date
    let expiresAt: Date?
    
    init(
        deviceToken: String,
        role: GatewayRole,
        scopes: [GatewayScope],
        issuedAt: Date = Date(),
        expiresAt: Date? = nil
    ) {
        self.deviceToken = deviceToken
        self.role = role
        self.scopes = scopes
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }
}

// MARK: - Gateway Role

enum GatewayRole: String, Codable, Sendable, CaseIterable {
    case operator_ = "operator"          // 控制平面客户端
    case node = "node"                   // 能力宿主（本 App 暂不用）
    
    var displayName: String {
        switch self {
        case .operator_: return "操作员"
        case .node: return "节点"
        }
    }
}

// MARK: - Gateway Scope

enum GatewayScope: String, Codable, Sendable, CaseIterable {
    case read = "operator.read"
    case write = "operator.write"
    case admin = "operator.admin"
    case pairing = "operator.pairing"
    case approvals = "operator.approvals"
    
    var displayName: String {
        switch self {
        case .read: return "读取"
        case .write: return "写入"
        case .admin: return "管理"
        case .pairing: return "配对"
        case .approvals: return "审批"
        }
    }
}

// MARK: - Gateway Capability

enum GatewayCapability: String, Codable, Sendable, CaseIterable {
    case voice
    case camera
    case fileTransfer
    case notifications
    
    var displayName: String {
        switch self {
        case .voice: return "语音"
        case .camera: return "相机"
        case .fileTransfer: return "文件传输"
        case .notifications: return "通知"
        }
    }
}

// MARK: - Connection State

/// 连接状态
enum ConnectionState: Equatable, Sendable {
    case disconnected                    // 未连接
    case connecting(attempt: Int)        // 连接中（带重试次数）
    case handshaking                     // 已连接，正在握手
    case connected(session: SessionInfo) // 已连接并认证成功
    case reconnecting(attempt: Int, nextAt: Date) // 重连中
    case error(ConnectionError)          // 错误状态
    
    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
    
    var canSend: Bool {
        if case .connected = self { return true }
        return false
    }
    
    var displayText: String {
        switch self {
        case .disconnected:
            return "已断开"
        case .connecting(let attempt):
            return "连接中... (第\(attempt)次)"
        case .handshaking:
            return "认证中..."
        case .connected:
            return "已连接"
        case .reconnecting(let attempt, _):
            return "重连中... (第\(attempt)次)"
        case .error(let error):
            return "错误: \(error.localizedDescription)"
        }
    }
    
    static func == (lhs: ConnectionState, rhs: ConnectionState) -> Bool {
        switch (lhs, rhs) {
        case (.disconnected, .disconnected):
            return true
        case (.connecting(let l), .connecting(let r)):
            return l == r
        case (.handshaking, .handshaking):
            return true
        case (.connected, .connected):
            return true
        case (.reconnecting(let l1, _), .reconnecting(let r1, _)):
            return l1 == r1
        case (.error(let l), .error(let r)):
            return l.localizedDescription == r.localizedDescription
        default:
            return false
        }
    }
}

// MARK: - Session Info

struct SessionInfo: Sendable, Hashable {
    let deviceToken: String
    let tickIntervalMs: Int
    let connectedAt: Date
    let `protocol`: Int
    
    init(
        deviceToken: String,
        tickIntervalMs: Int,
        connectedAt: Date = Date(),
        protocol version: Int = 3
    ) {
        self.deviceToken = deviceToken
        self.tickIntervalMs = tickIntervalMs
        self.connectedAt = connectedAt
        self.protocol = version
    }
}

// MARK: - Connection Error

enum ConnectionError: Error, Sendable, CustomStringConvertible {
    case networkUnavailable
    case handshakeFailed(String)
    case authenticationFailed
    case protocolMismatch(required: Int, got: Int)
    case pairingRequired(String)          // 需要配对，附带配对码
    case serverError(String)
    case maxRetriesExceeded
    case invalidURL
    case encodingFailed
    case decodingFailed
    case requestTimeout
    
    var localizedDescription: String {
        switch self {
        case .networkUnavailable:
            return "网络不可用"
        case .handshakeFailed(let reason):
            return "握手失败: \(reason)"
        case .authenticationFailed:
            return "认证失败"
        case .protocolMismatch(let required, let got):
            return "协议不匹配 (需要: \(required), 实际: \(got))"
        case .pairingRequired(let code):
            return "需要配对 (配对码: \(code))"
        case .serverError(let message):
            return "服务器错误: \(message)"
        case .maxRetriesExceeded:
            return "超过最大重试次数"
        case .invalidURL:
            return "无效的 URL"
        case .encodingFailed:
            return "编码失败"
        case .decodingFailed:
            return "解码失败"
        case .requestTimeout:
            return "请求超时"
        }
    }
    
    var description: String {
        localizedDescription
    }
}

// MARK: - Disconnect Reason

enum DisconnectReason: Sendable {
    case manual
    case error(Error)
    case networkChange
    
    var displayText: String {
        switch self {
        case .manual:
            return "手动断开"
        case .error(let error):
            return "错误: \(error.localizedDescription)"
        case .networkChange:
            return "网络变化"
        }
    }
}
