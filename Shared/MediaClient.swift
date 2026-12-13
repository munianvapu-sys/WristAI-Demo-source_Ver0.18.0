import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct MediaConnection {
    let settings: APISettings
    let key: String
    let source: String

    init(settings: APISettings, key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ChatError.missingKey }
        self.settings = settings
        self.key = key
        source = try settings.resourceEndpoint().absoluteString
    }

    var usesOfficialService: Bool {
        (try? settings.resourceEndpoint().host?.lowercased()) == "api.openai.com"
    }
}

struct VideoJob: Decodable {
    struct Failure: Decodable { let message: String? }
    let id: String
    let status: String
    let progress: Double?
    let error: Failure?

    func validate() throws {
        guard !id.isEmpty, ["queued", "in_progress", "completed", "failed"].contains(status) else {
            throw MediaError.invalidJob
        }
    }
}

struct MediaClient {
    let connection: MediaConnection
    static let imageLimit = 16 * 1024 * 1024
    static let videoLimit = 80 * 1024 * 1024

    func imageRequest(_ record: MediaRecord) throws -> URLRequest {
        try validate(record)
        var request = try request(["images", "generations"], method: "POST", timeout: 300)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": record.model, "prompt": record.prompt, "size": record.size,
            "quality": record.quality ?? "auto", "n": 1, "output_format": "jpeg"
        ])
        return request
    }

    func videoRequest(_ record: MediaRecord) throws -> URLRequest {
        try validate(record)
        guard !connection.usesOfficialService else { throw MediaError.officialVideoUnavailable }
        let boundary = "Lunar-\(UUID().uuidString)"
        var request = try request(["videos"], method: "POST", timeout: 90)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let fields = [("model", record.model), ("prompt", record.prompt),
                      ("size", record.size), ("seconds", record.seconds ?? "4")]
        var body = ""
        for (name, value) in fields {
            body += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
        }
        body += "--\(boundary)--\r\n"
        request.httpBody = Data(body.utf8)
        return request
    }

    func statusRequest(_ id: String) throws -> URLRequest {
        try request(["videos", id], method: "GET", timeout: 60)
    }

    func validate(_ record: MediaRecord) throws {
        guard record.source == connection.source else { throw MediaError.differentSource }
        guard !record.prompt.isEmpty, record.prompt.count <= 32_000 else { throw MediaError.emptyPrompt }
        guard !record.model.isEmpty else { throw ChatError.missingModel }
    }

    private func request(_ segments: [String], method: String, timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try connection.settings.resourceEndpoint(segments), timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(connection.key)", forHTTPHeaderField: "Authorization")
        return request
    }

    func submitImage(_ record: MediaRecord, responseURL: URL) async throws {
        try await transfer(imageRequest(record), to: responseURL, limit: 24 * 1024 * 1024)
    }

    func submitVideo(_ record: MediaRecord) async throws -> VideoJob {
        try await readJob(videoRequest(record))
    }

    func videoStatus(_ id: String) async throws -> VideoJob {
        let job = try await readJob(statusRequest(id))
        guard job.id == id else { throw MediaError.invalidJob }
        return job
    }

    private func readJob(_ request: URLRequest) async throws -> VideoJob {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try await transfer(request, to: url, limit: 1024 * 1024)
        let job = try JSONDecoder().decode(VideoJob.self, from: Data(contentsOf: url))
        try job.validate()
        _ = try connection.settings.resourceEndpoint(["videos", job.id])
        return job
    }

    func saveImage(responseURL: URL, assetURL: URL) async throws {
        struct Response: Decodable {
            struct Item: Decodable {
                let b64_json: String?
                let url: String?
            }
            let data: [Item]?
        }
        let response = try JSONDecoder().decode(Response.self, from: Data(contentsOf: responseURL))
        guard let image = response.data?.first else { throw MediaError.invalidResult }
        if let encoded = image.b64_json, !encoded.isEmpty {
            guard encoded.utf8.count <= Self.imageLimit * 4 / 3 + 4 else { throw MediaError.oversized }
            guard let data = Data(base64Encoded: encoded), !data.isEmpty else { throw MediaError.invalidImage }
            try data.write(to: assetURL, options: .atomic)
        } else if let value = image.url, let url = URL(string: value),
                  url.scheme?.lowercased() == "https", url.host != nil,
                  url.user == nil, url.password == nil, url.fragment == nil {
            // Signed CDN URLs never receive the API bearer credential.
            try await transfer(URLRequest(url: url, timeoutInterval: 120), to: assetURL,
                               limit: Self.imageLimit, allowRedirect: true)
        } else { throw MediaError.invalidResult }
    }

    func saveVideo(_ id: String, assetURL: URL) async throws {
        let request = try request(["videos", id, "content"], method: "GET", timeout: 180)
        try await transfer(request, to: assetURL, limit: Self.videoLimit)
        let handle = try FileHandle(forReadingFrom: assetURL)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 12) ?? Data()
        guard header.count >= 12, String(data: header[4..<8], encoding: .ascii) == "ftyp" else {
            try? FileManager.default.removeItem(at: assetURL)
            throw MediaError.invalidVideo
        }
    }

    private func transfer(_ request: URLRequest, to destination: URL, limit: Int,
                          allowRedirect: Bool = false) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = request.timeoutInterval + 30
        let delegate = MediaDownloadDelegate(limit: limit, allowRedirect: allowRedirect)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let temporaryURL: URL
        let response: URLResponse
        do { (temporaryURL, response) = try await session.download(for: request, delegate: delegate) }
        catch {
            if delegate.exceededLimit { throw MediaError.oversized }
            throw error
        }
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        guard let http = response as? HTTPURLResponse else { throw MediaError.invalidResult }
        guard (200...299).contains(http.statusCode) else { throw ChatError.http(http.statusCode) }
        let values = try temporaryURL.resourceValues(forKeys: [.fileSizeKey])
        guard let count = values.fileSize, count <= limit else { throw MediaError.oversized }
        guard count > 0 else { throw MediaError.invalidResult }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staging = destination.deletingLastPathComponent().appendingPathComponent("transfer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.moveItem(at: temporaryURL, to: staging)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: destination)
        }
    }
}

private final class MediaDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let limit: Int64
    private let allowRedirect: Bool
    private let lock = NSLock()
    private var oversized = false
    var exceededLimit: Bool {
        lock.lock()
        defer { lock.unlock() }
        return oversized
    }

    init(limit: Int, allowRedirect: Bool) {
        self.limit = Int64(limit)
        self.allowRedirect = allowRedirect
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit {
            lock.lock()
            oversized = true
            lock.unlock()
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) { }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard allowRedirect, request.url?.scheme?.lowercased() == "https",
              request.url?.user == nil, request.url?.password == nil else {
            completionHandler(nil)
            return
        }
        var clean = request
        clean.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(clean)
    }
}
