import Foundation
import SwiftUI

struct SavedRepliesView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""

    var body: some View {
        let replies = store.bookmarkedReplies(matching: query)
        let hasBookmarks = query.isEmpty ? !replies.isEmpty : !store.bookmarkedReplies().isEmpty
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if replies.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: query.isEmpty ? "bookmark" : "magnifyingglass")
                            .font(.title2).foregroundStyle(.yellow).accessibilityHidden(true)
                        Text(query.isEmpty ? "收藏值得回看的回答" : "没有找到相关收藏")
                            .font(.callout.weight(.semibold))
                        if query.isEmpty {
                            Text("打开回复的阅读页，点右上角的「···」收藏。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                ForEach(replies) { reply in
                    NavigationLink(value: WatchRoute.reply(reply.conversationID, reply.id)) {
                        replyRow(reply)
                    }
                    .buttonStyle(WatchRowStyle())
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: replies.map(\.id))
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            if hasBookmarks {
                NavigationLink(value: WatchRoute.review) {
                    Label(store.reviewSession?.isFinished == false ? "继续自测" : "离线自测",
                          systemImage: "rectangle.on.rectangle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: true, tint: .mint))
                .padding(.horizontal, 10).padding(.bottom, 3)
            }
        }
        .modifier(WatchScreen(tint: .yellow))
        .navigationTitle("回答收藏")
        .searchable(text: $query, prompt: "搜索问题、回答或模型")
    }

    private func replyRow(_ reply: SavedReply) -> some View {
        let source = String(reply.message.text.prefix(220))
        let preview = (try? AttributedString(markdown: source)).map { String($0.characters) } ?? source
        return VStack(alignment: .leading, spacing: 6) {
            Label(reply.provider.title, systemImage: reply.provider.symbol)
                .font(.caption2.weight(.medium)).foregroundStyle(reply.provider.tint)
            Text(reply.question.isEmpty ? reply.conversationTitle : reply.question)
                .font(.callout.weight(.semibold)).lineLimit(2)
            Text(preview.replacingOccurrences(of: "\n", with: " "))
                .font(.footnote).foregroundStyle(.secondary).lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).modifier(WatchPanel(tint: reply.provider.tint))
        .accessibilityElement(children: .combine)
    }
}

private enum ReaderSize: String, CaseIterable, Identifiable {
    case system, large, larger
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .large: "较大"
        case .larger: "更大"
        }
    }

    func resolved(_ systemSize: DynamicTypeSize) -> DynamicTypeSize {
        switch self {
        case .system: systemSize
        case .large: max(systemSize, .xxLarge)
        case .larger: max(systemSize, .xxxLarge)
        }
    }
}

struct ReplyReader: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dynamicTypeSize) private var systemSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reader.size") private var readerSize = ReaderSize.system
    @AppStorage("reader.relaxedSpacing") private var relaxedSpacing = false
    @State private var showsOptions = false
    @State private var showsQuestion = false
    @State private var selectedSection: ReplySection?
    @State private var branchID: UUID?
    @State private var showsBranch = false
    let conversationID: UUID
    let messageID: UUID
    var showsConversationLink = false

    private var conversation: Conversation? { store.conversation(conversationID) }
    private var message: ChatMessage? { conversation?.messages.first { $0.id == messageID } }
    private var provider: ModelProvider { conversation?.provider ?? .deepseek }
    private var question: String? {
        guard let conversation,
              let index = conversation.messages.firstIndex(where: { $0.id == messageID }) else { return nil }
        return conversation.messages[..<index].last { $0.role == .user }?.text
    }

    var body: some View {
        let blocks = ReplyFormatting.blocks(message?.text ?? "")
        let sections = ReplyFormatting.sections(in: blocks)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if message != nil {
                        if let question {
                            WatchDisclosure(isExpanded: $showsQuestion) {
                                Text(question).font(.footnote).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } label: {
                                Label("原始问题", systemImage: "bubble.left")
                                    .font(.footnote).foregroundStyle(provider.tint)
                            }
                            Divider()
                        }
                        FormattedReply(blocks: blocks, tint: provider.tint, messageID: messageID)
                            .dynamicTypeSize(readerSize.resolved(systemSize))
                            .lineSpacing(relaxedSpacing ? 6 : 3)
                        if showsConversationLink {
                            NavigationLink(value: WatchRoute.chat(conversationID, focus: messageID)) {
                                Label("回到对话", systemImage: "bubble.left.and.bubble.right")
                                    .frame(maxWidth: .infinity)
                            }
                            .modifier(WatchActionStyle(tint: provider.tint))
                            .padding(.top, 6)
                        }
                    } else {
                        Label("这条回复已移除", systemImage: "bubble.left")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .modifier(WatchScrollEdge())
            .modifier(WatchScreen(tint: provider.tint))
            .navigationTitle("阅读回复")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showsOptions = true } label: {
                        Image(systemName: message?.isBookmarked == true ? "bookmark.fill" : "ellipsis")
                            .foregroundStyle(message?.isBookmarked == true ? Color.yellow : .primary)
                    }
                    .accessibilityLabel("收藏、分支与阅读设置")
                    .disabled(message == nil)
                }
            }
            .sensoryFeedback(.selection, trigger: message?.isBookmarked)
            .sheet(isPresented: $showsOptions, onDismiss: {
                if branchID != nil {
                    showsBranch = true
                    return
                }
                guard let section = selectedSection else { return }
                selectedSection = nil
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
                    proxy.scrollTo("\(messageID.uuidString).\(section.id)", anchor: .top)
                }
            }) {
                ReplyOptionsSheet(conversationID: conversationID, messageID: messageID, sections: sections,
                    onSelectSection: { section in
                        selectedSection = section
                        showsOptions = false
                    },
                    onCreateBranch: { id in
                        branchID = id
                        showsOptions = false
                    })
            }
            .navigationDestination(isPresented: $showsBranch) {
                if let branchID {
                    ChatContent(conversationID: branchID)
                }
            }
            .onChange(of: showsBranch) { _, isPresented in
                if !isPresented { branchID = nil }
            }
        }
    }
}

