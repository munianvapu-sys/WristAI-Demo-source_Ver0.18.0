import SwiftUI

struct ConversationWorkView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let items = store.workItems
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if items.isEmpty {
                    Label("没有待继续的对话", systemImage: "checkmark.circle")
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 18)
                }
                ForEach(items) { item in
                    NavigationLink(value: item.status == .draft ? WatchRoute.resumeDraft(item.id) : .chat(item.id)) {
                        workCard(item)
                    }
                    .buttonStyle(WatchRowStyle())
                    .accessibilityHint(item.status == .draft ? "打开草稿" : "打开对话")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: items.map(\.id))
        }
        .modifier(WatchScrollEdge())
        .modifier(WatchScreen(tint: .indigo))
        .navigationTitle("待继续")
    }

    private func workCard(_ item: ConversationWorkItem) -> some View {
        let provider = item.conversation.provider
        let tint: Color = item.status == .pendingReply ? .orange : provider.tint
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Label(provider.title, systemImage: provider.symbol).foregroundStyle(provider.tint)
                Spacer(minLength: 0)
                Text(statusTitle(item.status)).foregroundStyle(tint)
            }
            .font(.caption2.weight(.medium))
            Text(item.conversation.title)
                .font(.callout.weight(.semibold)).lineLimit(2)
            if !item.preview.isEmpty {
                Text(item.preview).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            if item.status != .draft, !item.draft.isEmpty {
                Label("另有草稿", systemImage: "pencil").font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(11).modifier(WatchPanel(tint: tint))
        .accessibilityElement(children: .combine)
    }

    private func statusTitle(_ status: ConversationWorkItem.Status) -> String {
        switch status {
        case .generating: "正在生成"
        case .pendingReply: "待回复"
        case .draft: "草稿"
        }
    }
}
