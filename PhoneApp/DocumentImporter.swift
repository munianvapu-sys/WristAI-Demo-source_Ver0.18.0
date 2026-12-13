import Foundation
#if os(iOS)
import PDFKit
import UIKit
#endif

enum DocumentImporter {
    static func copyForPreview(_ url: URL) throws -> LocalDocument {
        guard let format = DocumentFormat(rawValue: url.pathExtension.lowercased()) else {
            throw DocumentReadError.unsupported
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let title = String(url.deletingPathExtension().lastPathComponent.prefix(160))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let copy = directory.appendingPathComponent(url.lastPathComponent)
        do {
            var coordinationError: NSError?
            var result: Result<Void, Error> = .failure(DocumentReadError.invalid)
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
                result = Result {
                    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
                        throw DocumentReadError.invalid
                    }
                    guard size <= ReadingDocument.maximumFileBytes else { throw DocumentReadError.tooLarge }
                    try FileManager.default.copyItem(at: source, to: copy)
                }
            }
            if let coordinationError { throw coordinationError }
            try result.get()
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return LocalDocument(url: copy, format: format, title: title.isEmpty ? "文档" : title)
    }

    static func prepare(_ source: LocalDocument) throws -> ReadingDocument {
        var preview = PreviewSections()
        switch source.format {
        case .pdf:
            try pdf(source.url, into: &preview)
        case .docx, .xlsx, .pptx:
            let size = try source.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ReadingDocument.maximumFileBytes else { throw DocumentReadError.tooLarge }
            var office = try OfficePackage(data: Data(contentsOf: source.url))
            switch source.format {
            case .docx: try word(&office, into: &preview)
            case .xlsx: try excel(&office, into: &preview)
            case .pptx: try slides(&office, into: &preview)
            default: break
            }
        case .doc, .xls, .ppt:
            throw DocumentReadError.unsupported
        }
        guard !preview.sections.isEmpty else { throw DocumentReadError.empty }
        return ReadingDocument(id: UUID(), title: source.title, format: source.format, date: Date(),
                               sections: preview.sections, truncated: preview.truncated)
    }

    private static func word(_ office: inout OfficePackage, into preview: inout PreviewSections) throws {
        let part = try office.mainPart(fallback: "word/document.xml")
        guard let body = try office.xml(part)?.first("body") else { throw DocumentReadError.invalid }
        var block: [String] = []
        var number = 1
        for paragraph in body.descendants(named: "p") {
            guard preview.hasRoom else { preview.truncated = true; break }
            let text = paragraphText(paragraph).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            block.append(preview.clipped(text, to: 2_500))
            if block.count == 12 {
                preview.add(.init(title: "正文 \(number)", text: block.joined(separator: "\n\n")))
                block.removeAll(keepingCapacity: true)
                number += 1
            }
        }
        if !block.isEmpty { preview.add(.init(title: "正文 \(number)", text: block.joined(separator: "\n\n"))) }
    }

    private static func excel(_ office: inout OfficePackage, into preview: inout PreviewSections) throws {
        let part = try office.mainPart(fallback: "xl/workbook.xml")
        guard let workbook = try office.xml(part), let sheets = workbook.first("sheets") else {
            throw DocumentReadError.invalid
        }
        let links = try office.relationships(for: part)
        var strings: [String] = []
        if let link = links.values.first(where: { $0.type.hasSuffix("/sharedStrings") }),
           let table = try office.xml(link.path) {
            strings = table.children.filter { $0.name == "si" }.map(richText)
        }
        for (index, sheet) in sheets.children.enumerated() where sheet.name == "sheet" {
            guard preview.hasRoom else { preview.truncated = true; break }
            guard let id = sheet.relationshipID, let link = links[id], link.type.hasSuffix("/worksheet"),
                  let rows = try office.xml(link.path)?.first("sheetData") else {
                preview.truncated = true
                continue
            }
            let suppliedName = sheet.attributes["name"] ?? ""
            let name = suppliedName.isEmpty ? "工作表 \(index + 1)" : String(suppliedName.prefix(100))
            var lines: [String] = []
            var group = 1
            for row in rows.children where row.name == "row" {
                guard preview.hasRoom else { preview.truncated = true; break }
                for cell in row.children where cell.name == "c" {
                    guard preview.hasRoom else { preview.truncated = true; break }
                    guard let value = cellValue(cell, strings: strings), !value.isEmpty else { continue }
                    let coordinate = String((cell.attributes["r"] ?? "").prefix(16))
                    let text = preview.clipped(value, to: 450)
                    lines.append(coordinate.isEmpty ? text : "\(coordinate)  \(text)")
                    if lines.count == 32 {
                        preview.add(.init(title: "\(name) · \(group)", text: lines.joined(separator: "\n\n")))
                        lines.removeAll(keepingCapacity: true)
                        group += 1
                    }
                }
            }
            if !lines.isEmpty || group == 1 {
                let text = lines.isEmpty ? "空白工作表" : lines.joined(separator: "\n\n")
                preview.add(.init(title: group == 1 ? name : "\(name) · \(group)", text: text))
            }
        }
    }