private struct ReplyOptionsSheet: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var systemSize
    @AppStorage("reader.size") private var readerSize = ReaderSize.system
    @AppStorage("reader.relaxedSpacing") private var relaxedSpacing = false
    @State private var confirmsBranch = false
    let conversationID: UUID
    let messageID: UUID
    let sections: [ReplySection]
    let onSelectSection: (ReplySection) -> Void
    let onCreateBranch: (UUID) -> Void

    private var conversation: Conversation? { store.conversation(conversationID) }
    private var message: ChatMessage? { conversation?.messages.first { $0.id == messageID } }
    private var canBranch: Bool {
        guard store.canWrite, let messages = conversation?.messages,
              let end = messages.firstIndex(where: { $0.id == messageID }),
              messages[end].role == .assistant else { return false }
        return messages[..<end].contains { $0.role == .user }
    }
    private var tint: Color { conversation?.provider.tint ?? .mint }
    private var reasoning: String? {
        guard let content = message?.reasoningContent,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return content
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        if store.toggleBookmark(messageID, in: conversationID) { dismiss() }
                    } label: {
                        Label(message?.isBookmarked == true ? "取消收藏" : "收藏回答",
                              systemImage: message?.isBookmarked == true ? "bookmark.slash" : "bookmark")
                            .frame(maxWidth: .infinity)
                    }
                    .modifier(WatchActionStyle(prominent: true, tint: .yellow))
                    .disabled(!store.canWrite || message == nil)
                    Button {
                        confirmsBranch = true
                    } label: {
                        Label("从此处开分支", systemImage: "arrow.triangle.branch")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .modifier(WatchActionStyle(tint: tint))
                    .disabled(!canBranch)
                    if !sections.isEmpty {
                        NavigationLink {
                            ReplyOutlineView(sections: sections, tint: tint, select: onSelectSection)
                        } label: {
                            Label("回答目录", systemImage: "list.bullet")
                                .frame(maxWidth: .infinity)
                        }
                        .modifier(WatchActionStyle(tint: tint))
                    }
                    if let reasoning {
                        NavigationLink {
                            ScrollView {
                                FormattedReply(source: reasoning, tint: tint)
                                    .dynamicTypeSize(readerSize.resolved(systemSize))
                                    .lineSpacing(relaxedSpacing ? 6 : 3)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                            }
                            .modifier(WatchScreen(tint: tint))
                            .navigationTitle("思考过程")
                        } label: {
                            Label("思考过程", systemImage: "brain")
                                .frame(maxWidth: .infinity)
                        }
                        .modifier(WatchActionStyle(tint: tint))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("阅读字号", selection: $readerSize) {
                            ForEach(ReaderSize.allCases) { size in
                                Text(size.title).tag(size)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        Toggle("宽松行距", isOn: $relaxedSpacing).tint(.mint)
                    }
                    .padding(11).modifier(WatchPanel())
                    Text("系统字号更大时优先使用系统字号。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let error = store.storageError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .modifier(WatchScreen())
            .navigationTitle("回复选项")
            .alert("从这条回答开分支？", isPresented: $confirmsBranch) {
                Button("创建分支") {
                    if let id = store.branch(conversationID, through: messageID) { onCreateBranch(id) }
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("复制截至这条回答的消息，在独立对话中继续追问。")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct ReplyOutlineView: View {
    let sections: [ReplySection]
    let tint: Color
    let select: (ReplySection) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(sections) { section in
                    let title = (try? AttributedString(markdown: section.title))
                        .map { String($0.characters) } ?? section.title
                    Button { select(section) } label: {
                        Text(title)
                            .font(.callout.weight(section.level < 3 ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.leading, CGFloat(min(section.level - 1, 2) * 8))
                            .padding(11).modifier(WatchPanel(tint: tint))
                    }
                    .buttonStyle(WatchRowStyle())
                    .accessibilityHint("跳转到这节回答")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .modifier(WatchScreen(tint: tint))
        .navigationTitle("回答目录")
    }
}
