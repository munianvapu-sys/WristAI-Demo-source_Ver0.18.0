import SwiftUI

private let screenBackground = Color.black
private let panel = Color(white: 0.085)

@main
struct WristAIWatchApp: App {
    @StateObject private var store = ChatStore()
    @StateObject private var media = MediaStore()
    @StateObject private var documents = WatchDocumentLibrary()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(store)
                .environmentObject(media)
                .environmentObject(documents)
                .task { documents.activate() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, let connection = try? store.mediaConnection() {
                        media.resumePending(connection: connection)
                    } else if phase == .background {
                        media.pauseRetrieval()
                    }
                }
        }
    }
}

enum WatchRoute: Hashable {
    case provider(ModelProvider)
    case archive(ModelProvider)
    case chat(UUID, focus: UUID? = nil)
    case resumeDraft(UUID)
    case work
    case settings(ModelProvider)
    case media
    case documents
    case document(UUID)
    case problemSearch
    case bookmarks
    case search
    case prompts
    case review
    case reply(UUID, UUID)
    case about
}

private struct ConversationSelection: Identifiable {
    let id: UUID
}

private struct WatchRootView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var media: MediaStore
    @EnvironmentObject private var documents: WatchDocumentLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var path: [WatchRoute] = []

    var body: some View {
        let workCount = store.workItems.count
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let recent = store.latestConversation {
                        NavigationLink(value: WatchRoute.chat(recent.id)) {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.uturn.forward")
                                    .font(.callout.weight(.semibold)).foregroundStyle(recent.provider.tint)
                                    .frame(width: 34, height: 34).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("继续对话 · \(recent.provider.title)")
                                        .font(.caption2).foregroundStyle(recent.provider.tint).lineLimit(1)
                                    Text(recent.title).font(.callout.weight(.semibold)).lineLimit(2)
                                    if let last = recent.messages.last {
                                        if last.role == .assistant {
                                            let snippet = String(last.text.prefix(140))
                                            let preview = (try? AttributedString(markdown: snippet))
                                                .map { String($0.characters) } ?? snippet
                                            Text(preview.replacingOccurrences(of: "\n", with: " "))
                                                .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                        } else {
                                            Text(store.isGenerating(recent.id) ? "正在生成回复…" : "回复待完成")
                                                .font(.footnote).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .modifier(WatchPanel(tint: recent.provider.tint))
                        }
                        .buttonStyle(WatchRowStyle())
                        .accessibilityHint("继续最近更新的\(recent.provider.title)对话")
                    }
                    if workCount > 0 {
                        NavigationLink(value: WatchRoute.work) {
                            homeRow("待继续", subtitle: "\(workCount) 段 · 草稿与回复进度",
                                    symbol: "tray", tint: .indigo)
                                .modifier(WatchPanel(tint: .indigo))
                        }
                        .buttonStyle(WatchRowStyle())
                    }
                    VStack(spacing: 0) {
                        ForEach(ModelProvider.allCases) { provider in
                            NavigationLink(value: WatchRoute.provider(provider)) {
                                providerRow(provider)
                            }
                            .buttonStyle(WatchRowStyle())
                            if provider != ModelProvider.allCases.last {
                                Divider().padding(.leading, 53).padding(.trailing, 10)
                            }
                        }
                    }
                    .modifier(WatchPanel())
                    VStack(spacing: 0) {
                        NavigationLink(value: WatchRoute.problemSearch) {
                            homeRow("文字搜题", subtitle: "查找作业帮公开题解",
                                    symbol: "text.magnifyingglass", tint: .cyan)
                        }
                        .buttonStyle(WatchRowStyle())
                        Divider().padding(.leading, 53).padding(.trailing, 10)
                        NavigationLink(value: WatchRoute.documents) {
                            homeRow("文档", subtitle: documents.documents.isEmpty ? "从 iPhone 导入" : "\(documents.documents.count) 份离线文档",
                                    symbol: "doc.text", tint: .cyan)
                        }
                        .buttonStyle(WatchRowStyle())
                        Divider().padding(.leading, 53).padding(.trailing, 10)
                        NavigationLink(value: WatchRoute.bookmarks) {
                            let count = store.bookmarkedReplies().count
                            homeRow("回答收藏", subtitle: count == 0 ? "保存值得回看的回答" : "\(count) 条收藏 · 离线自测",
                                    symbol: "bookmark", tint: .yellow)
                        }
                        .buttonStyle(WatchRowStyle())
                        Divider().padding(.leading, 53).padding(.trailing, 10)
                        NavigationLink(value: WatchRoute.prompts) {
                            homeRow("快捷短语", subtitle: store.savedPrompts.isEmpty ? "保存常用提问方式" : "\(store.savedPrompts.count) 条个人短语",
                                    symbol: "text.quote", tint: .cyan)
                        }
                        .buttonStyle(WatchRowStyle())
                        Divider().padding(.leading, 53).padding(.trailing, 10)
                        NavigationLink(value: WatchRoute.media) {
                            homeRow("创作", subtitle: media.isBusy ? "创作任务处理中" : "图片与视频",
                                    symbol: "photo.on.rectangle.angled", tint: .mint)
                        }
                        .buttonStyle(WatchRowStyle())
                    }
                    .modifier(WatchPanel())
                    NavigationLink(value: WatchRoute.about) {
                        Label("关于 Lunar Client", systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(WatchRowStyle())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: store.latestConversation?.id)
                .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: workCount > 0)
            }
            .modifier(WatchScreen())
            .navigationTitle("Lunar Client")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(value: WatchRoute.search) {
                        Image(systemName: "magnifyingglass")
                            .accessibilityLabel("全局搜索")
                    }
                }
            }
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .provider(let provider):
                    ProviderConversations(provider: provider) { id in path.append(.chat(id)) }
                case .archive(let provider):
                    ProviderConversations(provider: provider, archived: true) { id in path.append(.chat(id)) }
                case .chat(let id, let focus):
                    ChatContent(conversationID: id, focusedMessageID: focus)
                case .resumeDraft(let id):
                    ChatContent(conversationID: id, opensDraft: true)
                case .work:
                    ConversationWorkView()
                case .settings(let provider):
                    ConnectionSettingsView(provider: provider)
                case .media:
                    MediaLibraryView()
                case .documents:
                    WatchDocumentsView()
                case .document(let id):
                    WatchDocumentReader(id: id)
                case .problemSearch:
                    ProblemSearchView { id in path.append(.resumeDraft(id)) }
                case .bookmarks:
                    SavedRepliesView()
                case .search:
                    HistorySearchView()
                case .prompts:
                    PromptLibraryView()
                case .review:
                    ReviewSessionView()
                case .reply(let conversationID, let messageID):
                    ReplyReader(conversationID: conversationID, messageID: messageID,
                                showsConversationLink: true)
                case .about:
                    AboutView()
                }
            }
        }
        .alert("存储提示", isPresented: Binding(
            get: { store.storageError != nil },
            set: { if !$0 { store.dismissError() } }
        )) {
            Button("知道了") { store.dismissError() }
        } message: {
            Text(store.storageError ?? "")
        }
    }

    private func providerRow(_ provider: ModelProvider) -> some View {
        let count = store.conversations(in: provider).count
        let mode = store.settings(for: provider).demoMode ? "演示" : "API"
        return homeRow(provider.title,
                       subtitle: store.isBusy(provider) ? "正在生成…" : "\(count) 段对话 · \(mode)",
                       symbol: provider.symbol, tint: provider.tint)
    }

    private func homeRow(_ title: String, subtitle: String, symbol: String, tint: Color) -> some View {
        return HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(subtitle)
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 3)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .padding(.horizontal, 10).padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

