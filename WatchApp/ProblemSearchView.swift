import SwiftUI

struct ProblemSearchView: View {
    private struct Submission {
        let id = UUID()
        let question: String
    }

    @EnvironmentObject private var store: ChatStore
    @AppStorage("problemSearch.question") private var question = ""
    @State private var submission: Submission?
    @State private var results: [ProblemSearchResult]?
    @State private var error: String?
    let openDraft: (UUID) -> Void

    var body: some View {
        let active = submission
        let browserURL = ProblemSearchClient.browserURL(for: question)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                questionCard
                if active != nil {
                    ProgressView("正在查找作业帮网页…")
                        .font(.footnote).frame(maxWidth: .infinity).padding(.vertical, 12)
                } else {
                    resultList
                    if !store.canSearchProblems {
                        NavigationLink(value: WatchRoute.settings(.deepseek)) {
                            Label("设置 DeepSeek", systemImage: "gearshape")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .modifier(WatchActionStyle(tint: .cyan))
                    }
                    if let browserURL {
                        Link(destination: browserURL) {
                            Label("在网页搜索", systemImage: "safari")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .modifier(WatchActionStyle(tint: .cyan))
                        if !store.settings(for: .deepseek).demoMode, store.hasKey(for: .deepseek) {
                            Button(action: explain) {
                                Label("用 DeepSeek 解题", systemImage: "sparkles")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .modifier(WatchActionStyle(tint: .blue))
                            .disabled(!store.canWrite)
                        }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 5) {
            if active != nil {
                Button { submission = nil } label: {
                    Label("停止搜索", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(tint: .cyan))
                .padding(.horizontal, 10).padding(.bottom, 3)
            } else if store.canSearchProblems {
                Button(action: submit) {
                    Label("搜索作业帮网页", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(WatchActionStyle(prominent: true, tint: .cyan))
                .disabled(browserURL == nil)
                .padding(.horizontal, 10).padding(.bottom, 3)
            }
        }
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle("文字搜题")
        .onChange(of: question) { _, _ in
            results = nil
            error = nil
        }
        .task(id: active?.id) {
            if let active { await search(active) }
        }
        .onDisappear { submission = nil }
    }

    private var questionCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            TextField("输入或听写题干", text: $question)
                .accessibilityLabel("题干")
                .onSubmit(submit)
                .disabled(submission != nil)
            if store.canSearchProblems {
                Text("DeepSeek 检索公开网页，可能产生 API 费用。")
                    .font(.footnote).foregroundStyle(.secondary)
                if ProblemSearchClient.shortensQuery(question) {
                    Text("题干较长，将用前段关键词检索。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("应用内搜题使用官方 DeepSeek API。也可打开网页搜索。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(10).modifier(WatchPanel(tint: .cyan))
    }

    @ViewBuilder
    private var resultList: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(.orange)
        } else if let results {
            if results.isEmpty {
                Text("未找到作业帮公开网页。可以换一段关键词再试。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("作业帮网页").font(.footnote.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(results) { result in
                    NavigationLink {
                        ProblemSearchDetail(result: result)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(result.title).font(.callout.weight(.semibold)).lineLimit(3)
                            if !result.snippet.isEmpty {
                                Text(result.snippet).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(10).modifier(WatchPanel(tint: .cyan))
                    }
                    .buttonStyle(WatchRowStyle())
                    .accessibilityHint("查看摘要和网页链接")
                }
            }
        }
    }

    private func submit() {
        guard submission == nil, store.canSearchProblems, ProblemSearchClient.browserURL(for: question) != nil else { return }
        results = nil
        error = nil
        submission = Submission(question: question)
    }

    private func search(_ active: Submission) async {
        do {
            let found = try await store.searchProblems(active.question)
            guard !Task.isCancelled, submission?.id == active.id else { return }
            results = found
        } catch {
            guard !Task.isCancelled, submission?.id == active.id else { return }
            self.error = error.localizedDescription
        }
        submission = nil
    }

    private func explain() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let id = store.create(in: .deepseek) else { return }
        store.saveDraft("请分步骤讲解这道题，说明计算或推理依据。\n\n\(text)", for: id)
        openDraft(id)
    }
}

private struct ProblemSearchDetail: View {
    let result: ProblemSearchResult

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text(result.title).font(.headline).accessibilityAddTraits(.isHeader)
                if let host = result.url.host {
                    Text(host).font(.caption).foregroundStyle(.secondary)
                }
                Text(result.snippet.isEmpty ? "可打开网页查看原文。" : result.snippet)
                    .font(.body).lineSpacing(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 5) {
            Link(destination: result.url) {
                Label("打开原文", systemImage: "arrow.up.right")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .modifier(WatchActionStyle(prominent: true, tint: .cyan))
            .padding(.horizontal, 10).padding(.bottom, 3)
        }
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle("搜索结果")
    }
}
