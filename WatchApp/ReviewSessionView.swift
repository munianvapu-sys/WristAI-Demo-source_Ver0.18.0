import SwiftUI

struct ReviewSessionView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealedMessageID: UUID?
    @State private var confirmsRestart = false
    @State private var gradeCount = 0

    var body: some View {
        let replies = store.bookmarkedReplies()
        let currentReply = replies.first { $0.id == store.reviewSession?.currentMessageID }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Color.clear.frame(height: 0).id("review.top").accessibilityHidden(true)
                    if let error = store.reviewStorageError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                    if !store.canWrite {
                        Text("历史暂时无法读取，自测已暂停。")
                            .font(.footnote).foregroundStyle(.orange)
                    } else if replies.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bookmark").font(.title2).foregroundStyle(.yellow)
                                .accessibilityHidden(true)
                            Text("先收藏想复习的回答").font(.callout.weight(.semibold))
                            Text("自测会先展示原始问题，再揭晓收藏的回答。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                    } else if let session = store.reviewSession {
                        progress(session)
                        if let reply = currentReply {
                            question(reply)
                            if revealedMessageID == reply.id {
                                VStack(alignment: .leading, spacing: 10) {
                                    Label("收藏的回答", systemImage: "bookmark.fill")
                                        .font(.footnote.weight(.semibold)).foregroundStyle(.yellow)
                                        .accessibilityAddTraits(.isHeader)
                                    FormattedReply(source: reply.message.text, tint: reply.provider.tint)
                                    NavigationLink {
                                        ReplyReader(conversationID: reply.conversationID, messageID: reply.id)
                                    } label: {
                                        Label("专注阅读", systemImage: "doc.text.magnifyingglass")
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                    }
                                    .modifier(WatchActionStyle(tint: reply.provider.tint))
                                }
                                .id("review.answer")
                                .transition(reduceMotion ? .identity : .opacity)
                            }
                        } else if session.isFinished {
                            VStack(spacing: 10) {
                                Image(systemName: session.total == 0 ? "rectangle.on.rectangle" : "checkmark.circle")
                                    .font(.largeTitle).foregroundStyle(.mint).accessibilityHidden(true)
                                Text(session.total == 0 ? "开始新一轮自测" : "本轮已完成")
                                    .font(.headline)
                                if session.total > 0 {
                                    Text("已记住 \(session.completed.count) 条收藏。")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Button { store.prepareReview(restart: true) } label: {
                                    Text(session.total == 0 ? "开始自测 · \(replies.count) 条" : "再测一轮 · \(replies.count) 条")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .modifier(WatchActionStyle(prominent: true, tint: .mint))
                                .disabled(!store.canReview)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                        } else {
                            Button("重试更新自测范围") { store.prepareReview() }
                                .modifier(WatchActionStyle(tint: .mint)).disabled(!store.canReview)
                        }
                    } else if store.canReview {
                        Button("重试开始自测") { store.prepareReview() }
                            .modifier(WatchActionStyle(prominent: true, tint: .mint))
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 6)
            }
            .modifier(WatchScrollEdge())
            .safeAreaInset(edge: .bottom, spacing: 6) {
                if let reply = currentReply {
                    controls(reply)
                        .padding(.horizontal, 10).padding(.bottom, 3)
                }
            }
            .modifier(WatchScreen(tint: .mint))
            .navigationTitle("离线自测")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { confirmsRestart = true } label: {
                        Image(systemName: "arrow.clockwise").accessibilityLabel("重新开始自测")
                    }
                    .disabled(store.reviewSession?.isFinished != false || replies.isEmpty || !store.canReview)
                }
            }
            .onAppear { store.prepareReview() }
            .onChange(of: replies.map(\.id)) { _, _ in store.prepareReview() }
            .onChange(of: store.reviewSession?.id) { _, _ in
                revealedMessageID = nil
                proxy.scrollTo("review.top", anchor: .top)
            }
            .onChange(of: store.reviewSession?.currentMessageID) { _, _ in
                revealedMessageID = nil
                proxy.scrollTo("review.top", anchor: .top)
            }
            .onChange(of: gradeCount) { _, _ in proxy.scrollTo("review.top", anchor: .top) }
            .onChange(of: revealedMessageID) { _, messageID in
                guard messageID != nil else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
                    proxy.scrollTo("review.answer", anchor: .top)
                }
            }
            .sensoryFeedback(.selection, trigger: gradeCount)
            .alert("重新开始自测？", isPresented: $confirmsRestart) {
                Button("重新开始") {
                    if store.prepareReview(restart: true) { revealedMessageID = nil }
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("将使用当前全部 \(replies.count) 条收藏，重新计算本轮进度。")
            }
        }
    }

    private func progress(_ session: ReviewSession) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("已记住").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("\(session.completed.count) / \(session.total)")
                    .monospacedDigit().contentTransition(.numericText())
            }
            .font(.footnote)
            ProgressView(value: Double(session.completed.count), total: Double(max(session.total, 1)))
                .tint(.mint).accessibilityLabel("自测进度")
                .accessibilityValue("已记住 \(session.completed.count) 条，共 \(session.total) 条")
        }
        .padding(11).modifier(WatchPanel(tint: .mint))
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: session.completed.count)
    }

    private func question(_ reply: SavedReply) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(reply.provider.title, systemImage: reply.provider.symbol)
                .font(.caption2.weight(.medium)).foregroundStyle(reply.provider.tint)
            FormattedReply(source: reply.question.isEmpty ? reply.conversationTitle : reply.question,
                           tint: reply.provider.tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11).modifier(WatchPanel(tint: reply.provider.tint))
    }

    @ViewBuilder
    private func controls(_ reply: SavedReply) -> some View {
        if revealedMessageID == reply.id {
            HStack(spacing: 7) {
                Button { grade(reply.id, remembered: false) } label: {
                    Text("再看").frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(tint: .orange))
                .accessibilityLabel("再看一次，移到本轮末尾")
                Button { grade(reply.id, remembered: true) } label: {
                    Label("记住", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: true, tint: .mint))
                .accessibilityLabel("记住了，下一题")
            }
            .font(.footnote.weight(.semibold)).disabled(!store.canReview)
        } else {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { revealedMessageID = reply.id }
            } label: {
                Label("揭晓回答", systemImage: "eye").frame(maxWidth: .infinity, minHeight: 44)
            }
            .modifier(WatchActionStyle(prominent: true, tint: .mint))
        }
    }

    private func grade(_ messageID: UUID, remembered: Bool) {
        guard revealedMessageID == messageID,
              store.gradeReview(messageID, remembered: remembered) else { return }
        revealedMessageID = nil
        gradeCount += 1
    }
}
