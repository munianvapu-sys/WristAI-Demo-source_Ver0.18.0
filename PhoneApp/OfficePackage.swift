import Compression
import Foundation

struct OfficePackage {
    private struct Entry {
        let offset: Int
        let compressedSize: Int
        let size: Int
        let method: Int
    }

    private static let maximumPartBytes = 8 * 1024 * 1024
    private let data: Data
    private let entries: [String: Entry]
    private var remainingBytes = 48 * 1024 * 1024

    init(data: Data) throws {
        guard data.count >= 22, data.count <= ReadingDocument.maximumFileBytes else { throw DocumentReadError.invalid }
        let earliest = max(0, data.count - 65_557)
        guard let end = stride(from: data.count - 22, through: earliest, by: -1).first(where: {
            data.integer(at: $0, bytes: 4) == 0x06054b50 &&
                $0 + 22 + data.integer(at: $0 + 20, bytes: 2) == data.count
        }) else { throw DocumentReadError.invalid }
        let count = data.integer(at: end + 10, bytes: 2)
        let directorySize = data.integer(at: end + 12, bytes: 4)
        let directoryStart = data.integer(at: end + 16, bytes: 4)
        guard (1...12_000).contains(count), data.integer(at: end + 4, bytes: 4) == 0,
              data.integer(at: end + 8, bytes: 2) == count,
              directoryStart + directorySize <= end else { throw DocumentReadError.invalid }
        let limit = directoryStart + directorySize
        var cursor = directoryStart
        var entries: [String: Entry] = [:]
        for _ in 0..<count {
            guard cursor + 46 <= limit, data.integer(at: cursor, bytes: 4) == 0x02014b50 else {
                throw DocumentReadError.invalid
            }
            let flags = data.integer(at: cursor + 8, bytes: 2)
            let method = data.integer(at: cursor + 10, bytes: 2)
            let compressedSize = data.integer(at: cursor + 20, bytes: 4)
            let size = data.integer(at: cursor + 24, bytes: 4)
            let nameLength = data.integer(at: cursor + 28, bytes: 2)
            let extraLength = data.integer(at: cursor + 30, bytes: 2)
            let commentLength = data.integer(at: cursor + 32, bytes: 2)
            let offset = data.integer(at: cursor + 42, bytes: 4)
            let nameStart = cursor + 46
            cursor = nameStart + nameLength + extraLength + commentLength
            guard cursor <= limit, nameLength > 0 else { throw DocumentReadError.invalid }
            guard let name = String(data: data[nameStart..<(nameStart + nameLength)], encoding: .utf8),
                  !name.hasSuffix("/"), flags & 1 == 0, method == 0 || method == 8 else { continue }
            guard entries[name] == nil, offset + 30 <= directoryStart,
                  data.integer(at: offset, bytes: 4) == 0x04034b50 else { throw DocumentReadError.invalid }
            let start = offset + 30 + data.integer(at: offset + 26, bytes: 2) + data.integer(at: offset + 28, bytes: 2)
            guard start + compressedSize <= directoryStart else { throw DocumentReadError.invalid }
            entries[name] = Entry(offset: start, compressedSize: compressedSize, size: size, method: method)
        }
        self.data = data
        self.entries = entries
    }

