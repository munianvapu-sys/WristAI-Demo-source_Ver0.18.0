import SwiftUI

struct HistorySearchView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var bookmarksOnly = false
    @State private var visibleLimit = 30

    var body: some View {
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let results = HistorySearchResult.find(in: store.conversations, query: query,
                                               bookmarksOnly: bookmarksOnly, limit: visibleLimit + 1)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Toggle("仅收藏", isOn: $bookmarksOnly)
                    .tint(.yellow)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .modifier(WatchPanel())
                if results.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2).foregroundStyle(.cyan).accessibilityHidden(true)
                        Text(emptyTitle(hasQuery: hasQuery, bookmarksOnly: bookmarksOnly))
                            .font(.callout.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                ForEach(results.prefix(visibleLimit)) { result in
                    NavigationLink(value: destination(for: result)) {
                        resultCard(result)
                    }
                    .buttonStyle(WatchRowStyle())
                }
                if results.count > visibleLimit {
                    Button {
                        visibleLimit += 30
                    } label: {
                        Text("显示更多").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .modifier(WatchActionStyle(tint: .cyan))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: bookmarksOnly)
        }
        .modifier(WatchScrollEdge())
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle("全局搜索")
        .searchable(text: $query, prompt: "搜索标题或消息")
        .onChange(of: query) { _, _ in visibleLimit = 30 }
        .onChange(of: bookmarksOnly) { _, _ in visibleLimit = 30 }
    }

    private func emptyTitle(hasQuery: Bool, bookmarksOnly: Bool) -> String {
        if !hasQuery { return "输入关键词搜索历史" }
        return bookmarksOnly ? "没有找到相关收藏" : "没有找到相关对话"
    }

    private func destination(for result: HistorySearchResult) -> WatchRoute {
        if bookmarksOnly, let messageID = result.id.messageID {
            return .reply(result.id.conversationID, messageID)
        }
        return .chat(result.id.conversationID, focus: result.id.messageID)
    }

    private func resultCard(_ result: HistorySearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label(result.provider.title, systemImage: result.provider.symbol)
                    .foregroundStyle(result.provider.tint)
                Spacer(minLength: 0)
                if result.isBookmarked {
                    Image(systemName: "bookmark.fill").foregroundStyle(.yellow)
                        .accessibilityLabel("已收藏")
                }
                if result.isArchived {
                    Image(systemName: "archivebox").foregroundStyle(.secondary)
                        .accessibilityLabel("已归档")
                }
                Text(result.role == .user ? "问题" : result.role == .assistant ? "回答" : "对话")
                    .foregroundStyle(.secondary)
            }
            .font(.caption2.weight(.medium))
            Text(result.title).font(.callout.weight(.semibold)).lineLimit(2)
            if !result.snippet.isEmpty {
                Text(result.snippet).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(11).modifier(WatchPanel(tint: result.provider.tint))
        .accessibilityElement(children: .combine)
    }
}
