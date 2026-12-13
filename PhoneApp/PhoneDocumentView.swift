import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import WatchConnectivity

@MainActor
final class PhoneDocumentTransfer: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var canSend = false
    @Published private(set) var pendingCount = 0
    @Published private(set) var isPreparing = false
    @Published private(set) var status: String?
    private var lastTransfer: UUID?
    private var receivedReceipt = false

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        refresh()
    }

    func refresh() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        canSend = session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
        pendingCount = session.outstandingFileTransfers.filter { $0.file.metadata?[ReadingDocument.transferKey] != nil }.count
    }

    func send(_ source: LocalDocument) async {
        guard !isPreparing, pendingCount < 3 else { return }
        guard canSend else { status = DocumentReadError.unavailable.localizedDescription; return }
        isPreparing = true
        status = "正在生成手表阅读版…"
        defer { isPreparing = false }
        do {
            let prepared = try await Task.detached(priority: .userInitiated) {
                let document = try DocumentImporter.prepare(source)
                return (document.id, try document.checkedData(), document.truncated)
            }.value
            refresh()
            guard canSend else { throw DocumentReadError.unavailable }
            let folder = Self.outbox
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(prepared.0.uuidString + ".json")
            try prepared.1.write(to: url, options: .atomic)
            lastTransfer = prepared.0
            receivedReceipt = false
            WCSession.default.transferFile(url, metadata: [ReadingDocument.transferKey: prepared.0.uuidString])
            refresh()
            status = prepared.2 ? "已排队发送。此文件的部分内容超出手表阅读容量。"
                                : "已排队发送。接收后可在手表文档库打开。"
        } catch {
            status = error.localizedDescription
        }
    }

    nonisolated private static var outbox: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("document-outbox", isDirectory: true)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.activate() }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard let value = fileTransfer.file.metadata?[ReadingDocument.transferKey] as? String,
              let id = UUID(uuidString: value) else { return }
        let failure = error?.localizedDescription
        let url = Self.outbox.appendingPathComponent(id.uuidString + ".json")
        try? FileManager.default.removeItem(at: url)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refresh()
            guard id == self.lastTransfer, !self.receivedReceipt else { return }
            self.status = failure.map { "发送失败：\($0)" } ?? "文件已传输，等待手表确认保存。"
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let value = userInfo[ReadingDocument.receiptKey] as? String,
              let id = UUID(uuidString: value) else { return }
        let failure = userInfo["error"] as? String
        Task { @MainActor [weak self] in
            guard let self, self.lastTransfer == nil || self.lastTransfer == id else { return }
            self.receivedReceipt = true
            self.status = failure.map { "手表未能保存：\($0)" } ?? "已保存到手表的「文档」库。"
        }
    }
}

struct PhoneDocumentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var transfer = PhoneDocumentTransfer()
    @State private var document: LocalDocument?
    @State private var importing = false
    @State private var copying = false
    @State private var previews = false
    @State private var importError: String?

    private var allowedTypes: [UTType] {
        DocumentFormat.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("文档", systemImage: "doc.text")
                        .font(.largeTitle.bold())
                    Text("从「文件」导入，在 Apple Watch 上离线阅读。")
                        .foregroundStyle(.secondary)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Button { importing = true } label: {
                            Label("选择文件", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(copying || transfer.isPreparing)
                        if copying { ProgressView("正在读取文件…") }
                        if let document {
                            Label(document.title, systemImage: document.format.symbol)
                                .font(.headline).lineLimit(2)
                            Button { previews = true } label: {
                                Label("在 iPhone 预览", systemImage: "eye")
                            }
                            if document.format.supportsWatch {
                                Button {
                                    importError = nil
                                    Task { await transfer.send(document) }
                                } label: {
                                    Label("发送到 Apple Watch", systemImage: "applewatch")
                                }
                                .disabled(!transfer.canSend || transfer.isPreparing || copying || transfer.pendingCount >= 3)
                            } else {
                                Text("旧版 Office 文件可在 iPhone 预览。导出为 PDF 后可传到手表。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("手表支持 PDF、DOCX、XLSX、PPTX。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if transfer.pendingCount > 0 {
                            Label("\(transfer.pendingCount) 个文件待传输", systemImage: "arrow.triangle.2.circlepath")
                                .font(.footnote)
                        }
                        if let status = importError ?? transfer.status {
                            Text(status).font(.footnote).foregroundStyle(.secondary)
                        } else if !transfer.canSend {
                            Text("发送前，请在配对手表上安装并打开 Lunar Client。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("文件由 iPhone 在本机处理，经配对连接发送。要在手表保留 Office 版式，可以先导出 PDF。")
                    .font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("在手表上使用 AI") {
                    Text("打开手表上的 Lunar Client，选择模型分组后新建对话。各组的接口和密钥在手表端设置。")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
        }
        .navigationTitle("Lunar Client")
        .navigationBarTitleDisplayMode(.inline)
        .task { transfer.activate() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { transfer.refresh() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: allowedTypes) { result in
            switch result {
            case .success(let url):
                copying = true
                importError = nil
                Task {
                    defer { copying = false }
                    do {
                        let next = try await Task.detached(priority: .userInitiated) {
                            try DocumentImporter.copyForPreview(url)
                        }.value
                        if let document {
                            try? FileManager.default.removeItem(at: document.url.deletingLastPathComponent())
                        }
                        document = next
                    } catch {
                        importError = error.localizedDescription
                    }
                }
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $previews) {
            if let document {
                NavigationStack {
                    SystemDocumentPreview(url: document.url)
                        .navigationTitle(document.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { previews = false } } }
                }
            }
        }
    }
}

private struct SystemDocumentPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> PreviewSource { PreviewSource(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) { }

    final class PreviewSource: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}
