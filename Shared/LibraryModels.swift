import Foundation

struct ConversationWorkItem: Identifiable {
    enum Status: Int {
        case generating, pendingReply, draft
    }

    let conversation: Conversation
    let status: Status
    let draft: String

    var id: UUID { conversation.id }
    var preview: String {
        status == .draft ? draft : conversation.pendingQuestion?.text ?? ""
    }

    static func collect(from conversations: [Conversation], drafts: [UUID: String],
                        generatingIDs: Set<UUID>) -> [Self] {
        conversations.compactMap { conversation -> Self? in
            guard !conversation.isArchived else { return nil }
            let draft = (drafts[conversation.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let status: Status
            if generatingIDs.contains(conversation.id) {
                status = .generating
            } else if conversation.pendingQuestion != nil {
                status = .pendingReply
            } else if !draft.isEmpty {
                status = .draft
            } else {
                return nil
            }
            return Self(conversation: conversation, status: status, draft: draft)
        }.sorted {
            if $0.status != $1.status { return $0.status.rawValue < $1.status.rawValue }
            if $0.conversation.updatedAt != $1.conversation.updatedAt {
                return $0.conversation.updatedAt > $1.conversation.updatedAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

struct ConversationTurn: Identifiable {
    let number: Int
    let question: ChatMessage
    var replies: [ChatMessage] = []

    var id: UUID { question.id }
    var isBookmarked: Bool { replies.contains(where: \.isBookmarked) }

    static func outline(for messages: [ChatMessage]) -> [Self] {
        var turns: [Self] = []
        for message in messages {
            if message.role == .user {
                turns.append(Self(number: turns.count + 1, question: message))
            } else if !turns.isEmpty {
                turns[turns.count - 1].replies.append(message)
            }
        }
        return turns
    }

    func matches(_ terms: [String]) -> Bool {
        terms.allSatisfy { term in
            question.text.localizedStandardContains(term) ||
                replies.contains { $0.text.localizedStandardContains(term) }
        }
    }
}

struct HistorySearchResult: Identifiable, Equatable {
    struct ID: Hashable {
        let conversationID: UUID
        let messageID: UUID?
    }

    let id: ID
    let title: String
    let provider: ModelProvider
    let role: ChatMessage.Role?
    let isBookmarked: Bool
    let isArchived: Bool
    let snippet: String

    init(conversation: Conversation, message: ChatMessage? = nil, snippet: String = "") {
        id = ID(conversationID: conversation.id, messageID: message?.id)
        title = conversation.title
        provider = conversation.provider
        role = message?.role
        isBookmarked = message?.isBookmarked == true
        isArchived = conversation.isArchived
        self.snippet = snippet
    }

    static func find(in conversations: [Conversation], query: String,
                     bookmarksOnly: Bool, limit: Int) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty, limit > 0 else { return [] }
        let ordered = conversations.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        var results: [Self] = []
        for conversation in ordered {
            let title = conversation.title
            let provider = conversation.provider.title
            let topicTerms = terms.filter { provider.caseInsensitiveCompare($0) != .orderedSame }
            let bodyTerms = topicTerms.filter { !title.localizedStandardContains($0) }
            if bookmarksOnly {
                for reply in conversation.bookmarkedReplies.reversed() {
                    let answer = reply.message.text
                    guard bodyTerms.allSatisfy({ answer.localizedStandardContains($0) ||
                        reply.question.localizedStandardContains($0) }) else { continue }
                    let preview = snippet(in: answer, matching: topicTerms)
                        ?? snippet(in: reply.question, matching: topicTerms)
                        ?? excerpt(from: answer, around: answer.startIndex)
                    results.append(Self(conversation: conversation, message: reply.message, snippet: preview))
                    if results.count == limit { return results }
                }
            } else {
                if bodyTerms.isEmpty {
                    results.append(Self(conversation: conversation))
                    if results.count == limit { return results }
                }
                guard !topicTerms.isEmpty else { continue }
                let requiredTerms = bodyTerms.isEmpty ? topicTerms : bodyTerms
                for message in conversation.messages.reversed() {
                    guard requiredTerms.allSatisfy({ message.text.localizedStandardContains($0) }) else { continue }
                    let preview = snippet(in: message.text, matching: requiredTerms) ?? ""
                    results.append(Self(conversation: conversation, message: message, snippet: preview))
                    if results.count == limit { return results }
                }
            }
        }
        return results
    }

    private static func snippet(in text: String, matching terms: [String]) -> String? {
        let firstMatch = terms.compactMap { text.localizedStandardRange(of: $0)?.lowerBound }.min()
        return firstMatch.map { excerpt(from: text, around: $0) }
    }

    private static func excerpt(from text: String, around index: String.Index) -> String {
        let start = text.index(index, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: 125, limitedBy: text.endIndex) ?? text.endIndex
        let excerpt = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (start == text.startIndex ? "" : "…") + excerpt + (end == text.endIndex ? "" : "…")
    }
}

enum LibraryError: LocalizedError {
    case emptyPrompt
    case invalidArchive

    var errorDescription: String? {
        switch self {
        case .emptyPrompt: "请填写快捷短语的名称和内容。"
        case .invalidArchive: "资料格式有误，已保护原文件。"
        }
    }
}

struct SavedPrompt: Identifiable, Codable, Equatable {
    let id: UUID
    private(set) var title: String
    private(set) var text: String
    let createdAt: Date
    private(set) var updatedAt: Date

    init(title: String, text: String, at date: Date = Date()) throws {
        id = UUID()
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        createdAt = date
        updatedAt = date
        try validate()
    }

    func edited(title: String, text: String, at date: Date = Date()) throws -> Self {
        var updated = self
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.updatedAt = date
        try updated.validate()
        return updated
    }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            title.localizedStandardContains(String(term)) || text.localizedStandardContains(String(term))
        }
    }

    func validate() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LibraryError.emptyPrompt
        }
    }
}

struct PromptRepository {
    let fileURL: URL

