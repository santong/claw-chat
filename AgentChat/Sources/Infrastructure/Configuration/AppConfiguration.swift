import Foundation

// MARK: - Configuration

enum AppConfiguration {
    // API Endpoints
    static let aliyunASRURL = "https://nls-gateway.aliyuncs.com/stream/v1/asr"
    static let defaultWebhookBaseURL = "https://api.openclaw.ai"
    
    // Timeouts
    static let defaultRequestTimeout: TimeInterval = 30
    static let maxRecordingDuration: TimeInterval = 60
    static let minRecordingDuration: TimeInterval = 1
    
    // Retry
    static let maxRetryCount = 5
    static let retryIntervals: [TimeInterval] = [1, 2, 5, 10, 30]
    
    // Cache
    static let maxCacheSize = 100 * 1024 * 1024  // 100MB
    static let maxCacheFileAge: TimeInterval = 7 * 24 * 60 * 60  // 7 days
    static let maxMemoryCacheCount = 100
    static let maxMemoryCacheSize = 50 * 1024 * 1024  // 50MB
    
    // Sync
    static let defaultSyncInterval: TimeInterval = 30
    static let typingIndicatorTimeout: TimeInterval = 10
}

// MARK: - Errors

enum AppError: LocalizedError {
    case invalidURL(String)
    case encodingFailed(Error)
    case decodingFailed(Error)
    case network(NetworkError)
    case voice(VoiceError)
    case business(BusinessError)
    case data(DataError)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "无效的 URL: \(url)"
        case .encodingFailed(let error):
            return "编码失败: \(error.localizedDescription)"
        case .decodingFailed(let error):
            return "解码失败: \(error.localizedDescription)"
        case .network(let error):
            return error.localizedDescription
        case .voice(let error):
            return error.localizedDescription
        case .business(let error):
            return error.localizedDescription
        case .data(let error):
            return error.localizedDescription
        }
    }
}

enum NetworkError: LocalizedError {
    case offline
    case timeout(retryable: Bool)
    case dnsFailure
    case tlsFailure
    case serverError(code: Int)
    case invalidResponse
    case invalidURL
    
    var isRetryable: Bool {
        switch self {
        case .offline, .timeout, .serverError(let code) where code >= 500:
            return true
        default:
            return false
        }
    }
    
    var errorDescription: String? {
        switch self {
        case .offline:
            return "网络已断开"
        case .timeout:
            return "请求超时"
        case .dnsFailure:
            return "DNS 解析失败"
        case .tlsFailure:
            return "TLS 证书验证失败"
        case .serverError(let code):
            return "服务器错误: \(code)"
        case .invalidResponse:
            return "无效的响应"
        case .invalidURL:
            return "无效的 URL"
        }
    }
}

enum VoiceError: LocalizedError {
    case permissionDenied
    case invalidState(current: VoiceState)
    case recordingFailed
    case tooShort(duration: TimeInterval)
    case recognitionFailed
    case synthesisFailed
    case audioSessionFailed
    
    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "需要麦克风权限"
        case .invalidState(let state):
            return "无效的录音状态: \(state)"
        case .recordingFailed:
            return "录音失败"
        case .tooShort(let duration):
            return "录音时间太短 (\(String(format: "%.1f", duration))s)，请至少录制 1 秒"
        case .recognitionFailed:
            return "语音识别失败"
        case .synthesisFailed:
            return "语音合成失败"
        case .audioSessionFailed:
            return "音频会话配置失败"
        }
    }
}

enum BusinessError: LocalizedError {
    case webhookInvalid(URL)
    case agentUnavailable(UUID)
    case rateLimited(retryAfter: TimeInterval)
    case quotaExceeded
    
    var errorDescription: String? {
        switch self {
        case .webhookInvalid(let url):
            return "Webhook 配置无效: \(url)"
        case .agentUnavailable:
            return "Agent 当前不可用"
        case .rateLimited(let seconds):
            return "请求过于频繁，请 \(Int(seconds)) 秒后再试"
        case .quotaExceeded:
            return "API 配额已用完"
        }
    }
}

enum DataError: LocalizedError {
    case databaseCorrupted
    case migrationFailed
    case cacheMiss(key: String)
    case notFound
    case saveFailed(Error)
    
    var errorDescription: String? {
        switch self {
        case .databaseCorrupted:
            return "数据库损坏"
        case .migrationFailed:
            return "数据库迁移失败"
        case .cacheMiss:
            return "缓存未命中"
        case .notFound:
            return "数据不存在"
        case .saveFailed:
            return "保存失败"
        }
    }
}

// MARK: - Result Extensions

extension Result {
    func mapErrorToAppError() -> Result<Success, AppError> where Failure == Error {
        mapError { error in
            if let appError = error as? AppError {
                return appError
            }
            return AppError.encodingFailed(error)
        }
    }
}