import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ModelProvider: String, Codable, CaseIterable, Identifiable, Hashable {
    case deepseek, doubao, chatgpt

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek: "DeepSeek"
        case .doubao: "豆包"
        case .chatgpt: "ChatGPT"
        }
    }

    var defaults: APISettings {
        switch self {
        case .deepseek: APISettings()
        case .doubao: APISettings(baseURL: "https://ark.cn-beijing.volces.com/api/v3", model: "")
        case .chatgpt: APISettings(baseURL: "https://api.openai.com/v1", model: "gpt-4.1-mini")
        }
    }
}

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String
    var reasoningContent: String?
    var serverToolCalls: [JSONValue]?
    var annotations: [ReplyAnnotation]?
    var bookmarkedAt: Date?

    var isBookmarked: Bool { bookmarkedAt != nil }

    init(role: Role, text: String) {
        id = UUID()
        self.role = role
        self.text = text
    }
}

struct Conversation: Identifiable, Codable, Equatable {
    struct DraftRecovery: Codable, Equatable {
        let id: UUID
        let text: String
    }

    let id: UUID
    var messages: [ChatMessage]
    var updatedAt: Date
    var customTitle: String? = nil
    var archivedAt: Date?
    private(set) var draftRecovery: DraftRecovery?
    private var pinned: Bool?
    private var preferences: ReplyPreferences?
    // Archives created before groups existed have no provider ID.
    private let providerID: ModelProvider?
    var provider: ModelProvider { providerID ?? .deepseek }
    var isArchived: Bool { archivedAt != nil }
    var isPinned: Bool {
        get { pinned ?? false }
        set { pinned = newValue }
    }
    var replyPreferences: ReplyPreferences {
        get { preferences ?? ReplyPreferences() }
        set { preferences = newValue.isDefault ? nil : newValue.normalized }
    }

    init(provider: ModelProvider = .deepseek) {
        id = UUID()
        providerID = provider
        messages = []
        updatedAt = Date()
    }

    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        guard let question = messages.first(where: { $0.role == .user }) else {
            return "新对话"
        }
        return String(question.text.prefix(18))
    }

    func matches(_ query: String) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return terms.allSatisfy { term in
            title.localizedStandardContains(String(term)) || messages.contains {
                $0.text.localizedStandardContains(String(term))
            }
        }
    }

    var pendingQuestion: ChatMessage? {
        guard let last = messages.last, last.role == .user else { return nil }
        return last
    }

    mutating func editPendingQuestion(_ text: String, expectedID: UUID, at date: Date = Date()) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let question = pendingQuestion, question.id == expectedID else { return false }
        if question.text != text {
            messages[messages.count - 1].text = text
            updatedAt = date
        }
        return true
    }

    mutating func withdrawPendingQuestion(expectedID: UUID, existingDraft: String, at date: Date = Date()) -> Bool {
        guard let question = pendingQuestion, question.id == expectedID else { return false }
        let normalized = existingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = normalized == question.text
            ? existingDraft
            : ChatPrompt.appending(existingDraft, to: question.text)
        messages.removeLast()
        draftRecovery = DraftRecovery(id: question.id, text: text)
        updatedAt = date
        return true
    }

    func restoredDraft(from storedValue: Any?) -> String {
        guard let draftRecovery else { return storedValue as? String ?? "" }
        let fields = storedValue as? [String: String]
        if fields?["id"] == draftRecovery.id.uuidString, let text = fields?["text"] {
            return text
        }
        return draftRecovery.text
    }

    mutating func appendQuestion(_ text: String, consumingDraft: Bool, at date: Date = Date()) {
        let question = ChatMessage(role: .user, text: text)
        messages.append(question)
        if consumingDraft, draftRecovery != nil {
            // Invalidate edits to the recovered draft in the same write as the sent question.
            draftRecovery = DraftRecovery(id: question.id, text: "")
        }
        updatedAt = date
    }

    var bookmarkedReplies: [SavedReply] {
        var question = ""
        var replies: [SavedReply] = []
        for message in messages {
            if message.role == .user {
                question = message.text
            } else if message.isBookmarked {
                replies.append(SavedReply(conversationID: id, conversationTitle: title,
                                          provider: provider, question: question, message: message))
            }
        }
        return replies
    }

    func branch(through replyID: UUID) -> Conversation? {
        guard let end = messages.firstIndex(where: { $0.id == replyID }),
              messages[end].role == .assistant,
              messages[..<end].contains(where: { $0.role == .user }) else { return nil }
        var branch = Conversation(provider: provider)
        branch.customTitle = "分支 · " + String(title.prefix(35))
        branch.replyPreferences = replyPreferences
        branch.messages = messages[...end].map { message in
            var copy = ChatMessage(role: message.role, text: message.text)
            copy.reasoningContent = message.reasoningContent
            copy.serverToolCalls = message.serverToolCalls
            copy.annotations = message.annotations
            return copy
        }
        return branch
    }

    mutating func sendDemoMessage(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let turn = messages.filter { $0.role == .user }.count + 1
        messages.append(ChatMessage(role: .user, text: question))
        messages.append(ChatMessage(
            role: .assistant,
            text: "收到：\(question)\n\n这是本对话的第 \(turn) 个问题。当前为离线演示，还未连接 AI 接口。你可以继续提问，或返回列表新建一个独立对话。"
        ))
        updatedAt = Date()
    }
}

