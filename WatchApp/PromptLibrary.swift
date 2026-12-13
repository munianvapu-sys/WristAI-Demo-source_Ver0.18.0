import SwiftUI

private struct PromptEditorSelection: Identifiable {
    let id = UUID()
    let prompt: SavedPrompt?
}

struct PromptLibraryView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var selection: PromptEditorSelection?

    var body: some View {
        let prompts = store.prompts(matching: query)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if let error = store.promptStorageError {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                if prompts.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: query.isEmpty ? "text.badge.plus" : "magnifyingglass")
                            .font(.title2).foregroundStyle(.cyan).accessibilityHidden(true)
                        Text(query.isEmpty ? "保存常用的提问方式" : "没有找到相关短语")
                            .font(.callout.weight(.semibold))
                        if query.isEmpty {
                            Text("在聊天输入页的「提问模板」中选用。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                ForEach(prompts) { prompt in
                    Button { selection = PromptEditorSelection(prompt: prompt) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(prompt.title).font(.callout.weight(.semibold))
                                Spacer(minLength: 0)
                                Image(systemName: "pencil").font(.caption2)
                                    .foregroundStyle(.cyan).accessibilityHidden(true)
                            }
                            Text(prompt.text).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(11).modifier(WatchPanel(tint: .cyan))
                    }
                    .buttonStyle(WatchRowStyle())
                    .accessibilityHint("编辑或删除这条快捷短语")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: prompts)
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            Button { selection = PromptEditorSelection(prompt: nil) } label: {
                Label("新建短语", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
            }
            .modifier(WatchActionStyle(prominent: true, tint: .cyan))
            .disabled(!store.canWritePrompts)
            .padding(.horizontal, 10).padding(.bottom, 3)
        }
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle("快捷短语")
        .searchable(text: $query, prompt: "搜索名称或内容")
        .sheet(item: $selection) { selected in
            NavigationStack { PromptEditorView(prompt: selected.prompt) }
        }
    }
}

struct PromptEditorView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    let prompt: SavedPrompt?
    @State private var title: String
    @State private var text: String
    @State private var confirmsDelete = false

    init(prompt: SavedPrompt?, initialText: String = "") {
        self.prompt = prompt
        let firstLine = initialText.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first ?? ""
        let suggestion = String(firstLine.prefix(18))
        _title = State(initialValue: prompt?.title ?? suggestion)
        _text = State(initialValue: prompt?.text ?? initialText)
    }

    private var canSave: Bool {
        store.canWritePrompts && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("名称").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    TextField("例如：英语句子分析", text: $title)
                        .accessibilityLabel("短语名称")
                    Divider()
                    Text("内容").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    TextField("听写或输入常用提示词", text: $text)
                        .accessibilityLabel("短语内容")
                }
                .padding(10).modifier(WatchPanel(tint: .cyan))
                if let error = store.promptStorageError {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                if prompt != nil {
                    Button("删除短语", role: .destructive) { confirmsDelete = true }
                        .buttonStyle(.bordered).disabled(!store.canWritePrompts)
                        .frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            Button {
                if store.savePrompt(id: prompt?.id, title: title, text: text) { dismiss() }
            } label: {
                Text("保存短语").frame(maxWidth: .infinity, minHeight: 44)
            }
            .modifier(WatchActionStyle(prominent: true, tint: .cyan)).disabled(!canSave)
            .padding(.horizontal, 10).padding(.bottom, 3)
        }
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle(prompt == nil ? "新建短语" : "编辑短语")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        }
        .alert("删除这条快捷短语？", isPresented: $confirmsDelete) {
            Button("删除", role: .destructive) {
                if let prompt, store.deletePrompt(prompt.id) { dismiss() }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text(prompt?.title ?? "")
        }
    }
}

struct ChatPromptsSheet: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    let templates: [ChatPrompt]
    let tint: Color
    let draft: String
    let select: (String) -> Void
    @State private var query = ""
    @State private var savesDraft = false

    var body: some View {
        let personal = store.prompts(matching: query)
        let builtins = templates.filter { $0.matches(query) }
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    Text("选择后追加到草稿，可编辑再发送。")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 3)
                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { savesDraft = true } label: {
                            Label("保存当前草稿", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .modifier(WatchActionStyle(tint: tint)).disabled(!store.canWritePrompts)
                    }
                    if let error = store.promptStorageError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                    if !personal.isEmpty {
                        Text("个人短语").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 5)
                        ForEach(personal) { prompt in
                            choice(title: prompt.title, text: prompt.text, symbol: "text.quote")
                        }
                    }
                    if !builtins.isEmpty {
                        Text("内置模板").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 5)
                        ForEach(builtins) { template in
                            choice(title: template.title, text: template.prompt, symbol: template.symbol)
                        }
                    }
                    if personal.isEmpty && builtins.isEmpty {
                        Label("没有找到相关短语", systemImage: "magnifyingglass")
                            .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .modifier(WatchScreen(tint: tint))
            .navigationTitle("提问模板")
            .searchable(text: $query, prompt: "搜索模板与短语")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { PromptLibraryView() } label: {
                        Image(systemName: "slider.horizontal.3").accessibilityLabel("管理个人快捷短语")
                    }
                }
            }
            .sheet(isPresented: $savesDraft) {
                NavigationStack { PromptEditorView(prompt: nil, initialText: draft) }
            }
        }
    }

    private func choice(title: String, text: String, symbol: String) -> some View {
        Button {
            select(text)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: symbol).font(.callout.weight(.semibold)).foregroundStyle(tint)
                Text(text).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(11).modifier(WatchPanel(tint: tint))
        }
        .buttonStyle(WatchRowStyle())
    }
}
