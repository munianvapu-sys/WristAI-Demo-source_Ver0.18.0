import Combine
import Foundation
import CoreGraphics
import ImageIO

@MainActor
final class MediaStore: ObservableObject {
    @Published private(set) var records: [MediaRecord] = []
    @Published private(set) var options = MediaOptions()
    @Published private(set) var storageError: String?
    @Published private(set) var canWrite = true
    @Published private(set) var hasUnsavedProgress = false
    @Published private var drafts: [MediaKind: MediaDraft] = [:]
    private let repository: MediaRepository
    @Published private var tasks: [UUID: Task<Void, Never>] = [:]
    private var activeSource: String?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        repository = MediaRepository(directory: support.appendingPathComponent("media", isDirectory: true))
        if let data = UserDefaults.standard.data(forKey: "media.options") {
            do { options = try JSONDecoder().decode(MediaOptions.self, from: data) }
            catch { storageError = "创作设置读取失败，请重新选择生成参数。" }
        }
        for kind in MediaKind.allCases {
            if let data = UserDefaults.standard.data(forKey: "media.draft.\(kind.rawValue)") {
                do { drafts[kind] = try JSONDecoder().decode(MediaDraft.self, from: data) }
                catch { storageError = "部分创作草稿读取失败，请重新输入描述。" }
            }
        }
        do {
            records = try repository.load()
            var recovered = records
            for index in recovered.indices {
                if recovered[index].phase == .submitting {
                    recovered[index].phase = .interrupted
                    recovered[index].error = "提交期间应用退出，请先检查服务商任务记录，再决定是否新建生成。"
                }
            }
            if recovered != records { _ = persist(recovered) }
        } catch {
            canWrite = false
            storageError = "创作记录读取失败，已暂停写入，请保留原文件。"
        }
    }

    var isBusy: Bool { !tasks.isEmpty }
    func isWorking(_ id: UUID) -> Bool { tasks[id] != nil }
    func record(_ id: UUID) -> MediaRecord? { records.first { $0.id == id } }
    func assetURL(_ record: MediaRecord) -> URL { repository.assetURL(record) }

    func records(matching query: String, filter: MediaFilter) -> [MediaRecord] {
        records.filter { filter.includes($0) && $0.matches(query) }
    }

    func draft(for kind: MediaKind) -> MediaDraft {
        drafts[kind] ?? MediaDraft(options: options)
    }

    @discardableResult
    func saveDraft(_ value: MediaDraft, for kind: MediaKind) -> Bool {
        guard value != drafts[kind] else { return true }
        do {
            let data = try JSONEncoder().encode(value)
            UserDefaults.standard.set(data, forKey: "media.draft.\(kind.rawValue)")
            drafts[kind] = value
            return true
        } catch {
            storageError = "创作草稿保存失败，请保留当前描述。"
            return false
        }
    }

    @discardableResult
    func toggleFavorite(_ id: UUID) -> Bool {
        update(id) { $0.isFavorite.toggle() }
    }

    func canRetrieve(_ record: MediaRecord) -> Bool {
        record.phase != .failed && record.phase != .ready &&
            (record.jobID != nil || FileManager.default.fileExists(atPath: repository.responseURL(record.id).path))
    }

    @discardableResult
    func saveOptions(_ value: MediaOptions, for kind: MediaKind) -> Bool {
        var merged = options
        merged.update(value, for: kind)
        do {
            let data = try JSONEncoder().encode(merged)
            UserDefaults.standard.set(data, forKey: "media.options")
            options = merged
            return true
        } catch {
            storageError = "创作设置保存失败。"
            return false
        }
    }

    func create(kind: MediaKind, prompt: String, connection: MediaConnection) throws -> UUID {
        guard canWrite else { throw MediaError.server(storageError ?? "创作记录暂时无法保存。") }
        guard !isBusy else { throw MediaError.busy }
        let record = MediaRecord(kind: kind, prompt: prompt, options: options, source: connection.source)
        let client = MediaClient(connection: connection)
        // Validate everything before recording a task or making a billable request.
        if kind == .image { _ = try client.imageRequest(record) }
        else { _ = try client.videoRequest(record) }
        guard persist([record] + records) else { throw MediaError.server(storageError ?? "保存失败。") }
        activeSource = connection.source
        run(record.id, connection: connection, submit: true)
        return record.id
    }

    func resume(_ id: UUID, connection: MediaConnection) {
        guard canWrite, let record = record(id), canRetrieve(record), !isWorking(id) else { return }
        guard record.source == connection.source else {
            _ = update(id) { $0.error = MediaError.differentSource.localizedDescription }
            return
        }
        activeSource = connection.source
        run(id, connection: connection, submit: false)
    }

    func resumePending(connection: MediaConnection) {
        activeSource = connection.source
        // GET/download recovery only. A lost creation response never triggers another POST.
        for record in records where canRetrieve(record) && record.source == connection.source {
            resume(record.id, connection: connection)
        }
    }

    func pauseRetrieval() {
        activeSource = nil
        for (id, task) in tasks {
            if let record = record(id), canRetrieve(record) { task.cancel() }
        }
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard canWrite, !isWorking(id), let record = record(id) else { return false }
        // Commit history first so interrupted cleanup cannot leave a broken visible record.
        guard persist(records.filter { $0.id != id }) else { return false }
        do { try repository.removeFiles(record) }
        catch { storageError = "记录已移除，部分本地媒体文件未能清理。" }
        return true
    }

    func dismissError() { storageError = nil }

    func retrySaveProgress() -> Bool {
        guard hasUnsavedProgress else { return false }
        guard persist(records) else { return false }
        canWrite = true
        hasUnsavedProgress = false
        storageError = nil
        return true
    }

    private func run(_ id: UUID, connection: MediaConnection, submit: Bool) {
        tasks[id] = Task { [weak self] in
            guard let self, let record = self.record(id) else { return }
            var resumeAfterCancellation = false
            defer {
                self.tasks[id] = nil
                if resumeAfterCancellation { self.resume(id, connection: connection) }
            }
            let client = MediaClient(connection: connection)
            do {
                try self.requireUpdate(id) { $0.error = nil }
                if record.kind == .image {
                    let responseURL = self.repository.responseURL(id)
                    if submit { try await client.submitImage(record, responseURL: responseURL) }
                    try self.requireUpdate(id) { $0.phase = .downloading }
                    let assetURL = self.repository.assetURL(record)
                    try await client.saveImage(responseURL: responseURL, assetURL: assetURL)
                    let valid = await Task.detached(priority: .utility) {
                        MediaImage.thumbnail(at: assetURL, maximumPixel: 48) != nil
                    }.value
                    guard valid else { throw MediaError.invalidImage }
                    try self.requireUpdate(id) {
                        $0.phase = .ready
                        $0.progress = 100
                    }
                    try? FileManager.default.removeItem(at: responseURL)
                } else {
                    if submit {
                        let job = try await client.submitVideo(record)
                        try self.apply(job, to: id)
                    }
                    try await self.retrieveVideo(id, client: client)
                }
            } catch {
                guard self.canWrite else { return }
                resumeAfterCancellation = Task.isCancelled && self.activeSource == connection.source
                _ = self.update(id) { current in
                    if current.jobID != nil {
                        if current.phase != .downloading && current.phase != .failed { current.phase = .paused }
                        current.error = error is CancellationError || (error as? URLError)?.code == .cancelled
                            ? "回到应用后可继续刷新，服务端任务可能仍在处理。" : Self.describe(error)
                    } else if FileManager.default.fileExists(atPath: self.repository.responseURL(id).path) {
                        current.phase = .downloading
                        current.error = Self.describe(error)
                    } else {
                        if let chatError = error as? ChatError, case .http(let code) = chatError,
                           (400...499).contains(code), code != 408 {
                            current.phase = .failed
                            current.error = Self.describe(error)
                        } else {
                            current.phase = .interrupted
                            current.error = "\(Self.describe(error)) 提交结果未确认，请先检查服务商记录。"
                        }
                    }
                }
            }
        }
    }

    private func retrieveVideo(_ id: UUID, client: MediaClient) async throws {
        guard let initial = record(id), let jobID = initial.jobID else { throw MediaError.invalidJob }
        // Completed jobs resume the download without creating another server task.
        if initial.phase == .failed { return }
        var attempts = 0
        while record(id)?.phase != .downloading && attempts < 120 {
            try Task.checkCancellation()
            let job = try await client.videoStatus(jobID)
            try apply(job, to: id)
            if job.status == "failed" { return }
            attempts += 1
            if job.status != "completed" { try await Task.sleep(nanoseconds: 5_000_000_000) }
        }
        try Task.checkCancellation()
        guard let current = record(id) else { return }
        if current.phase == .downloading {
            try await client.saveVideo(jobID, assetURL: repository.assetURL(current))
            try requireUpdate(id) {
                $0.phase = .ready
                $0.progress = 100
                $0.error = nil
            }
            return
        }
        try requireUpdate(id) {
            $0.phase = .paused
            $0.error = "任务仍在处理，稍后点击刷新进度。"
        }
    }

    private func apply(_ job: VideoJob, to id: UUID) throws {
        try job.validate()
        try requireUpdate(id) {
            $0.jobID = job.id
            if let progress = job.progress, progress.isFinite {
                $0.progress = Int(max(0, min(progress, 100)))
            }
            switch job.status {
            case "completed": $0.phase = .downloading
            case "failed":
                $0.phase = .failed
                $0.error = job.error?.message.map { String($0.prefix(240)) } ?? "服务端未能完成视频生成。"
            case "in_progress": $0.phase = .rendering
            default: $0.phase = .queued
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        error is DecodingError ? "接口返回的数据格式不兼容。" : error.localizedDescription
    }

    private func requireUpdate(_ id: UUID, _ change: (inout MediaRecord) -> Void) throws {
        guard update(id, change) else { throw MediaError.server(storageError ?? "保存任务进度失败。") }
    }

    private func update(_ id: UUID, _ change: (inout MediaRecord) -> Void) -> Bool {
        guard canWrite, let index = records.firstIndex(where: { $0.id == id }) else { return false }
        var next = records
        change(&next[index])
        if persist(next) { return true }
        // The server may already have accepted a paid job. Keep its ID visible if disk writes fail.
        records = next
        hasUnsavedProgress = true
        storageError = "进度暂存在内存中，请腾出空间后重试保存，再退出应用。"
        return false
    }

    private func persist(_ next: [MediaRecord]) -> Bool {
        do {
            try repository.save(next)
            records = next
            return true
        } catch {
            canWrite = false
            storageError = "创作记录保存失败，请检查手表可用空间。"
            return false
        }
    }
}

enum MediaImage {
    static func thumbnail(at url: URL, maximumPixel: Int = 720) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