    private static func slides(_ office: inout OfficePackage, into preview: inout PreviewSections) throws {
        let part = try office.mainPart(fallback: "ppt/presentation.xml")
        guard let list = try office.xml(part)?.first("sldIdLst") else { throw DocumentReadError.invalid }
        let links = try office.relationships(for: part)
        for (index, slide) in list.children.enumerated() where slide.name == "sldId" {
            guard preview.hasRoom else { preview.truncated = true; break }
            guard let id = slide.relationshipID, let link = links[id], link.type.hasSuffix("/slide"),
                  let root = try office.xml(link.path) else { throw DocumentReadError.invalid }
            let text = root.descendants(named: "p").map(paragraphText).filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.joined(separator: "\n\n")
            preview.add(.init(title: "幻灯片 \(index + 1)", text: text.isEmpty ? "此页没有可提取的文字。" : text))
        }
    }

    private static func paragraphText(_ node: OfficeXMLNode) -> String {
        switch node.name {
        case "t": return node.text
        case "tab": return "\t"
        case "br", "cr": return "\n"
        case "pPr", "rPr", "del": return ""
        default: return node.children.map(paragraphText).joined()
        }
    }

    private static func richText(_ node: OfficeXMLNode) -> String {
        node.children.map { child in
            switch child.name {
            case "t": return child.text
            case "r": return child.first("t")?.text ?? ""
            default: return ""
            }
        }.joined()
    }

    private static func cellValue(_ node: OfficeXMLNode, strings: [String]) -> String? {
        let cached = node.first("v")?.text
        switch node.attributes["t"] {
        case "s":
            guard let cached, let index = Int(cached), strings.indices.contains(index) else { return nil }
            return strings[index]
        case "inlineStr": return node.first("is").map(richText)
        case "b": return cached.map { $0 == "1" ? "TRUE" : "FALSE" }
        default: return cached ?? node.first("f").map { "=\($0.text)" }
        }
    }
}

#if os(iOS)
extension DocumentImporter {
    private static func pdf(_ url: URL, into preview: inout PreviewSections) throws {
        guard let document = PDFDocument(url: url) else { throw DocumentReadError.invalid }
        guard !document.isLocked else { throw DocumentReadError.locked }
        for index in 0..<document.pageCount {
            guard preview.hasRoom else { preview.truncated = true; break }
            let section: ReadingDocument.Section = try autoreleasepool {
                guard let page = document.page(at: index) else { throw DocumentReadError.invalid }
                let thumbnail = page.thumbnail(of: CGSize(width: 1_000, height: 1_000), for: .cropBox)
                let image = [CGFloat(0.64), 0.42, 0.25].lazy.compactMap {
                    thumbnail.jpegData(compressionQuality: $0)
                }.first { $0.count <= 500 * 1024 }
                guard let image else {
                    throw DocumentReadError.tooLarge
                }
                return .init(title: "第 \(index + 1) 页", text: page.string ?? "", image: image)
            }
            preview.add(section)
        }
    }
}
#else
extension DocumentImporter {
    private static func pdf(_ url: URL, into preview: inout PreviewSections) throws {
        throw DocumentReadError.unsupported
    }
}
#endif

struct LocalDocument {
    let url: URL
    let format: DocumentFormat
    let title: String
}

private struct PreviewSections {
    var sections: [ReadingDocument.Section] = []
    var truncated = false
    private var bytes = 0
    private let budget = 8 * 1024 * 1024

    var hasRoom: Bool { sections.count < ReadingDocument.maximumSections && bytes < budget }

    mutating func clipped(_ text: String, to count: Int) -> String {
        let prefix = text.prefix(count)
        if prefix.endIndex == text.endIndex { return text }
        truncated = true
        return String(prefix) + "…"
    }

    mutating func add(_ section: ReadingDocument.Section) {
        let prefix = section.text.utf8.prefix(96 * 1024)
        let text = String(decoding: prefix, as: UTF8.self)
        if prefix.count < section.text.utf8.count { truncated = true }
        // Allow for JSON escapes and base64 overhead before constructing a transfer.
        let cost = 1_024 + text.utf8.count * 2 + (section.image?.count ?? 0) * 4 / 3
        guard hasRoom, bytes + cost <= budget else { truncated = true; bytes = budget; return }
        bytes += cost
        sections.append(.init(title: section.title, text: text, image: section.image))
    }
}
