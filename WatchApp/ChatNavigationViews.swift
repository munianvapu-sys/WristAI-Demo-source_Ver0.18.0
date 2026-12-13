import SwiftUI

struct ChatDraftEditor: View {
    @EnvironmentObject private var store: ChatStore
    let conversationID: UUID

    var body: some View {
        let conversation = store.conversation(conversationID)
        let provider = conversation?.provider ?? .deepseek
        let isBusy = store.isBusy(provider)
        let canSend = store.canWrite && conversation != nil && conversation?.pendingQuestion == nil && !isBusy
        let hasReply = conversation?.messages.contains { $0.role == .assistant } ?? false
        let draft = Binding(
            get: { store.draft(for: conversationID) },
            set: { store.saveDraft($0, for: conversationID) }
        )
        TextEntrySheet(
            title: "输入问题", placeholder: "说点什么…", confirmTitle: "发送", text: draft,
            confirm: { store.sendDraft(for: conversationID) }, tint: provider.tint,
            error: { store.requestError(for: conversationID) ?? store.storageError },
            cancelTitle: "稍后继续", templates: ChatPrompt.available(hasReply: hasReply),
            submissionEnabled: canSend,
            statusMessage: isBusy ? "此模型正在生成，草稿可继续编辑。" : nil
        )
    }
}

struct PendingQuestionEditor: View {
    @EnvironmentObject private var store: ChatStore
    let conversationID: UUID
    let question: ChatMessage
    let tint: Color
    @State private var text: String
    @State private var saveError: String?

    init(conversationID: UUID, question: ChatMessage, tint: Color) {
        self.conversationID = conversationID
        self.question = question
        self.tint = tint
        _text = State(initialValue: question.text)
    }

    var body: some View {
        let hasReply = store.conversation(conversationID)?.messages.contains { $0.role == .assistant } ?? false
        TextEntrySheet(
            title: "修改问题", placeholder: "编辑后保存", confirmTitle: "保存修改", text: $text,
            confirm: save, tint: tint,
            error: { saveError },
            templates: ChatPrompt.available(hasReply: hasReply)
        )
        .onChange(of: text) { _, _ in saveError = nil }
    }

    private func save() -> Bool {
        guard !store.isGenerating(conversationID) else {
            saveError = "正在生成回复，请停止后再修改。"
            return false
        }
        guard store.conversation(conversationID)?.pendingQuestion?.id == question.id else {
            saveError = "当前问题已变更，请返回对话。"
            return false
        }
        guard store.editPendingQuestion(text, expectedID: question.id, in: conversationID) else {
            saveError = store.storageError ?? "保存失败，请重试。"
            return false
        }
        return true
    }
}

struct ConversationOutlineView: View {
    @EnvironmentObject private var store: ChatStore
    let conversationID: UUID
    let tint: Color
    let select: (UUID) -> Void
    @State private var query = ""

    var body: some View {
        let messages = store.conversation(conversationID)?.messages ?? []
        let turns = ConversationTurn.outline(for: messages)
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = turns.reversed().filter { $0.matches(terms) }

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if matches.isEmpty {
                    Label(turns.isEmpty ? "没有可定位的问题" : "未找到相关轮次",
                          systemImage: terms.isEmpty ? "list.bullet" : "magnifyingglass")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                ForEach(matches) { turn in
                    Button { select(turn.id) } label: {
                        turnCard(turn, pending: messages.last?.id == turn.id)
                    }
                    .buttonStyle(WatchRowStyle())
                    .accessibilityHint("跳到这一轮的问题")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            if let latest = messages.last {
                Button { select(latest.id) } label: {
                    Label("跳到最新消息", systemImage: "arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: true, tint: tint))
                .padding(.horizontal, 10).padding(.bottom, 3)
            }
        }
        .modifier(WatchScreen(tint: tint))
        .navigationTitle("对话目录")
        .searchable(text: $query, prompt: "搜索这段对话")
    }

    private func turnCard(_ turn: ConversationTurn, pending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("第 \(turn.number) 轮").foregroundStyle(tint)
                Spacer(minLength: 0)
                if pending {
                    Text(store.isGenerating(conversationID) ? "正在生成" : "等待回复")
                        .foregroundStyle(.secondary)
                } else if turn.isBookmarked {
                    Image(systemName: "bookmark.fill").foregroundStyle(.yellow)
                        .accessibilityLabel("含收藏回答")
                }
            }
            .font(.caption.weight(.medium))
            Text(turn.question.text)
                .font(.callout.weight(.medium))
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(10)
        .modifier(WatchPanel(tint: tint))
        .accessibilityElement(children: .combine)
    }
}
