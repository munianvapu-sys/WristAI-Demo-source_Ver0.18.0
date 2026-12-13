import Foundation

enum DocumentFormat: String, Codable, CaseIterable {
    case pdf, docx, xlsx, pptx, doc, xls, ppt

    var supportsWatch: Bool {
        switch self {
        case .pdf, .docx, .xlsx, .pptx: true
        case .doc, .xls, .ppt: false
        }
    }

    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .doc, .docx: "doc.text"
        case .xls, .xlsx: "tablecells"
        case .ppt, .pptx: "rectangle.on.rectangle"
        }
    }
}

enum DocumentReadError: LocalizedError {
    case unsupported, tooLarge, invalid, empty, locked, unavailable, libraryFull

    var errorDescription: String? {
        switch self {
        case .unsupported: "请选择 PDF、Word、Excel 或 PowerPoint 文件。"
        case .tooLarge: "文件超过阅读容量，请分成较小的文件后再试。"
        case .invalid: "无法读取此文件，请检查文件是否完整。"
        case .empty: "没有找到可提取的正文。可先转成 PDF，以保留原始页面。"
        case .locked: "PDF 有密码。请先在 iPhone 上存一份可直接打开的副本。"
        case .unavailable: "请先在配对手表上安装并打开 Lunar Client。"
        case .libraryFull: "手表文档库空间不足，请移除几份文档后重试。"
        }
    }
}

struct ReadingDocument: Codable {
    static let maximumFileBytes = 32 * 1024 * 1024
    static let maximumTransferBytes = 12 * 1024 * 1024
    static let maximumSections = 80
    static let transferKey = "lunar-reading-document"
    static let receiptKey = "lunar-reading-receipt"

    struct Section: Codable, Equatable {
        let title: String
        let text: String
        var image: Data? = nil
    }

    let id: UUID
    let title: String
    let format: DocumentFormat
    let date: Date
    let sections: [Section]
    let truncated: Bool

    var summary: ReadingDocumentSummary {
        ReadingDocumentSummary(id: id, title: title, format: format, date: date,
                               sectionCount: sections.count, truncated: truncated)
    }

    func checkedData() throws -> Data {
        try validate()
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumTransferBytes else { throw DocumentReadError.tooLarge }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumTransferBytes else { throw DocumentReadError.tooLarge }
        let document = try JSONDecoder().decode(Self.self, from: data)
        try document.validate()
        return document
    }

    private func validate() throws {
        guard format.supportsWatch, !title.isEmpty, title.count <= 160,
              !sections.isEmpty, sections.count <= Self.maximumSections else { throw DocumentReadError.invalid }
        for section in sections {
            guard !section.title.isEmpty, section.title.count <= 160,
                  section.text.utf8.count <= 128 * 1024 else { throw DocumentReadError.invalid }
            if let image = section.image {
                guard format == .pdf, image.count <= 500 * 1024,
                      image.starts(with: [UInt8(0xff), UInt8(0xd8), UInt8(0xff)]) else { throw DocumentReadError.invalid }
            } else if format == .pdf { throw DocumentReadError.invalid }
        }
    }
}

struct ReadingDocumentSummary: Codable, Identifiable {
    let id: UUID
    let title: String
    let format: DocumentFormat
    let date: Date
    let sectionCount: Int
    let truncated: Bool
}

struct ReadingDocumentRepository: Sendable {
    let directory: URL

    func list() throws -> [ReadingDocumentSummary] {
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path) else { return [] }
        return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { folder -> ReadingDocumentSummary? in
                guard let id = UUID(uuidString: folder.lastPathComponent),
                      let bytes = try? Data(contentsOf: folder.appendingPathComponent("summary.json")),
                      let summary = try? JSONDecoder().decode(ReadingDocumentSummary.self, from: bytes),
                      summary.id == id else { return nil }
                return summary
            }
            .sorted { $0.date > $1.date }
    }

    func load(_ id: UUID) throws -> ReadingDocument {
        let url = folder(for: id).appendingPathComponent("document.json")
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard bytes <= ReadingDocument.maximumTransferBytes else { throw DocumentReadError.tooLarge }
        let value = try ReadingDocument.decode(Data(contentsOf: url))
        guard value.id == id else { throw DocumentReadError.invalid }
        return value
    }

    func save(_ data: Data, expectedID: UUID) throws {
        let document = try ReadingDocument.decode(data)
        guard document.id == expectedID else { throw DocumentReadError.invalid }
        let files = FileManager.default
        let destination = folder(for: document.id)
        if files.fileExists(atPath: destination.path) { _ = try load(expectedID); return }
        let existing = try list()
        let used = try existing.reduce(0) { total, summary in
            let url = folder(for: summary.id).appendingPathComponent("document.json")
            return total + (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
        guard existing.count < 60, used + data.count <= 48 * 1024 * 1024 else { throw DocumentReadError.libraryFull }
        let staging = directory.appendingPathComponent(".\(document.id.uuidString)")
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: staging) }
        try data.write(to: staging.appendingPathComponent("document.json"), options: .atomic)
        try JSONEncoder().encode(document.summary).write(to: staging.appendingPathComponent("summary.json"), options: .atomic)
        try files.moveItem(at: staging, to: destination)
    }

    func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: folder(for: id)) }

    private func folder(for id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
}
