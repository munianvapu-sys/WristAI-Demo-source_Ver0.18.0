import ImageIO
import SwiftUI
import WatchConnectivity

@MainActor
final class WatchDocumentLibrary: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var documents: [ReadingDocumentSummary] = []
    @Published private(set) var completionError: String?
    nonisolated let repository: ReadingDocumentRepository
    private nonisolated let writeLock = NSLock()

    override init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        repository = ReadingDocumentRepository(directory: directory.appendingPathComponent("documents", isDirectory: true))
        super.init()
        refresh()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func delete(_ id: UUID) -> Bool {
        do {
            try writeLock.withLock { try repository.delete(id) }
            UserDefaults.standard.removeObject(forKey: Self.positionKey(id))
            completionError = nil
            refresh()
            return true
        } catch {
            completionError = "无法移除文件，请重试。"
            return false
        }
    }

    nonisolated static func positionKey(_ id: UUID) -> String { "documents.position.\(id.uuidString)" }

    private func refresh() {
        do { documents = try repository.list() }
        catch { completionError = "无法读取文档库，请稍后重新打开应用。" }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) { }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let value = file.metadata?[ReadingDocument.transferKey] as? String,
              let id = UUID(uuidString: value) else { return }
        let failure: String?
        do {
            let size = try file.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ReadingDocument.maximumTransferBytes else { throw DocumentReadError.tooLarge }
            // The source URL is valid only until the delegate returns.
            let data = try Data(contentsOf: file.fileURL)
            try writeLock.withLock { try repository.save(data, expectedID: id) }
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        if session.activationState == .activated {
            var receipt = [ReadingDocument.receiptKey: id.uuidString]
            receipt["error"] = failure
            session.transferUserInfo(receipt)
        }
        Task { @MainActor [weak self] in
            self?.completionError = failure
            self?.refresh()
        }
    }
}

struct WatchDocumentsView: View {
    @EnvironmentObject private var library: WatchDocumentLibrary
    @State private var query = ""