extension ModelProvider {
    var tint: Color {
        switch self {
        case .deepseek: .blue
        case .doubao: .orange
        case .chatgpt: .mint
        }
    }

    var symbol: String {
        switch self {
        case .deepseek: "water.waves"
        case .doubao: "sun.max"
        case .chatgpt: "sparkle"
        }
    }
}

struct WatchRowStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: configuration.isPressed)
    }
}

private struct ProviderConversations: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let provider: ModelProvider
    var archived = false
    let openChat: (UUID) -> Void
    @State private var selection: ConversationSelection?
    @State private var query = ""

    var body: some View {
        let chats = store.conversations(in: provider, archived: archived, matching: query)
        let archivedCount = archived ? 0 : store.conversations.lazy.filter {
            $0.provider == provider && $0.isArchived
        }.count
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if !archived {
                    let settings = store.settings(for: provider)
                    Label(settings.demoMode ? "离线演示" : settings.model,
                          systemImage: settings.demoMode ? "sparkle" : "network")
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).padding(.horizontal, 4)
                    if archivedCount > 0 { archiveLink(count: archivedCount) }
                }
                if chats.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: query.isEmpty ? (archived ? "archivebox" : "bubble.left.and.bubble.right") : "magnifyingglass")
                            .font(.title2).foregroundStyle(provider.tint)
                            .accessibilityHidden(true)
                        Text(query.isEmpty ? (archived ? "还没有归档对话" : "还没有对话") : "没有找到相关对话")
                            .font(.callout.weight(.medium))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                }
                ForEach(chats) { conversation in conversationRow(conversation) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: chats.map(\.id))
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            if !archived {
                Button {
                    if let id = store.create(in: provider) { openChat(id) }
                } label: {
                    Label("新建对话", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: true, tint: provider.tint))
                .disabled(!store.canWrite)
                .padding(.horizontal, 10).padding(.bottom, 3)
            }
        }
        .modifier(WatchScreen(tint: provider.tint))
        .navigationTitle(archived ? "已归档" : provider.title)
        .searchable(text: $query, prompt: Text(archived ? "搜索归档对话" : "搜索对话与消息"))
        .toolbar {
            if !archived {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(value: WatchRoute.settings(provider)) {
                        Image(systemName: "gearshape")
                            .accessibilityLabel("\(provider.title)连接设置")
                    }
                }
            }
        }
        .sheet(item: $selection) { selected in
            NavigationStack { ConversationActionsSheet(conversationID: selected.id) }
        }
    }

    private func archiveLink(count: Int) -> some View {
        NavigationLink(value: WatchRoute.archive(provider)) {
            HStack(spacing: 6) {
                Label("已归档", systemImage: "archivebox")
                    .font(.footnote.weight(.medium))
                Spacer(minLength: 6)
                Text(count, format: .number)
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 11)
            .modifier(WatchPanel())
        }
        .buttonStyle(WatchRowStyle())
        .accessibilityLabel("已归档，\(count) 段对话")
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        let snippet = String((conversation.messages.last?.text ?? "").prefix(120))
        let preview = (try? AttributedString(markdown: snippet)).map { String($0.characters) } ?? snippet
        return HStack(spacing: 3) {
            NavigationLink(value: WatchRoute.chat(conversation.id)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if !archived && conversation.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2).foregroundStyle(provider.tint)
                                .accessibilityLabel("已置顶")
                        }
                        Text(conversation.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                    }
                    if !preview.isEmpty {
                        Text(preview.replacingOccurrences(of: "\n", with: " "))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if store.isGenerating(conversation.id) {
                        Text("正在生成…").font(.caption2).foregroundStyle(provider.tint)
                    } else {
                        HStack {
                            if conversation.pendingQuestion != nil {
                                Text("待回复").foregroundStyle(.orange)
                            } else if store.hasDraft(for: conversation.id) {
                                Label("草稿", systemImage: "pencil").foregroundStyle(provider.tint)
                            } else {
                                Text(conversation.archivedAt ?? conversation.updatedAt, format: .dateTime.month().day())
                            }
                            Spacer(minLength: 4)
                            if !conversation.replyPreferences.isDefault {
                                Image(systemName: conversation.replyPreferences.style.symbol)
                                    .foregroundStyle(provider.tint)
                                    .accessibilityLabel(conversation.replyPreferences.style == .automatic
                                                        ? "自定义要求" : conversation.replyPreferences.style.title)
                            }
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.leading, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(WatchRowStyle())

            Button {
                selection = ConversationSelection(id: conversation.id)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.callout.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(WatchRowStyle())
            .foregroundStyle(.secondary)
            .accessibilityLabel("对话选项")
            .disabled(!store.canWrite)
        }
        .modifier(WatchPanel(tint: !archived && conversation.isPinned ? provider.tint : .white))
    }
}

private struct ConversationActionsSheet: View {
    private enum Page { case options, rename, delete }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ChatStore
    let conversationID: UUID
    var onSelectTurn: ((UUID) -> Void)? = nil
    @State private var page = Page.options
    @State private var draftTitle = ""

    var body: some View {
        if page == .rename {
            TextEntrySheet(
                title: "重命名对话", placeholder: "对话名称",
                confirmTitle: "保存", text: $draftTitle, allowEmpty: true,
                confirm: { store.rename(conversationID, title: draftTitle) },
                error: { store.storageError }
            )
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    if page == .delete {
                        Text("删除对话？").font(.headline)
                        Text("这段对话、消息和对应的回答收藏将从手表移除。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("删除", role: .destructive) {
                            if store.delete(conversationID) { dismiss() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(store.isGenerating(conversationID))
                    } else {
                        Text("对话选项").font(.headline)
                        if let conversation = store.conversation(conversationID) {
                            if let onSelectTurn, conversation.messages.contains(where: { $0.role == .user }) {
                                NavigationLink {
                                    ConversationOutlineView(conversationID: conversationID,
                                                            tint: conversation.provider.tint, select: onSelectTurn)
                                } label: {
                                    Label("对话目录", systemImage: "list.bullet.rectangle")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .modifier(WatchActionStyle(tint: conversation.provider.tint))
                            }
                            NavigationLink {
                                ConversationPreferencesView(conversationID: conversationID) { dismiss() }
                            } label: {
                                Label("回答偏好", systemImage: "slider.horizontal.3")
                                    .frame(maxWidth: .infinity)
                            }
                            .modifier(WatchActionStyle(prominent: true, tint: conversation.provider.tint))
                            NavigationLink {
                                ConnectionSettingsView(provider: conversation.provider)
                            } label: {
                                Label("模型与 API", systemImage: "network")
                                    .frame(maxWidth: .infinity)
                            }
                            .modifier(WatchActionStyle(tint: conversation.provider.tint))
                            Button {
                                if store.setArchived(!conversation.isArchived, for: conversationID) { dismiss() }
                            } label: {
                                Label(conversation.isArchived ? "移回对话列表" : "归档对话",
                                      systemImage: conversation.isArchived ? "tray.and.arrow.up" : "archivebox")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .modifier(WatchActionStyle(tint: conversation.provider.tint))
                            .disabled(!store.canWrite)
                            if !conversation.isArchived {
                                Button {
                                    if store.togglePinned(conversationID) { dismiss() }
                                } label: {
                                    Label(conversation.isPinned ? "取消置顶" : "置顶对话",
                                          systemImage: conversation.isPinned ? "pin.slash" : "pin")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        Button {
                            draftTitle = store.conversation(conversationID)?.customTitle ?? ""
                            page = .rename
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        .buttonStyle(.bordered)
                        if !store.isGenerating(conversationID) {
                            Button("删除对话", role: .destructive) { page = .delete }
                                .buttonStyle(.bordered)
                        }
                    }
                    if let error = store.storageError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                    Button("取消", role: .cancel) { dismiss() }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .padding(10)
            }
            .modifier(WatchScreen(tint: store.conversation(conversationID)?.provider.tint))
        }
    }
}

struct WatchDisclosure<Header: View, Details: View>: View {
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let header: Header
    private let details: Details

    init(isExpanded: Binding<Bool>, @ViewBuilder content: () -> Details, @ViewBuilder label: () -> Header) {
        _isExpanded = isExpanded
        header = label()
        details = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 8 : 0) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    header.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0)).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(WatchRowStyle())
            .accessibilityValue(isExpanded ? "已展开" : "已收起")
            .accessibilityHint("轻点展开或收起内容")
            if isExpanded {
                details.transition(reduceMotion ? .identity : .opacity)
            }
        }
    }
}

struct WatchPanel: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var tint: Color = .white

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(panel)
                    .overlay {
                        if !reduceTransparency {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(LinearGradient(colors: [tint.opacity(0.11), .clear],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(LinearGradient(
                        colors: contrast == .increased ? [.white.opacity(0.55), .white.opacity(0.55)]
                            : [.white.opacity(0.12), tint.opacity(0.06)],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
    }
}

struct WatchScreen: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    screenBackground
                    if !reduceTransparency {
                        RadialGradient(colors: [(tint ?? .indigo).opacity(0.16), .clear],
                                       center: .topLeading, startRadius: 0, endRadius: 180)
                    }
                }
                .ignoresSafeArea()
            }
    }
}

struct WatchActionStyle: ViewModifier {
    var prominent = false
    var tint: Color = .mint

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(watchOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent).tint(tint)
            } else {
                content.buttonStyle(.glass).tint(tint)
            }
        } else {
            legacyStyle(content)
        }
        #else
        legacyStyle(content)
        #endif
    }

    @ViewBuilder
    private func legacyStyle(_ content: Content) -> some View {
        if prominent {
            content.buttonStyle(.borderedProminent).tint(tint)
        } else {
            content.buttonStyle(.bordered).tint(tint)
        }
    }
}

struct ChatContent: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let conversationID: UUID
    var focusedMessageID: UUID? = nil
    var opensDraft = false
    @State private var didOpenDraft = false
    @State private var composer = false
    @State private var showsActions = false
    @State private var questionToEdit: ChatMessage?
    @State private var selectedTurnID: UUID?
    @State private var withdrawalID: UUID?
    @State private var confirmsWithdrawal = false

    private var conversation: Conversation? { store.conversation(conversationID) }
    private var provider: ModelProvider { conversation?.provider ?? .deepseek }
    private var settings: APISettings { store.settings(for: provider) }
    private var preferences: ReplyPreferences { conversation?.replyPreferences ?? ReplyPreferences() }
    private var messages: [ChatMessage] { conversation?.messages ?? [] }
    private var generating: Bool { store.isGenerating(conversationID) }
    private var pendingQuestion: ChatMessage? { conversation?.pendingQuestion }
    private var generationTitle: String {
        guard provider == .deepseek else { return "正在生成…" }
        let options = settings.deepSeekOptions
        if options.webSearch { return options.thinking ? "正在思考与检索…" : "正在检索并生成…" }
        return options.thinking ? "正在深度思考…" : "正在生成…"
    }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.24) }
    private var messageTransition: AnyTransition {
        reduceMotion ? .identity : .offset(y: 6).combined(with: .opacity)
    }
    private var composerTitle: String {
        if generating { return "停止生成" }
        if store.hasDraft(for: conversationID) { return "继续草稿" }
        return messages.isEmpty ? "输入问题" : "继续提问"
    }
    private var composerSymbol: String {
        if generating { return "stop.fill" }
        return "square.and.pencil"
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if messages.isEmpty { emptyState }
                    ForEach(messages) { message in
                        MessageBubble(conversationID: conversationID, message: message, provider: provider)
                            .id(message.id)
                            .transition(messageTransition)
                    }
                    requestState
                        .transition(reduceMotion ? .identity : .opacity)
                    Color.clear.frame(height: 1).id("end-of-conversation")
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .animation(motion, value: messages.count)
                .animation(motion, value: generating)
            }
            .modifier(WatchScrollEdge())
            .onChange(of: messages.last?.id) { _, _ in
                if messages.last?.role == .assistant {
                    scrollToLatestReply(proxy, animated: true)
                } else {
                    scrollToEnd(proxy, animated: true)
                }
            }
            .onChange(of: generating) { _, isGenerating in
                if isGenerating || pendingQuestion != nil { scrollToEnd(proxy, animated: true) }
            }
            .task(id: conversationID) {
                if let focusedMessageID, messages.contains(where: { $0.id == focusedMessageID }) {
                    proxy.scrollTo(focusedMessageID, anchor: .top)
                } else {
                    scrollToLatestReply(proxy, animated: false)
                }
                if opensDraft, !didOpenDraft {
                    didOpenDraft = true
                    if store.canWrite, !generating, pendingQuestion == nil, store.hasDraft(for: conversationID) {
                        composer = true
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 6) {
                composerBar(jumpToLatest: { scrollToLatestReply(proxy, animated: true) })
                    .padding(.horizontal, 10)
                    .padding(.bottom, 3)
            }
            .sheet(isPresented: $showsActions, onDismiss: {
                if conversation == nil {
                    dismiss()
                } else if let selectedTurnID {
                    withAnimation(motion) { proxy.scrollTo(selectedTurnID, anchor: .top) }
                }
                selectedTurnID = nil
            }) {
                NavigationStack {
                    ConversationActionsSheet(conversationID: conversationID, onSelectTurn: { id in
                        selectedTurnID = id
                        showsActions = false
                    })
                }
            }
        }
        .modifier(WatchScreen(tint: provider.tint))
        .navigationTitle(conversation?.title ?? "对话")
        .sensoryFeedback(.success, trigger: messages.last(where: { $0.role == .assistant })?.id)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsActions = true } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("对话选项与对话目录")
            }
        }
        .sheet(item: $questionToEdit) { question in
            PendingQuestionEditor(conversationID: conversationID, question: question, tint: provider.tint)
        }
        .sheet(isPresented: $composer) {
            ChatDraftEditor(conversationID: conversationID)
        }
        .alert("撤回为草稿？", isPresented: $confirmsWithdrawal, presenting: withdrawalID) { id in
            Button("撤回为草稿") {
                _ = store.withdrawPendingQuestion(id, in: conversationID)
            }
            Button("取消", role: .cancel) { }
        } message: { _ in
            Text(store.hasDraft(for: conversationID)
                 ? "问题会移回输入框，和已有草稿一起保留。"
                 : "问题会移回输入框，可以编辑或换个问题。")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: provider.symbol)
                .font(.title2)
                .foregroundStyle(provider.tint)
                .frame(width: 42, height: 42)
                .background(provider.tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            Text("想聊点什么？").font(.headline)
            ForEach([ChatPrompt.concept, .problem, .translation]) { template in
                Button {
                    store.saveDraft(template.appending(to: store.draft(for: conversationID)), for: conversationID)
                    composer = true
                } label: {
                    Label(template.title, systemImage: template.symbol)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .modifier(WatchActionStyle(tint: provider.tint))
                .disabled(!store.canWrite)
            }
            if settings.demoMode {
                Button("看看排版") { _ = store.send("看看排版", to: conversationID) }
                    .modifier(WatchActionStyle(tint: provider.tint))
                    .disabled(!store.canWrite || store.isBusy(provider))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var requestState: some View {
        if generating {
            HStack(spacing: 7) {
                if !reduceMotion { ProgressView().controlSize(.small).accessibilityHidden(true) }
                Text(generationTitle).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if let pendingQuestion {
            VStack(alignment: .leading, spacing: 6) {
                Label("回复未完成", systemImage: "exclamationmark.circle")
                    .font(.footnote.weight(.semibold))
                Text(store.requestError(for: conversationID) ?? "问题已保存。")
                Button {
                    withdrawalID = pendingQuestion.id
                    confirmsWithdrawal = true
                } label: {
                    Label("撤回为草稿", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(tint: provider.tint))
                .foregroundStyle(.primary)
                .disabled(!store.canWrite)
            }
            .font(.footnote).foregroundStyle(.orange)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .modifier(WatchPanel(tint: .orange))
        }
    }

    @ViewBuilder
    private func composerBar(jumpToLatest: @escaping () -> Void) -> some View {
        if !generating, let question = pendingQuestion {
            HStack(spacing: 6) {
                Button { questionToEdit = question } label: {
                    Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
                }
                .modifier(WatchActionStyle(tint: provider.tint))
                .accessibilityLabel("修改未完成的问题")
                .disabled(!store.canWrite)
                Button { store.retry(conversationID) } label: {
                    VStack(spacing: 1) {
                        Text("重试回复").font(.callout.weight(.semibold))
                        if !settings.demoMode { Text("可能收费").font(.caption2) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: true, tint: provider.tint))
                .accessibilityElement(children: .combine)
                .disabled(!store.canWrite || store.isBusy(provider))
            }
        } else {
            HStack(spacing: 6) {
                Button {
                    if generating { store.stop(conversationID) }
                    else { composer = true }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(composerTitle).font(.callout.weight(.semibold))
                            if !generating, !preferences.isDefault {
                                Text(preferences.style == .automatic ? "自定义要求" : preferences.style.title)
                                    .font(.caption2)
                            }
                        }
                        Spacer(minLength: 6)
                        Image(systemName: composerSymbol)
                            .font(.callout.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: !generating, tint: provider.tint))
                .accessibilityHint(settings.demoMode ? "正在使用离线演示" : "正在使用真实接口")
                .disabled(!store.canWrite || conversation == nil)
                if messages.count >= 4 {
                    Button(action: jumpToLatest) {
                        Image(systemName: "arrow.down").frame(minWidth: 44, minHeight: 44)
                    }
                    .modifier(WatchActionStyle(tint: provider.tint))
                    .accessibilityLabel("回到最新消息")
                }
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !messages.isEmpty else { return }
        withAnimation(animated ? motion : nil) {
            proxy.scrollTo("end-of-conversation", anchor: .bottom)
        }
    }

    private func scrollToLatestReply(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let latest = messages.last, latest.role == .assistant else {
            scrollToEnd(proxy, animated: animated)
            return
        }
        withAnimation(animated ? motion : nil) { proxy.scrollTo(latest.id, anchor: .top) }
    }
}

struct WatchScrollEdge: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(watchOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct MessageBubble: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsSources = false
    @State private var showsReader = false
    let conversationID: UUID
    let message: ChatMessage
    let provider: ModelProvider
    private var citations: [ReplyAnnotation.Citation] {
        var seen = Set<String>()
        return (message.annotations ?? []).compactMap { annotation in
            guard annotation.type == "url_citation", let citation = annotation.urlCitation,
                  let url = URL(string: citation.url), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host != nil, seen.insert(citation.url).inserted else { return nil }
            return citation
        }
    }

    var body: some View {
        let isUser = message.role == .user
        VStack(alignment: .leading, spacing: 6) {
            if !isUser {
                HStack {
                    Label(provider.title, systemImage: provider.symbol)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(provider.tint)
                    Spacer(minLength: 4)
                    Button { showsReader = true } label: {
                        Image(systemName: message.isBookmarked ? "bookmark.fill" : "text.alignleft")
                            .font(.footnote)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(message.isBookmarked ? Color.yellow : .secondary)
                    .accessibilityLabel(message.isBookmarked ? "阅读已收藏的回复" : "专注阅读与收藏这条回复")
                }
            }
            if isUser {
                Text(message.text).font(.body).fixedSize(horizontal: false, vertical: true)
            } else {
                FormattedReply(source: message.text, tint: provider.tint)
                    .tint(provider.tint)
                if !citations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                                showsSources.toggle()
                            }
                        } label: {
                            HStack {
                                Text("来源（\(citations.count)）")
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .rotationEffect(.degrees(showsSources ? 180 : 0))
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityValue(showsSources ? "已展开" : "已收起")
                        if showsSources {
                            ForEach(citations, id: \.url) { citation in
                                if let url = URL(string: citation.url) {
                                    Link(citation.title ?? url.host ?? citation.url, destination: url)
                                        .lineLimit(2).padding(.vertical, 4)
                                }
                            }
                        }
                    }
                    .font(.footnote).tint(provider.tint)
                }
            }
        }
        .lineSpacing(2)
        .padding(isUser ? 10 : 0)
        .background(isUser ? provider.tint.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            if isUser {
                RoundedRectangle(cornerRadius: 17)
                    .strokeBorder(provider.tint.opacity(contrast == .increased ? 0.8 : 0.2), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .padding(.leading, isUser ? 14 : 1)
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .sheet(isPresented: $showsReader) {
            NavigationStack {
                ReplyReader(conversationID: conversationID, messageID: message.id)
            }
        }
    }
}

struct TextEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let placeholder: String
    let confirmTitle: String
    @Binding var text: String
    var allowEmpty = false
    let confirm: () -> Bool
    var tint: Color = .mint
    var error: () -> String? = { nil }
    var cancelTitle = "取消"
    var templates: [ChatPrompt] = []
    var submissionEnabled = true
    var statusMessage: String? = nil
    @State private var showsTemplates = false

    private var canConfirm: Bool {
        submissionEnabled && (allowEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(title).font(.headline)
                TextField(placeholder, text: $text).onSubmit(submit)
                if !templates.isEmpty {
                    Button { showsTemplates = true } label: {
                        Label("提问模板", systemImage: "lightbulb")
                            .frame(maxWidth: .infinity)
                    }
                    .modifier(WatchActionStyle(tint: tint))
                }
                if let message = error() {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }
                if let statusMessage {
                    Text(statusMessage).font(.footnote).foregroundStyle(.secondary)
                }
                Button(cancelTitle, role: .cancel) { dismiss() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            Button(action: submit) {
                Text(confirmTitle).frame(maxWidth: .infinity, minHeight: 34)
            }
            .modifier(WatchActionStyle(prominent: true, tint: tint))
            .disabled(!canConfirm)
            .padding(.horizontal, 10).padding(.bottom, 3)
        }
        .modifier(WatchScreen(tint: tint))
        .sheet(isPresented: $showsTemplates) {
            ChatPromptsSheet(templates: templates, tint: tint, draft: text) { prompt in
                text = ChatPrompt.appending(prompt, to: text)
            }
        }
    }

    private func submit() {
        if canConfirm, confirm() { dismiss() }
    }
}

struct ConnectionSettingsView: View {
    @EnvironmentObject private var store: ChatStore
    let provider: ModelProvider
    @State private var draft = APISettings()
    @State private var key = ""
    @State private var clearKey = false
    @State private var saved = false
    @State private var loaded = false

    private func deepSeekBinding<Value>(_ keyPath: WritableKeyPath<DeepSeekSettings, Value>) -> Binding<Value> {
        Binding(get: { draft.deepSeekOptions[keyPath: keyPath] }, set: { value in
            var options = draft.deepSeekOptions
            options[keyPath: keyPath] = value
            draft.deepSeek = options
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("演示模式", isOn: $draft.demoMode).tint(provider.tint)
                    Text(draft.demoMode ? "离线演示，无 API 费用。" : "对话会发送到指定服务，可能产生费用。")
                        .font(.footnote)
                        .foregroundStyle(draft.demoMode ? Color.secondary : .orange)
                }
                .padding(10).modifier(WatchPanel())

                if provider == .deepseek {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("模型", selection: $draft.model) {
                            Text("Flash").tag("deepseek-flash")
                            Text("V4 Pro").tag("deepseek-v4-pro")
                            if !["deepseek-flash", "deepseek-v4-pro"].contains(draft.model) {
                                Text("自定义模型").tag(draft.model)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        Toggle("深度思考", isOn: deepSeekBinding(\.thinking))
                        if draft.deepSeekOptions.thinking {
                            Picker("推理等级", selection: deepSeekBinding(\.effort)) {
                                ForEach(DeepSeekSettings.Effort.allCases) { effort in
                                    Text(effort.title).tag(effort)
                                }
                            }
                            .pickerStyle(.navigationLink)
                        }
                        Toggle("联网搜索", isOn: deepSeekBinding(\.webSearch))
                            .disabled(!draft.supportsDeepSeekSearch)
                        Text(draft.supportsDeepSeekSearch
                             ? "开启联网后，模型按需检索网页并提供来源。"
                             : "联网搜索适用于 Flash 模型。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("保存后应用于下一次请求。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .tint(provider.tint).padding(10).modifier(WatchPanel())
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("API 基础地址（HTTPS）").font(.footnote).foregroundStyle(.secondary)
                    TextField(provider.defaults.baseURL, text: $draft.baseURL)
                    Text(provider == .deepseek ? "模型 ID（可自填）" : "模型名称")
                        .font(.footnote).foregroundStyle(.secondary)
                    TextField(provider == .doubao ? "接入点 ID 或模型 ID" : provider.defaults.model, text: $draft.model)
                    Text("API Key").font(.footnote).foregroundStyle(.secondary)
                    SecureField(store.hasKey(for: provider) ? "留空保留已存密钥" : "输入密钥", text: $key)
                        .disabled(clearKey)
                    if store.hasKey(for: provider) {
                        Toggle("删除已存密钥", isOn: $clearKey)
                    }
                }
                .autocorrectionDisabled()
                .padding(10).modifier(WatchPanel())
                Text("支持 OpenAI Chat Completions 接口。密钥保存在手表 Keychain。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Button {
                    if store.saveSettings(draft, for: provider, key: key, clearKey: clearKey) {
                        draft = store.settings(for: provider)
                        key = ""
                        clearKey = false
                        saved = true
                    }
                } label: {
                    Label("保存设置", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .modifier(WatchActionStyle(prominent: true, tint: provider.tint))
                .disabled(store.isBusy(provider) || store.isTesting(provider))

                Button { store.testConnection(draft, for: provider, key: key) } label: {
                    Label("测试接口", systemImage: "network").frame(maxWidth: .infinity)
                }
                    .modifier(WatchActionStyle())
                    .accessibilityHint("发送一次请求，可能产生费用")
                    .disabled(store.isBusy(provider) || store.isTesting(provider) || clearKey)
                if store.isTesting(provider) {
                    Text("正在连接…").font(.footnote)
                }
                if let result = store.connectionResult(for: provider) {
                    Text(result).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .modifier(WatchScrollEdge())
        .modifier(WatchScreen(tint: provider.tint))
        .navigationTitle(provider.title)
        .onAppear {
            if !loaded {
                draft = store.settings(for: provider)
                if provider == .deepseek {
                    draft.deepSeek = draft.deepSeekOptions
                }
                loaded = true
            }
        }
        .onChange(of: draft.model) { _, _ in
            if provider == .deepseek, !draft.supportsDeepSeekSearch, draft.deepSeekOptions.webSearch {
                var options = draft.deepSeekOptions
                options.webSearch = false
                draft.deepSeek = options
            }
        }
        .alert("设置已保存", isPresented: $saved) {
            Button("知道了", role: .cancel) { }
        }
    }
}

private struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Lunar Client").font(.headline)
                Text("0.18.0").font(.caption).foregroundStyle(.secondary)
                Text("在手表上提问、连续追问和查看对话。聊天历史保存在本机。")
                    .font(.body)
                Text("默认离线演示。可在连接设置中填写自己的 API Key。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .modifier(WatchScreen())
        .navigationTitle("关于")
    }
}