    mutating func xml(_ name: String) throws -> OfficeXMLNode? {
        guard let entry = entries[name] else { return nil }
        guard entry.size <= Self.maximumPartBytes, entry.size <= remainingBytes else { throw DocumentReadError.tooLarge }
        remainingBytes -= entry.size
        let source = data.subdata(in: entry.offset..<(entry.offset + entry.compressedSize))
        if entry.method == 0 {
            guard source.count == entry.size else { throw DocumentReadError.invalid }
            return try OfficeXML.parse(source)
        }
        guard entry.size > 0, !source.isEmpty else { throw DocumentReadError.invalid }
        // Allow one extra output byte so a stream longer than its directory entry is rejected.
        var output = Data(count: entry.size + 1)
        let decoded = output.withUnsafeMutableBytes { target in
            source.withUnsafeBytes { input in
                compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, entry.size + 1,
                                          input.bindMemory(to: UInt8.self).baseAddress!, source.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard decoded == entry.size else { throw DocumentReadError.invalid }
        output.removeLast()
        return try OfficeXML.parse(output)
    }

    mutating func mainPart(fallback: String) throws -> String {
        guard let relationships = try xml("_rels/.rels") else { return fallback }
        for node in relationships.children where node.name == "Relationship" {
            guard node.attributes["Type"]?.hasSuffix("/officeDocument") == true,
                  let target = Self.internalTarget(node, relativeTo: "") else { continue }
            return target
        }
        return fallback
    }

    mutating func relationships(for part: String) throws -> [String: (path: String, type: String)] {
        let components = part.split(separator: "/")
        guard let file = components.last else { return [:] }
        let relativePath = Array(components.dropLast()) + ["_rels", Substring("\(file).rels")]
        guard let root = try xml(relativePath.joined(separator: "/")) else { return [:] }
        var result: [String: (path: String, type: String)] = [:]
        for node in root.children where node.name == "Relationship" {
            guard let key = node.attributes["Id"], let type = node.attributes["Type"],
                  let target = Self.internalTarget(node, relativeTo: part) else { continue }
            result[key] = (target, type)
        }
        return result
    }

    private static func internalTarget(_ node: OfficeXMLNode, relativeTo part: String) -> String? {
        guard node.attributes["TargetMode"]?.lowercased() != "external",
              let target = node.attributes["Target"]?.removingPercentEncoding,
              !target.contains(":"), !target.contains("\\"), !target.contains("#"), !target.contains("?") else { return nil }
        var components = target.hasPrefix("/") ? [] : Array(part.split(separator: "/").dropLast())
        for component in target.split(separator: "/") {
            if component == ".." {
                guard !components.isEmpty else { return nil }
                components.removeLast()
            } else if component != "." {
                components.append(component)
            }
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }
}

private extension Data {
    func integer(at index: Int, bytes: Int) -> Int {
        var number = 0
        for offset in 0..<bytes { number |= Int(self[index + offset]) << (8 * offset) }
        return number
    }
}

final class OfficeXMLNode {
    let name: String
    let attributes: [String: String]
    var children: [OfficeXMLNode] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name.split(separator: ":").last.map(String.init) ?? name
        self.attributes = attributes
    }

    var relationshipID: String? {
        attributes["r:id"] ?? attributes.first(where: { $0.key.hasSuffix(":id") })?.value
    }

    func first(_ name: String) -> OfficeXMLNode? { children.first { $0.name == name } }

    func descendants(named name: String) -> [OfficeXMLNode] {
        children.flatMap { child in
            child.name == name ? [child] : child.descendants(named: name)
        }
    }
}

private final class OfficeXML: NSObject, XMLParserDelegate {
    private var stack: [OfficeXMLNode] = []
    private var root: OfficeXMLNode?
    private var nodeCount = 0

    static func parse(_ data: Data) throws -> OfficeXMLNode {
        // Office parts use UTF-8 or UTF-16. DTDs are unnecessary for these parts.
        let utf8 = String(data: data, encoding: .utf8)
        let source = utf8.flatMap { $0.utf8.contains(0) ? nil : $0 } ?? String(data: data, encoding: .utf16)
        guard let source, !source.contains("<!DOCTYPE") else { throw DocumentReadError.invalid }
        let delegate = OfficeXML()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), let root = delegate.root else { throw DocumentReadError.invalid }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        nodeCount += 1
        guard stack.count < 48, nodeCount <= 160_000 else { parser.abortParsing(); return }
        let node = OfficeXMLNode(name: elementName, attributes: attributeDict)
        if let parent = stack.last { parent.children.append(node) }
        else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }
}