    var body: some View {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = library.documents.filter { document in
            terms.allSatisfy { document.title.localizedStandardContains($0) || document.format.rawValue.localizedStandardContains($0) }
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let error = library.completionError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if matches.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: terms.isEmpty ? "doc.text" : "magnifyingglass")
                            .font(.title2).foregroundStyle(.cyan).accessibilityHidden(true)
                        Text(terms.isEmpty ? "还没有文档" : "没有找到相关文档").font(.headline)
                        if terms.isEmpty {
                            Text("在配对 iPhone 的 Lunar Client 中选择文件并发送。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                }
                ForEach(matches) { document in
                    NavigationLink(value: WatchRoute.document(document.id)) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(document.format.rawValue.uppercased(), systemImage: document.format.symbol)
                                .font(.caption.weight(.semibold)).foregroundStyle(.cyan)
                            Text(document.title).font(.callout.weight(.semibold)).lineLimit(2)
                            Text(document.truncated ? "\(document.sectionCount) 节 · 部分内容" : "\(document.sectionCount) 节")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(10).modifier(WatchPanel(tint: .cyan))
                    }
                    .buttonStyle(WatchRowStyle())
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle("文档")
        .searchable(text: $query, prompt: "搜索文档")
    }
}

struct WatchDocumentReader: View {
    @EnvironmentObject private var library: WatchDocumentLibrary
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var document: ReadingDocument?
    @State private var failed = false
    @State private var confirmsRemoval = false

    var body: some View {
        Group {
            if let document {
                DocumentSectionsView(document: document)
            } else if failed {
                VStack(spacing: 9) {
                    Label("无法打开文档", systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    Button("移除文档", role: .destructive) { confirmsRemoval = true }
                        .buttonStyle(.bordered)
                }
                .padding(10)
            } else {
                ProgressView("正在打开…")
            }
        }
        .modifier(WatchScreen(tint: .cyan))
        .alert("移除手表上的文档？", isPresented: $confirmsRemoval) {
            Button("移除", role: .destructive) { if library.delete(id) { dismiss() } }
            Button("取消", role: .cancel) { }
        }
        .task(id: id) {
            let repository = library.repository
            let loaded = await Task.detached(priority: .utility) { try? repository.load(id) }.value
            guard !Task.isCancelled else { return }
            document = loaded
            failed = loaded == nil
        }
    }
}

private struct DocumentSectionsView: View {
    @EnvironmentObject private var library: WatchDocumentLibrary
    @Environment(\.dismiss) private var dismiss
    let document: ReadingDocument
    @State private var index: Int
    @State private var showsContents = false
    @State private var showsZoom = false
    @State private var readsText = false
    @State private var confirmsRemoval = false

    init(document: ReadingDocument) {
        self.document = document
        let saved = UserDefaults.standard.integer(forKey: WatchDocumentLibrary.positionKey(document.id))
        _index = State(initialValue: min(max(0, saved), document.sections.count - 1))
    }

    private var section: ReadingDocument.Section { document.sections[index] }
    private var hasText: Bool { !section.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let error = library.completionError {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
                Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                if document.truncated, index == 0 {
                    Label("此预览只含部分内容", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let image = section.image {
                    if !(readsText && hasText) {
                        Button { showsZoom = true } label: {
                            DocumentPageImage(data: image, title: section.title)
                        }
                        .buttonStyle(WatchRowStyle())
                        .accessibilityLabel("放大\(section.title)")
                    }
                    if hasText {
                        Button(readsText ? "查看页面" : "阅读文字") { readsText.toggle() }
                            .modifier(WatchActionStyle(tint: .cyan))
                    }
                }
                if section.image == nil || (readsText && hasText) {
                    Text(section.text)
                        .font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .id(index)
        .modifier(WatchScrollEdge())
        .safeAreaInset(edge: .bottom, spacing: 5) {
            if document.sections.count > 1 {
                HStack(spacing: 3) {
                    pageButton(-1, title: "上一节", symbol: "chevron.left")
                    Text("\(index + 1) / \(document.sections.count)")
                        .font(.caption.monospacedDigit()).frame(maxWidth: .infinity)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .accessibilityLabel("第 \(index + 1) 节，共 \(document.sections.count) 节")
                    pageButton(1, title: "下一节", symbol: "chevron.right")
                }
                .padding(.horizontal, 8).padding(.bottom, 3)
            }
        }
        .navigationTitle(document.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsContents = true } label: {
                    Image(systemName: "list.bullet").accessibilityLabel("文档目录")
                }
            }
        }
        .onChange(of: index) { _, page in
            UserDefaults.standard.set(page, forKey: WatchDocumentLibrary.positionKey(document.id))
        }
        .sheet(isPresented: $showsContents) {
            NavigationStack {
                List {
                    ForEach(document.sections.indices, id: \.self) { page in
                        Button {
                            index = page
                            showsContents = false
                        } label: {
                            Label(document.sections[page].title, systemImage: page == index ? "checkmark.circle.fill" : "doc")
                        }
                    }
                    Button(role: .destructive) { confirmsRemoval = true } label: {
                        Label("移除文档", systemImage: "trash")
                    }
                }
                .alert("移除手表上的文档？", isPresented: $confirmsRemoval) {
                    Button("移除", role: .destructive) {
                        if library.delete(document.id) { showsContents = false }
                    }
                    Button("取消", role: .cancel) { }
                } message: {
                    Text(document.title)
                }
                .navigationTitle("文档目录")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showsContents = false } } }
            }
        }
        .sheet(isPresented: $showsZoom) {
            if let data = section.image {
                NavigationStack { DocumentPageZoom(data: data, title: section.title) }
            }
        }
        .onChange(of: showsContents) { _, isPresented in
            if !isPresented, !library.documents.contains(where: { $0.id == document.id }) { dismiss() }
        }
    }

    private func pageButton(_ offset: Int, title: String, symbol: String) -> some View {
        Button {
            let target = index + offset
            if document.sections.indices.contains(target) { index = target }
        } label: {
            Image(systemName: symbol).frame(width: 44, height: 44)
        }
        .modifier(WatchActionStyle(tint: .cyan))
        .accessibilityLabel(title)
        .disabled(!document.sections.indices.contains(index + offset))
    }
}

private struct DocumentPageImage: View {
    let data: Data
    let title: String
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(image, scale: 1, label: Text(title)).resizable().scaledToFit()
            } else if failed {
                Text("页面图像无法读取").font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView().frame(minHeight: 80)
            }
        }
        .task {
            let loaded = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 1_000]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}

private struct DocumentPageZoom: View {
    let data: Data
    let title: String
    @State private var zoom = 1.0

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                DocumentPageImage(data: data, title: title)
                    .frame(width: max(1, geometry.size.width) * CGFloat(zoom))
                    .frame(minHeight: geometry.size.height)
            }
        }
        .focusable()
        .digitalCrownRotation($zoom, from: 1, through: 3, by: 0.25, sensitivity: .low,
                              isContinuous: false, isHapticFeedbackEnabled: true)
        .safeAreaInset(edge: .bottom) {
            Slider(value: $zoom, in: 1...3, step: 0.25)
                .tint(.cyan).accessibilityLabel("页面缩放").padding(.horizontal, 10)
        }
        .modifier(WatchScreen(tint: .cyan))
        .navigationTitle(title)
    }
}