enum ReplyStyle: String, Codable, CaseIterable, Identifiable {
    case automatic, concise, detailed, tutor
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "默认"
        case .concise: "简短回答"
        case .detailed: "详细讲解"
        case .tutor: "学习引导"
        }
    }
    var summary: String {
        switch self {
        case .automatic: "由当前模型决定回答方式。"
        case .concise: "先给结论，保留必要的要点与公式。"
        case .detailed: "分步骤讲解，解释公式与适用条件。"
        case .tutor: "先给提示，通过提问帮助你逐步理解。"
        }
    }
    var symbol: String {
        switch self {
        case .automatic: "sparkle"
        case .concise: "bolt"
        case .detailed: "text.alignleft"
        case .tutor: "graduationcap"
        }
    }
    var instruction: String? {
        switch self {
        case .automatic: nil
        case .concise: "请优先适配手表阅读，先给结论，再用简短要点说明。保留理解答案所必需的公式、适用条件和单位。"
        case .detailed: "请用清晰的小标题和步骤完整讲解。解释关键推导、公式的含义、适用条件与单位，并在有帮助时提供例子。"
        case .tutor: "请帮助我逐步理解问题。先给必要的提示或一个引导性问题，等我作答后继续讲解，并根据我的理解调整提示。"
        }
    }
}

struct ReplyPreferences: Codable, Equatable {
    var style = ReplyStyle.automatic
    var instruction = ""

    var normalized: Self {
        Self(style: style, instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    var isDefault: Bool { style == .automatic && normalized.instruction.isEmpty }
    var systemInstruction: String? {
        let parts = [style.instruction, normalized.instruction.isEmpty ? nil : normalized.instruction].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}

struct SavedReply: Identifiable {
    let conversationID: UUID
    let conversationTitle: String
    let provider: ModelProvider
    let question: String
    let message: ChatMessage
    var id: UUID { message.id }

    func matches(_ query: String) -> Bool {
        let fields = [conversationTitle, provider.title, question, message.text]
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            fields.contains { $0.localizedStandardContains(String(term)) }
        }
    }
}

enum ChatPrompt: String, CaseIterable, Identifiable {
    case concept, problem, translation, quiz, simplify, derivation, example, practice

    var id: String { rawValue }
    var isFollowUp: Bool {
        switch self {
        case .concept, .problem, .translation, .quiz: false
        case .simplify, .derivation, .example, .practice: true
        }
    }
    var title: String {
        switch self {
        case .concept: "解释概念"
        case .problem: "解题引导"
        case .translation: "英语翻译"
        case .quiz: "知识自测"
        case .simplify: "讲简单些"
        case .derivation: "展开推导"
        case .example: "举个例子"
        case .practice: "练习一下"
        }
    }
    var symbol: String {
        switch self {
        case .concept: "lightbulb"
        case .problem: "function"
        case .translation: "character.book.closed"
        case .quiz: "checklist"
        case .simplify: "text.alignleft"
        case .derivation: "list.number"
        case .example: "sparkle"
        case .practice: "pencil.and.outline"
        }
    }
    var prompt: String {
        switch self {
        case .concept: "请解释下面的概念。先给直观例子，再说明定义与常见误区。\n\n"
        case .problem: "请引导我理解下面这道题。先列已知条件与思路，再分步骤推导，并在最后检查单位或结果。\n\n"
        case .translation: "请翻译下面的英文，并解释重点词汇和句子结构。\n\n"
        case .quiz: "请围绕下面的知识点出三道由浅入深的练习题，先给题目，等我作答后再讲解。\n\n"
        case .simplify: "请把刚才的回答讲得更直观一些，用一个日常生活中的例子解释。"
        case .derivation: "请展开刚才回答中的推导过程，解释每一步的依据，并标明用到的公式和条件。"
        case .example: "请针对刚才的内容给一个具体例子，并说明它如何对应这些知识点。"
        case .practice: "请根据刚才的内容出一道类似的练习题，先给题目，等我作答后再讲解。"
        }
    }

    func appending(to draft: String) -> String {
        Self.appending(prompt, to: draft)
    }

    static func appending(_ prompt: String, to draft: String) -> String {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return draft }
        return draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? prompt : draft + "\n\n" + prompt
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            title.localizedStandardContains(String(term)) || prompt.localizedStandardContains(String(term))
        }
    }

