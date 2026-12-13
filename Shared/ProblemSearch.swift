import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ProblemSearchError: LocalizedError {
    case emptyQuestion
    case configureDeepSeek
    case responseFormat

    var errorDescription: String? {
        switch self {
        case .emptyQuestion: "请输入题干。"
        case .configureDeepSeek: "应用内搜题需要官方 DeepSeek API。可先设置连接，或使用网页搜索。"
        case .responseFormat: "搜索服务返回的数据无法读取，请稍后重试。"
        }
    }
}

struct ProblemSearchResult: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let title: String
    let snippet: String
}

struct ProblemSearchClient {
    private static let sites = ["zybang.com", "zuoyebang.com"]
    private static let siteFilter = sites.map { "site:\($0)" }.joined(separator: " OR ")
    private static let endpoint = URL(string: "https://api.deepseek.com/v1/tools/search")!
    private static let queryLimit = 128
    private static let questionLimit = queryLimit - siteFilter.unicodeScalars.count - 1

    private struct Payload: Encodable {
        let query: String
        let ori_question: String
        let count = 12
        let need_content = false
    }

    private struct Response: Decodable {
        struct Entry: Decodable {
            let url: String?
            let title: String?
            let snippet: String?
        }
        let results: [Entry]
    }

    static func isConfigured(_ settings: APISettings, hasKey: Bool) -> Bool {
        !settings.demoMode && hasKey && settings.sharesOrigin(with: ModelProvider.deepseek.defaults)
    }

    static func shortensQuery(_ question: String) -> Bool {
        normalizedQuestion(question).unicodeScalars.count > questionLimit
    }

    static func browserURL(for question: String) -> URL? {
        let text = normalizedQuestion(question)
        guard !text.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.bing.com"
        components.path = "/search"
        let excerpt = String(text.unicodeScalars.prefix(300))
        components.queryItems = [URLQueryItem(name: "q", value: "\(excerpt) \(siteFilter)")]
        // Web search forms interpret literal plus signs as spaces.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    func request(question: String, key: String) throws -> URLRequest {
        let text = Self.normalizedQuestion(question)
        guard !text.isEmpty else { throw ProblemSearchError.emptyQuestion }
        let apiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw ProblemSearchError.configureDeepSeek }
        let keywords = String(text.unicodeScalars.prefix(Self.questionLimit))
        let original = String(text.unicodeScalars.prefix(Self.queryLimit))
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Payload(query: "\(keywords) \(Self.siteFilter)", ori_question: original))
        return request
    }

    func search(_ question: String, key: String) async throws -> [ProblemSearchResult] {
        let request = try request(question: question, key: key)
        let data = try await APIClient.responseData(for: request)
        return try decode(data)
    }

    func decode(_ data: Data) throws -> [ProblemSearchResult] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ProblemSearchError.responseFormat
        }
        var seen = Set<URL>()
        var results: [ProblemSearchResult] = []
        for entry in response.results {
            guard let raw = entry.url, let url = Self.sourceURL(raw),
                  seen.insert(url).inserted else { continue }
            let title = (entry.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = (entry.snippet ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(ProblemSearchResult(url: url, title: title.isEmpty ? "作业帮网页" : String(title.prefix(160)),
                                               snippet: String(snippet.prefix(700))))
            if results.count == 12 { break }
        }
        return results
    }

    private static func normalizedQuestion(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func sourceURL(_ text: String) -> URL? {
        guard text.utf8.count <= 4_096, var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host?.lowercased(), components.user == nil, components.password == nil,
              components.port == nil || components.port == (scheme == "http" ? 80 : 443),
              sites.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        components.scheme = "https"
        components.host = host
        components.port = nil
        components.fragment = nil
        return components.url
    }
}
