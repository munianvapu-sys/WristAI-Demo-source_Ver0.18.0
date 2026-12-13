import SwiftUI
import WatchKit

private extension MediaKind {
    var tint: Color { self == .image ? .mint : .purple }
}

private extension MediaRecord.Phase {
    var symbol: String {
        switch self {
        case .submitting: "arrow.up.circle"
        case .queued: "clock"
        case .rendering: "sparkles"
        case .downloading: "arrow.down.circle"
        case .ready: "checkmark.circle"
        case .failed: "exclamationmark.circle"
        case .interrupted, .paused: "pause.circle"
        }
    }
}

struct MediaLibraryView: View {
    @EnvironmentObject private var media: MediaStore
    @EnvironmentObject private var chat: ChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var filter = MediaFilter.all
    @State private var showsFilters = false

    var body: some View {
        let visible = media.records(matching: query, filter: filter)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(MediaKind.allCases) { kind in
                    NavigationLink { MediaComposer(kind: kind) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: kind.symbol)
                                .font(.title3).foregroundStyle(kind.tint)
                                .frame(width: 34, height: 34)
                                .background(kind.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.title).font(.callout.weight(.semibold))
                                if !media.draft(for: kind).prompt.isEmpty {
                                    Text("继续草稿").font(.caption2).foregroundStyle(kind.tint)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 54).padding(.horizontal, 10)
                        .modifier(WatchPanel(tint: kind.tint))
                    }
                    .buttonStyle(WatchRowStyle())
                }
                if media.records.isEmpty {
                    Text("生成的作品与任务进度会保存在这里。")
                        .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 12)
                } else {
                    Text(filter == .all ? "创作记录" : filter.title)
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.top, 8).accessibilityAddTraits(.isHeader)
                }
                if !media.records.isEmpty, visible.isEmpty {
                    Label("没有找到作品", systemImage: "magnifyingglass")
                        .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 16)
                }
                ForEach(visible) { record in
                    NavigationLink { MediaDetailView(recordID: record.id) } label: {
                        recordRow(record)
                    }
                    .buttonStyle(WatchRowStyle())
                }
                if let error = media.storageError {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                if media.hasUnsavedProgress {
                    Button("重试保存进度") {
                        if media.retrySaveProgress(), let connection = try? chat.mediaConnection() {
                            media.resumePending(connection: connection)
                        }
                    }
                    .modifier(WatchActionStyle())
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: visible.map(\.id))
        }
        .modifier(WatchScreen(tint: .mint))
        .modifier(WatchScrollEdge())
        .navigationTitle("创作")
        .searchable(text: $query, prompt: "搜索描述或模型")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsFilters = true } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .accessibilityLabel("筛选作品与 API 设置")
                }
            }
        }
        .task {
            if let connection = try? chat.mediaConnection() { media.resumePending(connection: connection) }
        }
        .sheet(isPresented: $showsFilters) { MediaFiltersSheet(selection: $filter) }
    }

    private func recordRow(_ record: MediaRecord) -> some View {
        HStack(alignment: .center, spacing: 9) {
            if record.kind == .image, record.phase == .ready {
                MediaThumbnail(url: media.assetURL(record), description: record.prompt, maximumPixel: 120)
                    .frame(width: 42, height: 52).clipped()
                    .background(.black, in: RoundedRectangle(cornerRadius: 10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: record.kind == .image ? "photo" : "film")
                    .font(.title3).foregroundStyle(record.kind.tint)
                    .frame(width: 42, height: 52)
                    .background(record.kind.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(record.prompt).font(.callout.weight(.medium)).lineLimit(2)
                Label(record.phase.title, systemImage: record.phase.symbol)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 4) {
                    if record.isFavorite {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("已收藏")
                    }
                    Text(record.createdAt, format: .dateTime.month().day())
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(9).modifier(WatchPanel(tint: record.kind.tint))
        .accessibilityElement(children: .combine)
    }
}

private struct MediaFiltersSheet: View {
    @Binding var selection: MediaFilter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(MediaFilter.allCases) { value in
                        Button {
                            selection = value
                            dismiss()
                        } label: {
                            HStack {
                                Text(value.title)
                                Spacer(minLength: 4)
                                if selection == value { Image(systemName: "checkmark").foregroundStyle(.mint) }
                            }
                            .frame(minHeight: 44).padding(.horizontal, 11).modifier(WatchPanel())
                        }
                        .buttonStyle(WatchRowStyle())
                        .accessibilityValue(selection == value ? "已选择" : "")
                    }
                    NavigationLink { ConnectionSettingsView(provider: .chatgpt) } label: {
                        Label("ChatGPT API 设置", systemImage: "gearshape")
                    }
                    .modifier(WatchActionStyle())
                }
                .padding(10)
            }
            .navigationTitle("显示作品")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}

private struct MediaComposer: View {
    @EnvironmentObject private var media: MediaStore
    @EnvironmentObject private var chat: ChatStore
    let kind: MediaKind
    var initialPrompt = ""
    @State private var draft = MediaOptions()
    @State private var prompt = ""
    @State private var loaded = false
    @State private var editsPrompt = false
    @State private var confirmsGeneration = false
    @State private var showsResult = false
    @State private var recordID: UUID?
    @State private var error: String?
    @State private var showsParameters = false
    @State private var showsTemplates = false
    @Environment(\.scenePhase) private var scenePhase

    private var officialVideo: Bool {
        kind == .video && (try? chat.settings(for: .chatgpt).resourceEndpoint().host?.lowercased()) == "api.openai.com"
    }
    private var connected: Bool {
        !chat.settings(for: .chatgpt).demoMode && chat.hasKey(for: .chatgpt)
    }
    private var canGenerate: Bool {
        let model = kind == .image ? draft.imageModel : draft.videoModel
        return !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && prompt.count <= 32_000 &&
            !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            connected && !officialVideo && media.canWrite && !media.isBusy
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Button { editsPrompt = true } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("画面描述", systemImage: "square.and.pencil")
                            .font(.footnote).foregroundStyle(kind.tint)
                        Text(prompt.isEmpty ? "描述你想创作的画面…" : prompt)
                            .font(.body).lineLimit(8)
                            .foregroundStyle(prompt.isEmpty ? Color.secondary : .primary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .padding(12).modifier(WatchPanel(tint: kind.tint))
                }
                .buttonStyle(WatchRowStyle())
                Button { showsTemplates = true } label: {
                    Label("灵感模板", systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .modifier(WatchActionStyle(tint: kind.tint))
                WatchDisclosure(isExpanded: $showsParameters) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("模型 ID").font(.footnote).foregroundStyle(.secondary)
                        if kind == .image {
                            TextField("chatgpt-image-latest", text: $draft.imageModel)
                            Picker("画面比例", selection: $draft.imageSize) {
                                Text("正方形 · 1:1").tag("1024x1024")
                                Text("竖图 · 2:3").tag("1024x1536")
                                Text("横图 · 3:2").tag("1536x1024")
                            }
                            .pickerStyle(.navigationLink)
                            Picker("质量", selection: $draft.imageQuality) {
                                Text("自动").tag("auto")
                                Text("低").tag("low")
                                Text("中").tag("medium")
                                Text("高").tag("high")
                            }
                            .pickerStyle(.navigationLink)
                        } else {
                            TextField("填写服务商的视频模型 ID", text: $draft.videoModel)
                            Picker("画面方向", selection: $draft.videoSize) {
                                Text("竖屏 · 720 × 1280").tag("720x1280")
                                Text("横屏 · 1280 × 720").tag("1280x720")
                            }
                            .pickerStyle(.navigationLink)
                            Picker("时长", selection: $draft.videoSeconds) {
                                Text("4 秒").tag("4")
                                Text("8 秒").tag("8")
                                Text("12 秒").tag("12")
                            }
                            .pickerStyle(.navigationLink)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("生成参数").font(.callout.weight(.medium))
                        Text(kind == .image ? draft.imageSize : "\(draft.videoSize) · \(draft.videoSeconds) 秒")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .tint(kind.tint)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(10).modifier(WatchPanel())
                if kind == .video {
                    Text("Sora API 已停用。请使用支持 /videos 协议的自定义接口，模型与参数以服务商支持为准。")
                        .font(.footnote).foregroundStyle(officialVideo ? Color.orange : .secondary)
                }
                if !connected || officialVideo {
                    NavigationLink(value: WatchRoute.settings(.chatgpt)) {
                        Label("配置 ChatGPT API", systemImage: "key")
                    }
                    .modifier(WatchActionStyle())
                }
                Text("使用 ChatGPT 分组的地址与密钥，模型单独设置。生成按服务商规则计费。")
                    .font(.footnote).foregroundStyle(.secondary)
                if media.isBusy {
                    Text("已有创作任务在处理，可返回创作记录查看进度。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                if let error = media.storageError {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
        }
        .safeAreaInset(edge: .bottom, spacing: 6) {
            Button { confirmsGeneration = true } label: {
                Label(kind.title, systemImage: "sparkles")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .modifier(WatchActionStyle(prominent: true, tint: kind.tint))
            .disabled(!canGenerate)
            .padding(.horizontal, 10).padding(.bottom, 3)
        }
        .modifier(WatchScreen(tint: kind.tint))
        .modifier(WatchScrollEdge())
        .navigationTitle(kind.title)
        .onAppear {
            if !loaded {
                let saved = media.draft(for: kind)
                draft = saved.options
                prompt = initialPrompt.isEmpty ? saved.prompt : initialPrompt
                showsParameters = kind == .video && draft.videoModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                loaded = true
                persistDraft()
            }
        }
        .onChange(of: prompt) { _, _ in persistDraft() }
        .onChange(of: draft) { _, _ in persistDraft() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { persistDraft() }
        }
        .sheet(isPresented: $editsPrompt) {
            TextEntrySheet(title: "画面描述", placeholder: "输入或听写画面内容", confirmTitle: "完成",
                           text: $prompt, confirm: { prompt.count <= 32_000 },
                           tint: kind.tint,
                           error: { prompt.count > 32_000 ? "描述最多 32,000 字。" : nil },
                           cancelTitle: "稍后继续")
        }
        .sheet(isPresented: $showsTemplates) {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(MediaPromptTemplate.templates(for: kind)) { template in
                            Button {
                                prompt = template.prompt
                                showsTemplates = false
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(template.title).font(.callout.weight(.semibold))
                                    Text(template.prompt).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(11).modifier(WatchPanel(tint: kind.tint))
                            }
                            .buttonStyle(WatchRowStyle())
                        }
                    }
                    .padding(10)
                }
                .navigationTitle("灵感模板")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showsTemplates = false }
                    }
                }
            }
        }
        .confirmationDialog("开始生成？", isPresented: $confirmsGeneration, titleVisibility: .visible) {
            Button(kind.title) { generate() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将向已配置的 ChatGPT API 提交一次生成请求，可能产生费用。")
        }
        .navigationDestination(isPresented: $showsResult) {
            if let recordID { MediaDetailView(recordID: recordID) }
        }
    }

    private func generate() {
        error = nil
        do {
            let connection = try chat.mediaConnection()
            guard media.saveOptions(draft, for: kind) else { return }
            recordID = try media.create(kind: kind, prompt: prompt, connection: connection)
            prompt = ""
            persistDraft()
            showsResult = true
        } catch { self.error = error.localizedDescription }
    }

    private func persistDraft() {
        guard loaded else { return }
        _ = media.saveDraft(MediaDraft(prompt: prompt, options: draft), for: kind)
    }
}

private struct MediaDetailView: View {
    @EnvironmentObject private var media: MediaStore
    @EnvironmentObject private var chat: ChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let recordID: UUID
    @State private var showsImage = false
    @State private var confirmsDelete = false
    @State private var error: String?
    @State private var showsMetadata = false
    @State private var showsJobID = false

    var body: some View {
        ScrollView {
            if let record = media.record(recordID) {
                VStack(alignment: .leading, spacing: 10) {
                    if record.phase == .ready {
                        if record.kind == .image {
                            Button { showsImage = true } label: {
                                MediaThumbnail(url: media.assetURL(record), description: record.prompt)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(WatchRowStyle())
                            .accessibilityHint("轻点放大图片")
                        } else {
                            Button { play(record) } label: {
                                Label("播放视频", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .modifier(WatchActionStyle(prominent: true, tint: record.kind.tint))
                        }
                    }
                    statusPanel(record)
                    Text(record.prompt).font(.body)
                    WatchDisclosure(isExpanded: $showsMetadata) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(record.model).font(.footnote.monospaced())
                            Text(record.kind == .image ? record.size : "\(record.size) · \(record.seconds ?? "4") 秒")
                                .font(.footnote).foregroundStyle(.secondary)
                            Text(record.createdAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    } label: { Text("生成参数") }
                    .font(.footnote).tint(record.kind.tint)
                    if let message = record.error {
                        Text(message).font(.footnote).foregroundStyle(.orange)
                    }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                    if let message = media.storageError {
                        Text(message).font(.footnote).foregroundStyle(.orange)
                    }
                    if media.hasUnsavedProgress {
                        Button("重试保存进度") {
                            if media.retrySaveProgress(), let connection = try? chat.mediaConnection() {
                                media.resumePending(connection: connection)
                            }
                        }
                        .modifier(WatchActionStyle())
                    }
                    if media.canRetrieve(record), !media.isWorking(recordID) {
                        Button {
                            do { media.resume(recordID, connection: try chat.mediaConnection()) }
                            catch { self.error = error.localizedDescription }
                        } label: {
                            Label(record.phase == .downloading ? "重新保存结果" : "刷新进度", systemImage: "arrow.clockwise")
                        }
                        .modifier(WatchActionStyle(prominent: true, tint: record.kind.tint))
                        .disabled(!media.canWrite)
                    }
                    if let jobID = record.jobID {
                        WatchDisclosure(isExpanded: $showsJobID) {
                            Text(jobID).font(.caption2.monospaced())
                        } label: { Text("任务 ID") }
                        .font(.footnote).foregroundStyle(.secondary)
                    }
                    if media.isWorking(recordID) {
                        Text("手表休眠可能暂停传输，重新打开应用可继续查询已保存的视频任务。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    NavigationLink {
                        MediaComposer(kind: record.kind, initialPrompt: record.prompt)
                    } label: {
                        Label("用此描述创作", systemImage: "square.and.pencil")
                    }
                    .modifier(WatchActionStyle())
                    .disabled(media.isBusy || !media.canWrite)
                    Button("删除本地记录", role: .destructive) { confirmsDelete = true }
                        .buttonStyle(.bordered).disabled(media.isWorking(recordID) || !media.canWrite)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .sheet(isPresented: $showsImage) {
                    MediaImageDetail(url: media.assetURL(record), prompt: record.prompt)
                }
            }
        }
        .modifier(WatchScreen(tint: media.record(recordID)?.kind.tint))
        .modifier(WatchScrollEdge())
        .navigationTitle("创作详情")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let record = media.record(recordID) {
                    Button { _ = media.toggleFavorite(recordID) } label: {
                        Image(systemName: record.isFavorite ? "star.fill" : "star")
                            .foregroundStyle(record.isFavorite ? Color.yellow : .primary)
                            .accessibilityLabel(record.isFavorite ? "取消收藏" : "收藏作品")
                    }
                    .disabled(!media.canWrite)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: media.record(recordID)?.isFavorite)
        .sensoryFeedback(.success, trigger: media.record(recordID)?.phase == .ready)
        .confirmationDialog("删除这条记录和本地文件？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if media.delete(recordID) { dismiss() }
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("已提交的服务端任务可能继续生成并计费。")
        }
    }

    private func statusPanel(_ record: MediaRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: record.phase.symbol)
                    .font(.title3).foregroundStyle(record.kind.tint).accessibilityHidden(true)
                Text(record.phase.title).font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if media.isWorking(recordID) {
                    ProgressView().controlSize(.mini).accessibilityLabel("创作任务处理中")
                }
            }
            if let progress = record.progress, record.phase != .ready {
                ProgressView(value: Double(progress), total: 100).tint(record.kind.tint)
                Text("\(progress)%").font(.caption2).monospacedDigit()
                    .contentTransition(.numericText()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(11).modifier(WatchPanel(tint: record.kind.tint))
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: record.progress)
    }

    private func play(_ record: MediaRecord) {
        guard let controller = WKApplication.shared().visibleInterfaceController ?? WKApplication.shared().rootInterfaceController else {
            error = "播放器暂时无法打开，请返回后重试。"
            return
        }
        controller.presentMediaPlayerController(with: media.assetURL(record),
            options: [WKMediaPlayerControllerOptionsAutoplayKey: true]) { _, _, failure in
            if let failure {
                Task { @MainActor in error = "播放失败，\(failure.localizedDescription)" }
            }
        }
    }
}

private struct MediaThumbnail: View {
    let url: URL
    let description: String
    var maximumPixel = 360
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(image, scale: 1, label: Text(description))
                    .resizable().scaledToFit()
            } else if failed {
                Label("图片读取失败", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange).padding()
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .task(id: url) {
            let sourceURL = url
            let pixelLimit = maximumPixel
            let result = await Task.detached(priority: .utility) {
                MediaImage.thumbnail(at: sourceURL, maximumPixel: pixelLimit)
            }.value
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
        .onDisappear {
            image = nil
            failed = false
        }
    }
}

private struct MediaImageDetail: View {
    let url: URL
    let prompt: String
    @State private var zoom = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    MediaThumbnail(url: url, description: prompt, maximumPixel: 720)
                        .frame(width: max(1, geometry.size.width) * CGFloat(zoom))
                        .frame(minHeight: geometry.size.height)
                }
            }
            .focusable()
            .digitalCrownRotation($zoom, from: 1, through: 3, by: 0.25, sensitivity: .low,
                                  isContinuous: false, isHapticFeedbackEnabled: true)
            .accessibilityHint("旋转数码表冠缩放，拖动画面查看细节")
            .safeAreaInset(edge: .bottom) {
                Slider(value: $zoom, in: 1...3, step: 0.25)
                    .tint(.mint).accessibilityLabel("图片缩放")
                    .accessibilityValue("\(Int(zoom * 100))%")
                    .padding(.horizontal, 12)
            }
            .modifier(WatchScreen())
            .navigationTitle("查看图片")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { zoom = 1 }
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .accessibilityLabel("还原图片缩放")
                    }
                    .disabled(zoom == 1)
                }
            }
        }
    }
}
