import Foundation

// MARK: - Webhook Client

actor WebhookClient {
    private let session: URLSession
    
    init(session: URLSession = .shared) {
        self.session = session
    }
    
    func sendMessage(_ message: Message, to url: String) async throws -> WebhookResponse {
        // TODO: 实际实现
        // 模拟成功响应
        try await Task.sleep(nanoseconds: 500_000_000)
        return WebhookResponse(
            id: UUID().uuidString,
            clientId: message.clientId.uuidString,
            timestamp: Date().timeIntervalSince1970
        )
    }
}

struct WebhookResponse {
    let id: String
    let clientId: String
    let timestamp: TimeInterval
}