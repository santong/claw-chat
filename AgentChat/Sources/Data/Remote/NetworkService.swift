import Foundation

// MARK: - Safe Network Service

actor NetworkService {
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    
    init(session: URLSession = .shared) {
        self.session = session
        
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
        self.decoder.keyDecodingStrategy = .convertFromSnakeCase
        
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.encoder.keyEncodingStrategy = .convertToSnakeCase
    }
    
    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        let (data, response) = try await session.data(for: endpoint.urlRequest)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.network(.invalidResponse)
        }
        
        switch httpResponse.statusCode {
        case 200...299:
            do {
                return try decoder.decode(T.self, from: data)
            } catch {
                throw AppError.decodingFailed(error)
            }
        case 401:
            throw AppError.network(.tlsFailure)
        case 408, 504:
            throw AppError.network(.timeout(retryable: true))
        case 429:
            throw AppError.network(.timeout(retryable: true))
        case 500...599:
            throw AppError.network(.serverError(code: httpResponse.statusCode))
        default:
            throw AppError.network(.serverError(code: httpResponse.statusCode))
        }
    }
    
    func requestVoid(_ endpoint: Endpoint) async throws {
        let (_, response) = try await session.data(for: endpoint.urlRequest)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AppError.network(.invalidResponse)
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw AppError.network(.serverError(code: httpResponse.statusCode))
        }
    }
}

// MARK: - Safe Endpoint

struct Endpoint {
    let baseURL: String
    let path: String
    let method: HTTPMethod
    let headers: [String: String]?
    let body: Data?
    let timeout: TimeInterval
    
    init(
        baseURL: String,
        path: String,
        method: HTTPMethod = .get,
        headers: [String: String]? = nil,
        body: Data? = nil,
        timeout: TimeInterval = AppConfiguration.defaultRequestTimeout
    ) {
        self.baseURL = baseURL
        self.path = path
        self.method = method
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
    
    var urlRequest: URLRequest {
        get throws {
            let fullURLString = baseURL + path
            guard let url = URL(string: fullURLString) else {
                throw AppError.invalidURL(fullURLString)
            }
            
            var request = URLRequest(url: url)
            request.httpMethod = method.rawValue
            request.httpBody = body
            request.timeoutInterval = timeout
            
            // 默认头
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            
            // 自定义头
            headers?.forEach { request.setValue($1, forHTTPHeaderField: $0) }
            
            return request
        }
    }
    
    enum HTTPMethod: String {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
        case patch = "PATCH"
    }
}