    func load() throws -> [SavedPrompt] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let prompts = try JSONDecoder().decode([SavedPrompt].self, from: Data(contentsOf: fileURL))
        try validate(prompts)
        return prompts
    }

    func save(_ prompts: [SavedPrompt]) throws {
        try validate(prompts)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(prompts).write(to: fileURL, options: .atomic)
    }

    private func validate(_ prompts: [SavedPrompt]) throws {
        guard Set(prompts.map(\.id)).count == prompts.count else { throw LibraryError.invalidArchive }
        for prompt in prompts { try prompt.validate() }
    }
}

struct ReviewSession: Identifiable, Codable, Equatable {
    let id: UUID
    private(set) var pending: [UUID]
    private(set) var completed: [UUID]

    var currentMessageID: UUID? { pending.first }
    var total: Int { pending.count + completed.count }
    var isFinished: Bool { pending.isEmpty }

    init(messageIDs: [UUID]) {
        id = UUID()
        var seen: Set<UUID> = []
        pending = messageIDs.filter { seen.insert($0).inserted }
        completed = []
    }

    @discardableResult
    mutating func grade(_ messageID: UUID, remembered: Bool) -> Bool {
        guard pending.first == messageID else { return false }
        pending.removeFirst()
        if remembered { completed.append(messageID) }
        else { pending.append(messageID) }
        return true
    }

    mutating func reconcile(with availableIDs: [UUID]) {
        let available = Set(availableIDs)
        pending.removeAll { !available.contains($0) }
        completed.removeAll { !available.contains($0) }
    }

    func validate() throws {
        let ids = pending + completed
        guard Set(ids).count == ids.count else { throw LibraryError.invalidArchive }
    }
}

struct ReviewRepository {
    let fileURL: URL

    func load() throws -> ReviewSession? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let session = try JSONDecoder().decode(ReviewSession.self, from: Data(contentsOf: fileURL))
        try session.validate()
        return session
    }

    func save(_ session: ReviewSession) throws {
        try session.validate()
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(session).write(to: fileURL, options: .atomic)
    }
}
