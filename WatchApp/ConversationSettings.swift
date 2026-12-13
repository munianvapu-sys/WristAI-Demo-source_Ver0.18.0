import SwiftUI

struct ConversationPreferencesView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let conversationID: UUID
    let onSaved: () -> Void
    @State private var draft = ReplyPreferences()
    @State private var loaded = false
    @State private var editsInstruction = false

    private var conversation: Conversation? { store.conversation(conversationID) }
    private var provider: ModelProvider { conversation?.provider ?? .deepseek }
    private var canSave: Bool {
        store.canWrite && conversation != nil && !store.isGenerating(conversationID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("回答方式", selection: $draft.style) {
                        ForEach(ReplyStyle.allCases) { style in
                            Label(style.title, systemImage: style.symbol).tag(style)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Text(draft.style.summary)
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).modifier(WatchPanel(tint: provider.tint))
                Button { editsInstruction = true } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("自定义要求", systemImage: "text.bubble")
                                .font(.callout.weight(.semibold))
                            Spacer(minLength: 3)
                            Image(systemName: "pencil").font(.footnote).foregroundStyle(provider.tint)
                                .accessibilityHidden(true)
                        }
                        Text(draft.instruction.isEmpty ? "例如默认使用中文，公式注明单位" : draft.instruction)
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(12).modifier(WatchPanel(tint: provider.tint))
                }
                .buttonStyle(WatchRowStyle())
                Text("保存后用于本对话的下一次真实请求。自定义要求会随问题发送到当前 API。")
                    .font(.footnote).foregroundStyle(.secondary)
                if store.isGenerating(conversationID) {
                    Text("回复完成或停止后可保存偏好。")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if let error = store.storageError {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                Button("恢复默认") { draft = ReplyPreferences() }
                    .modifier(WatchActionStyle(tint: provider.tint))
                    .disabled(draft.isDefault)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: draft.style)
        }
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 6) {
            Button {
                if store.saveReplyPreferences(draft, for: conversationID) { onSaved() }
            } label: {
                Label("保存偏好", systemImage: "checkmark")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .modifier(WatchActionStyle(prominent: true, tint: provider.tint))
            .disabled(!canSave)
            .padding(.horizontal, 10).padding(.bottom, 3)
        }
        .modifier(WatchScreen(tint: provider.tint))
        .navigationTitle("回答偏好")
        .onAppear {
            if !loaded {
                draft = conversation?.replyPreferences ?? ReplyPreferences()
                loaded = true
            }
        }
        .sheet(isPresented: $editsInstruction) {
            TextEntrySheet(title: "自定义要求", placeholder: "输入对 AI 的要求", confirmTitle: "完成",
                           text: $draft.instruction, allowEmpty: true, confirm: { true },
                           tint: provider.tint, cancelTitle: "返回设置")
        }
    }
}