    static func available(hasReply: Bool) -> [Self] {
        let starting = allCases.filter { !$0.isFollowUp }
        return hasReply ? allCases.filter(\.isFollowUp) + starting : starting
    }
}

struct APISettings: Codable, Equatable {
    var baseURL = "https://api.deepseek.com"
    var model = "deepseek-flash"
    var demoMode = true
    var deepSeek: DeepSeekSettings?

    var deepSeekOptions: DeepSeekSettings {
        deepSeek ?? DeepSeekSettings(thinking: model.trimmingCharacters(in: .whitespacesAndNewlines) == "deepseek-reasoner")
    }

    var supportsDeepSeekSearch: Bool {
        ["deepseek-flash", "deepseek-v4-flash", "deepseek-v4-flash-vision-exp"]
            .contains(model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func sharesOrigin(with other: Self) -> Bool {
        guard let first = try? endpoint(), let second = try? other.endpoint() else { return false }
        return first.host?.lowercased() == second.host?.lowercased()
            && (first.port ?? 443) == (second.port ?? 443)
    }

    func endpoint() throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else {
            throw ChatError.invalidURL
        }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
        components.path = path
        guard let url = components.url else { throw ChatError.invalidURL }
        return url
    }

    func resourceEndpoint(_ segments: [String] = []) throws -> URL {
        let chatURL = try endpoint()
        var url = chatURL.deletingLastPathComponent().deletingLastPathComponent()
        for segment in segments {
            guard !segment.isEmpty, segment != ".", segment != "..", segment.count <= 200,
                  segment.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0)
                      || (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 46 }) else {
                throw MediaError.invalidJob
            }
            url.appendPathComponent(segment)
        }
        return url
    }
}

struct DeepSeekSettings: Codable, Equatable {
    enum Effort: String, Codable, CaseIterable, Identifiable {
        case low, high, max
        var id: String { rawValue }
        var title: String {
            switch self {
            case .low: "低"
            case .high: "高"
            case .max: "最高"
            }
        }
    }

    var thinking = false
    var webSearch = false
    var effort = Effort.high
}

struct ReplyAnnotation: Codable, Equatable {
    struct Citation: Codable, Equatable {
        let url: String
        let title: String?
    }
    let type: String
    let urlCitation: Citation?
    enum CodingKeys: String, CodingKey {
        case type
        case urlCitation = "url_citation"
    }
}

// Preserve complete server-tool results, including opaque continuation signatures.
indirect enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Decimal), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let item = try? value.decode(Bool.self) { self = .bool(item) }
        else if let item = try? value.decode(Decimal.self) { self = .number(item) }
        else if let item = try? value.decode(String.self) { self = .string(item) }
        else if let item = try? value.decode([JSONValue].self) { self = .array(item) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .string(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .object(let item): try value.encode(item)
        }
    }
}

enum ChatError: LocalizedError {
    case invalidURL, missingKey, changedOrigin, missingModel, emptyResponse, searchModel, generationFailed, http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "请填写 HTTPS 接口地址，不要包含账号、查询参数或锚点。"
        case .missingKey: return "请先在连接设置中填写 API Key。"
        case .changedOrigin: return "接口域名或端口已变更。请填写适用于新地址的密钥，或删除旧密钥。"
        case .missingModel: return "请填写模型名称。"
        case .emptyResponse: return "接口没有返回可显示的文字，请检查模型和接口格式。"
        case .searchModel: return "联网搜索需要选择 DeepSeek Flash 模型。"
        case .generationFailed: return "服务端未能完成生成，问题已保存，可以重试。"
        case .http(let code):
            switch code {
            case 401, 403: return "密钥无效或没有访问权限（\(code)）。"
            case 402: return "接口余额不足（402）。"
            case 404: return "接口或模型不存在（404），请检查地址和模型。"
            case 429: return "请求过于频繁或额度不足（429），请稍后重试。"
            default: return "接口返回错误（\(code)），请稍后重试。"
            }
        }
    }
}

