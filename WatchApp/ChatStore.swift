import Combine
import Foundation
import Security

@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var conversations: [Conversation] = []
    @Published private(set) var storageError: String?
    @Published private(set) var canWrite = true
    @Published private(set) var savedPrompts: [SavedPrompt] = []
    @Published private(set) var promptStorageError: String?
    @Published private(set) var canWritePrompts = true
    @Published private(set) var reviewSession: ReviewSession?
    @Published private(set) var reviewStorageError: String?
    @Published private(set) var canWriteReview = true
    @Published private var connections: [ModelProvider: APISettings] = [:]
    @Published private var keys: [ModelProvider: String] = [:]
    @Published private var activeChats: [ModelProvider: UUID] = [:]
    @Published private var drafts: [UUID: String] = [:]
    @Published private var requestErrors: [UUID: String] = [:]
    @Published private var testingProviders: Set<ModelProvider> = []
    @Published private var connectionResults: [ModelProvider: String] = [:]

    private let repository: ChatRepository
    private let promptRepository: PromptRepository
    private let reviewRepository: ReviewRepository
    private var tasks: [UUID: Task<Void, Never>] = [:]

    private func keyQuery(for provider: ModelProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "WristAI.API",
            kSecAttrAccount as String: provider == .deepseek ? "api-key" : "api-key.\(provider.rawValue)"
        ]
    }

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        repository = ChatRepository(fileURL: directory.appendingPathComponent("conversations.json"))
        promptRepository = PromptRepository(fileURL: directory.appendingPathComponent("saved-prompts.json"))
        reviewRepository = ReviewRepository(fileURL: directory.appendingPathComponent("review-session.json"))
        do { conversations = try repository.load() }
        catch {
            canWrite = false
            storageError = "历史读取失败，已保护原文件并暂停修改。"
        }
        for conversation in conversations {
            let text = conversation.restoredDraft(from: UserDefaults.standard.object(forKey: draftKey(for: conversation.id)))
            if !text.isEmpty { drafts[conversation.id] = text }
        }
        do { savedPrompts = try promptRepository.load() }
        catch {
            canWritePrompts = false
            promptStorageError = "快捷短语读取失败，已保护原文件。"
        }
        do { reviewSession = try reviewRepository.load() }
        catch {
            canWriteReview = false
            reviewStorageError = "自测进度读取失败，已保护原文件。"
        }
        for provider in ModelProvider.allCases {
            if let data = UserDefaults.standard.data(forKey: settingsKey(for: provider)),
               let value = try? JSONDecoder().decode(APISettings.self, from: data) {
                connections[provider] = value
            }
            readKey(for: provider)
        }
    }

    private func settingsKey(for provider: ModelProvider) -> String {
        provider == .deepseek ? "connection" : "connection.\(provider.rawValue)"
    }

    private func readKey(for provider: ModelProvider) {
        var query = keyQuery(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            keys[provider] = String(data: data, encoding: .utf8)
        } else if status != errSecItemNotFound && status != errSecSuccess {
            storageError = "无法读取安全存储中的密钥，请解锁手表后重开应用。"
        }
    }

    func conversation(_ id: UUID) -> Conversation? { conversations.first { $0.id == id } }
    var latestConversation: Conversation? {
        conversations.lazy.filter { !$0.isArchived && !$0.messages.isEmpty }.max { $0.updatedAt < $1.updatedAt }
    }

    var workItems: [ConversationWorkItem] {
        ConversationWorkItem.collect(from: conversations, drafts: drafts, generatingIDs: Set(activeChats.values))
    }

    func draft(for id: UUID) -> String { drafts[id] ?? "" }

    func hasDraft(for id: UUID) -> Bool {
        !draft(for: id).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func draftKey(for id: UUID) -> String { "draft.\(id.uuidString)" }

    func saveDraft(_ text: String, for id: UUID) {
        guard canWrite, text != draft(for: id), let conversation = conversation(id) else { return }
        if let recovery = conversation.draftRecovery {
            UserDefaults.standard.set(["id": recovery.id.uuidString, "text": text], forKey: draftKey(for: id))
            drafts[id] = text.isEmpty ? nil : text
        } else if text.isEmpty {
            clearDraft(for: id)
        } else {
            UserDefaults.standard.set(text, forKey: draftKey(for: id))
            drafts[id] = text
        }
    }

    private func clearDraft(for id: UUID) {
        UserDefaults.standard.removeObject(forKey: draftKey(for: id))
        drafts[id] = nil
    }

    func sendDraft(for id: UUID) -> Bool {
        guard send(draft(for: id), to: id, consumingDraft: true) else { return false }
        clearDraft(for: id)
        return true
    }

    func conversations(in provider: ModelProvider, archived: Bool = false, matching query: String = "") -> [Conversation] {
        conversations.filter { $0.provider == provider && $0.isArchived == archived && $0.matches(query) }.sorted {
            if !archived, $0.isPinned != $1.isPinned { return $0.isPinned }
            let first = $0.archivedAt ?? $0.updatedAt
            let second = $1.archivedAt ?? $1.updatedAt
            if first != second { return first > second }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
    func settings(for provider: ModelProvider) -> APISettings { connections[provider] ?? provider.defaults }
    func hasKey(for provider: ModelProvider) -> Bool { !(keys[provider] ?? "").isEmpty }
    var canSearchProblems: Bool {
        ProblemSearchClient.isConfigured(settings(for: .deepseek), hasKey: hasKey(for: .deepseek))
    }

    func searchProblems(_ question: String) async throws -> [ProblemSearchResult] {
        guard canSearchProblems, let key = keys[.deepseek] else { throw ProblemSearchError.configureDeepSeek }
        return try await ProblemSearchClient().search(question, key: key)
    }

    func mediaConnection() throws -> MediaConnection {
        let configuration = settings(for: .chatgpt)
        guard !configuration.demoMode else { throw MediaError.demoMode }
        return try MediaConnection(settings: configuration, key: keys[.chatgpt] ?? "")
    }
    func isBusy(_ provider: ModelProvider) -> Bool { activeChats[provider] != nil }
    func isGenerating(_ id: UUID) -> Bool { activeChats.values.contains(id) }
    func requestError(for id: UUID) -> String? { requestErrors[id] }
    func isTesting(_ provider: ModelProvider) -> Bool { testingProviders.contains(provider) }
    func connectionResult(for provider: ModelProvider) -> String? { connectionResults[provider] }

    @discardableResult
    func create(in provider: ModelProvider) -> UUID? {
        guard canWrite else { return nil }
        let conversation = Conversation(provider: provider)
        return persist([conversation] + conversations) ? conversation.id : nil
    }

    func branch(_ id: UUID, through replyID: UUID) -> UUID? {
        guard canWrite, let source = conversation(id),
              let branch = source.branch(through: replyID) else { return nil }
        return persist([branch] + conversations) ? branch.id : nil
    }

    @discardableResult
    func send(_ text: String, to id: UUID, consumingDraft: Bool = false) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canWrite, !text.isEmpty, var conversation = conversation(id),
              !isBusy(conversation.provider) else { return false }
        if conversation.pendingQuestion != nil {
            requestErrors[id] = "上一条问题还没有回复，请先重试。"
            return false
        }
        let settings = settings(for: conversation.provider)
        if !settings.demoMode {
            do {
                _ = try APIClient().request(settings: settings, key: keys[conversation.provider] ?? "", messages: [], provider: conversation.provider)
            } catch {
                requestErrors[id] = error.localizedDescription
                return false
            }
        }
        conversation.appendQuestion(text, consumingDraft: consumingDraft)
        guard replace(conversation) else { return false }
        generate(id)
        return true
    }

    func retry(_ id: UUID) {
        guard canWrite, let conversation = conversation(id), !isBusy(conversation.provider),
              conversation.pendingQuestion != nil else { return }
        generate(id)
    }

    func editPendingQuestion(_ text: String, expectedID: UUID, in id: UUID) -> Bool {
        guard canWrite, !isGenerating(id), let original = conversation(id) else { return false }
        var updated = original
        guard updated.editPendingQuestion(text, expectedID: expectedID) else { return false }
        if updated.pendingQuestion?.text == original.pendingQuestion?.text { return true }
        guard replace(updated) else { return false }
        requestErrors[id] = nil
        return true
    }

    func withdrawPendingQuestion(_ messageID: UUID, in id: UUID) -> Bool {
        guard canWrite, !isGenerating(id), var conversation = conversation(id),
              conversation.withdrawPendingQuestion(expectedID: messageID, existingDraft: draft(for: id)),
              let recovery = conversation.draftRecovery, replace(conversation) else { return false }
        UserDefaults.standard.removeObject(forKey: draftKey(for: id))
        drafts[id] = recovery.text
        requestErrors[id] = nil
        return true
    }

    func stop(_ id: UUID) {
        guard let provider = conversation(id)?.provider, activeChats[provider] == id else { return }
        tasks.removeValue(forKey: id)?.cancel()
        activeChats[provider] = nil
        requestErrors[id] = "已停止，问题已保存。可修改或重试。"
    }

    func rename(_ id: UUID, title: String) -> Bool {
        guard canWrite, var conversation = conversation(id) else { return false }
        conversation.customTitle = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        conversation.updatedAt = Date()
        return replace(conversation)
    }

    func togglePinned(_ id: UUID) -> Bool {
        guard canWrite, var conversation = conversation(id) else { return false }
        conversation.isPinned.toggle()
        return replace(conversation)
    }

    func setArchived(_ archived: Bool, for id: UUID) -> Bool {
        guard canWrite, var conversation = conversation(id) else { return false }
        guard conversation.isArchived != archived else { return true }
        conversation.archivedAt = archived ? Date() : nil
        return replace(conversation)
    }

    func bookmarkedReplies(matching query: String = "") -> [SavedReply] {
        conversations.flatMap(\.bookmarkedReplies).filter { $0.matches(query) }.sorted {
            let first = $0.message.bookmarkedAt ?? .distantPast
            let second = $1.message.bookmarkedAt ?? .distantPast
            if first != second { return first > second }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func prompts(matching query: String = "") -> [SavedPrompt] {
        savedPrompts.filter { $0.matches(query) }.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func savePrompt(id: UUID?, title: String, text: String) -> Bool {
        guard canWritePrompts else { return false }
        do {
            var updated = savedPrompts
            if let id {
                guard let index = updated.firstIndex(where: { $0.id == id }) else {
                    promptStorageError = "这条快捷短语已移除，请返回列表。"
                    return false
                }
                updated[index] = try updated[index].edited(title: title, text: text)
            } else {
                updated.insert(try SavedPrompt(title: title, text: text), at: 0)
            }
            return persistPrompts(updated)
        } catch {
            promptStorageError = error.localizedDescription
            return false
        }
    }

    func deletePrompt(_ id: UUID) -> Bool {
        guard canWritePrompts else { return false }
        return persistPrompts(savedPrompts.filter { $0.id != id })
    }

    var canReview: Bool { canWrite && canWriteReview }

    @discardableResult
    func prepareReview(restart: Bool = false) -> Bool {
        guard canReview else { return false }
        let ids = bookmarkedReplies().map(\.id)
        guard !restart, var updated = reviewSession else {
            guard !ids.isEmpty else { return false }
            return persistReview(ReviewSession(messageIDs: ids))
        }
        updated.reconcile(with: ids)
        guard updated != reviewSession else { return true }
        return persistReview(updated)
    }

    func gradeReview(_ messageID: UUID, remembered: Bool) -> Bool {
        guard canReview, var updated = reviewSession else { return false }
        updated.reconcile(with: bookmarkedReplies().map(\.id))
        guard updated.grade(messageID, remembered: remembered) else { return false }
        return persistReview(updated)
    }

    private func persistPrompts(_ updated: [SavedPrompt]) -> Bool {
        do {
            try promptRepository.save(updated)
            savedPrompts = updated
            promptStorageError = nil
            return true
        } catch {
            promptStorageError = "快捷短语保存失败，请重试本次操作。"
            return false
        }
    }

    private func persistReview(_ updated: ReviewSession) -> Bool {
        do {
            try reviewRepository.save(updated)
            reviewSession = updated
            reviewStorageError = nil
            return true
        } catch {
            reviewStorageError = "自测进度保存失败，请重试本次操作。"
            return false
        }
    }

    func toggleBookmark(_ messageID: UUID, in conversationID: UUID) -> Bool {
        guard canWrite, var conversation = conversation(conversationID),
              let index = conversation.messages.firstIndex(where: { $0.id == messageID }),
              conversation.messages[index].role == .assistant else { return false }
        conversation.messages[index].bookmarkedAt = conversation.messages[index].isBookmarked ? nil : Date()
        return replace(conversation)
    }

    func saveReplyPreferences(_ value: ReplyPreferences, for id: UUID) -> Bool {
        guard canWrite, !isGenerating(id), var conversation = conversation(id) else { return false }
        conversation.replyPreferences = value
        return replace(conversation)
    }

    func delete(_ id: UUID) -> Bool {
        guard canWrite, !isGenerating(id),
              persist(conversations.filter { $0.id != id }) else { return false }
        requestErrors[id] = nil
        clearDraft(for: id)
        return true
    }

    func saveSettings(_ value: APISettings, for provider: ModelProvider, key: String, clearKey: Bool = false) -> Bool {
        guard !isBusy(provider), !isTesting(provider) else { return false }
        var normalized = value
        normalized.baseURL = value.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.model = value.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .deepseek, normalized.deepSeek == nil {
            normalized.deepSeek = normalized.deepSeekOptions
        }
        if clearKey { normalized.demoMode = true }
        let suppliedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = keyQuery(for: provider)
        do {
            let effectiveKey = try (clearKey ? "" : resolvedKey(suppliedKey, for: provider, using: normalized))
            if !normalized.demoMode {
                _ = try APIClient().request(settings: normalized, key: effectiveKey, messages: [], provider: provider)
            }
            let encoded = try JSONEncoder().encode(normalized)
            let status: OSStatus
            if clearKey {
                let result = SecItemDelete(query as CFDictionary)
                status = result == errSecItemNotFound ? errSecSuccess : result
            } else if !suppliedKey.isEmpty {
                let attributes = [kSecValueData as String: Data(suppliedKey.utf8)]
                let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
                if result == errSecItemNotFound {
                    var item = query
                    item[kSecValueData as String] = Data(suppliedKey.utf8)
                    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                    status = SecItemAdd(item as CFDictionary, nil)
                } else { status = result }
            } else { status = errSecSuccess }
            guard status == errSecSuccess else {
                storageError = "密钥保存失败（\(status)），设置未更改。"
                return false
            }
            UserDefaults.standard.set(encoded, forKey: settingsKey(for: provider))
            connections[provider] = normalized
            keys[provider] = effectiveKey.isEmpty ? nil : effectiveKey
            connectionResults[provider] = nil
            return true
        } catch { storageError = error.localizedDescription; return false }
    }

    func dismissError() { storageError = nil }

    private func resolvedKey(_ supplied: String, for provider: ModelProvider, using settings: APISettings) throws -> String {
        let supplied = supplied.trimmingCharacters(in: .whitespacesAndNewlines)
        if !supplied.isEmpty { return supplied }
        let saved = keys[provider] ?? ""
        if !saved.isEmpty, !settings.sharesOrigin(with: self.settings(for: provider)) {
            throw ChatError.changedOrigin
        }
        return saved
    }

    func testConnection(_ settings: APISettings, for provider: ModelProvider, key: String) {
        guard !isTesting(provider), !isBusy(provider) else { return }
        testingProviders.insert(provider)
        connectionResults[provider] = nil
        Task { [weak self] in
            guard let self else { return }
            defer { self.testingProviders.remove(provider) }
            do {
                let effectiveKey = try self.resolvedKey(key, for: provider, using: settings)
                _ = try await APIClient().reply(settings: settings, key: effectiveKey,
                    messages: [ChatMessage(role: .user, text: "请只回复：连接成功")], provider: provider)
                self.connectionResults[provider] = "连接成功"
            } catch {
                self.connectionResults[provider] = error is DecodingError
                    ? "接口格式不兼容，请使用 Chat Completions 接口。" : error.localizedDescription
            }
        }
    }

    private func generate(_ id: UUID) {
        guard let conversation = conversation(id) else { return }
        let provider = conversation.provider
        let configuration = settings(for: provider)
        let key = keys[provider] ?? ""
        let instruction = conversation.replyPreferences.systemInstruction
        requestErrors[id] = nil
        activeChats[provider] = id
        tasks[id] = Task { [weak self] in
            do {
                let reply: ChatMessage
                if configuration.demoMode {
                    try await Task.sleep(nanoseconds: 650_000_000)
                    let question = conversation.messages.last?.text ?? ""
                    let turn = conversation.messages.filter { $0.role == .user }.count
                    reply = ChatMessage(role: .assistant, text: Self.demoReply(question: question, turn: turn))
                } else {
                    reply = try await APIClient().reply(settings: configuration, key: key,
                        messages: conversation.messages, provider: provider, instruction: instruction)
                }
                try Task.checkCancellation()
                guard let self, var current = self.conversation(id) else { return }
                current.messages.append(reply)
                current.updatedAt = Date()
                if !self.replace(current) {
                    self.requestErrors[id] = "回复未能保存，重试会重新请求并可能产生费用。"
                }
                self.finish(id, provider: provider)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.requestErrors[id] = error is DecodingError
                    ? "接口格式不兼容，请使用 Chat Completions 接口。"
                    : error.localizedDescription
                self.finish(id, provider: provider)
            }
        }
    }

    private func finish(_ id: UUID, provider: ModelProvider) {
        tasks[id] = nil
        activeChats[provider] = nil
    }

    private static func demoReply(question: String, turn: Int) -> String {
        if question == "看看排版" {
            return #"""
            ## 科学速览

            **斜边公式**给出 \(c^2 = a^2 + b^2\)。

            \[
            c = \sqrt{a^2 + b^2}
            \]

            - 水的化学式为 \(\ce{H2O}\)。
            - 1 μm = \(10^{-6}\) m。

            ### 矩阵

            \[
            A = \begin{pmatrix}1&2\\3&4\end{pmatrix}
            \]

            ### 分段函数

            \[
            f(x)=\begin{cases}x^2 & x\ge 0\\-x & x<0\end{cases}
            \]

            硫酸根离子为 \(\ce{SO4^{2-}}\)。

            ### 积分与伸缩括号

            行内分式为 $\frac{a+b}{c}$。

            \[
            \int_0^1 x^2\,dx=\left[\frac{x^3}{3}\right]_0^1=\frac{1}{3}
            \]

            ```math
            \begin{aligned}
            \sum_{k=1}^{n}k &= \frac{n(n+1)}{2}\\
            a &\overset{\text{定义}}{=} \sqrt[3]{8}
            \end{aligned}
            ```

            > 观察单位是否一致。
            """#
        }
        return """
        **第 \(turn) 轮 · 离线演示**

        \(question.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n"))

        你可以继续追问，或在分组设置中接入真实接口。
        """
    }

    private func replace(_ conversation: Conversation) -> Bool {
        persist(([conversation] + conversations.filter { $0.id != conversation.id })
            .sorted { $0.updatedAt > $1.updatedAt })
    }

    private func persist(_ updated: [Conversation]) -> Bool {
        do { try repository.save(updated); conversations = updated; return true }
        catch { storageError = "保存失败，本次修改未生效。请检查剩余空间。"; return false }
    }
}