struct APIClient {
    private struct Payload: Encodable {
        let model: String
        let messages: [Message]
        let stream = false
        let thinking: Thinking?
        let reasoningEffort: String?
        let tools: [Tool]?
        enum CodingKeys: String, CodingKey {
            case model, messages, stream, thinking, tools
            case reasoningEffort = "reasoning_effort"
        }
    }
    private struct Thinking: Encodable { let type: String }
    private struct Tool: Encodable { let type: String }
    private struct Message: Codable {
        let role: String
        let content: String
        var reasoningContent: String?
        var serverToolCalls: [JSONValue]?
        enum CodingKeys: String, CodingKey {
            case role, content
            case reasoningContent = "reasoning_content"
            case serverToolCalls = "server_tool_calls"
        }
    }
    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Reply: Decodable {
                let content: String?
                let reasoningContent: String?
                let serverToolCalls: [JSONValue]?
                let annotations: [ReplyAnnotation]?
                enum CodingKeys: String, CodingKey {
                    case content, annotations
                    case reasoningContent = "reasoning_content"
                    case serverToolCalls = "server_tool_calls"
                }
            }
            let message: Reply
        }
        let choices: [Choice]?
        let error: JSONValue?
    }

    func request(settings: APISettings, key: String, messages: [ChatMessage],
                 provider: ModelProvider? = nil, instruction: String? = nil) throws -> URLRequest {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ChatError.missingKey }
        guard !settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatError.missingModel
        }
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentDeepSeekModel = ["deepseek-flash", "deepseek-v4-pro"].contains(model)
        // Legacy custom endpoints keep their original request format until options are saved.
        let options = provider == .deepseek && (settings.deepSeek != nil || currentDeepSeekModel)
            ? settings.deepSeekOptions : nil
        if options?.webSearch == true, !settings.supportsDeepSeekSearch { throw ChatError.searchModel }
        let extended = options?.thinking == true || options?.webSearch == true
        let fallbackReasoning: String? = options?.thinking == true && options?.webSearch == true ? "" : nil
        var payloadMessages = messages.map {
            Message(role: $0.role.rawValue, content: $0.text,
                    reasoningContent: provider == .deepseek && $0.role == .assistant
                        ? $0.reasoningContent ?? fallbackReasoning : nil,
                    serverToolCalls: provider == .deepseek ? $0.serverToolCalls : nil)
        }
        if let instruction = instruction?.trimmingCharacters(in: .whitespacesAndNewlines), !instruction.isEmpty {
            payloadMessages.insert(Message(role: "system", content: instruction,
                                           reasoningContent: nil, serverToolCalls: nil), at: 0)
        }
        var request = URLRequest(url: try settings.endpoint(), timeoutInterval: extended ? 300 : 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Payload(
            model: model,
            messages: payloadMessages,
            thinking: options.map { Thinking(type: $0.thinking ? "enabled" : "disabled") },
            reasoningEffort: options?.thinking == true ? options?.effort.rawValue : nil,
            tools: options?.webSearch == true ? [Tool(type: "deepseek_web_search"), Tool(type: "deepseek_read_url")] : nil
        ))
        return request
    }

    func reply(settings: APISettings, key: String, messages: [ChatMessage],
               provider: ModelProvider? = nil, instruction: String? = nil) async throws -> ChatMessage {
        let request = try request(settings: settings, key: key, messages: messages,
                                  provider: provider, instruction: instruction)
        let data = try await Self.responseData(for: request)
        return try decodeReply(data)
    }

    static func responseData(for request: URLRequest) async throws -> Data {
        // Ephemeral session: no disk cache, cookies, or stored credentials.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = request.timeoutInterval + 30
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw ChatError.emptyResponse }
        guard (200...299).contains(response.statusCode) else { throw ChatError.http(response.statusCode) }
        return data
    }

    func decodeReply(_ data: Data) throws -> ChatMessage {
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        if decoded.error != nil { throw ChatError.generationFailed }
        guard let message = decoded.choices?.first?.message, let text = message.content,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatError.emptyResponse
        }
        var reply = ChatMessage(role: .assistant, text: text)
        reply.reasoningContent = message.reasoningContent
        reply.serverToolCalls = message.serverToolCalls
        reply.annotations = message.annotations
        return reply
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

struct ChatRepository {
    let fileURL: URL

    func load() throws -> [Conversation] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        return try JSONDecoder().decode([Conversation].self, from: Data(contentsOf: fileURL))
    }

    func save(_ conversations: [Conversation]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(conversations)
        try data.write(to: fileURL, options: .atomic)
    }
}
