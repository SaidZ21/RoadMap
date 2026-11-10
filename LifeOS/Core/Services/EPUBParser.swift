import Foundation

struct TOCEntry: Codable, Sendable, Hashable, Identifiable {
    var title: String
    /// Путь файла главы относительно корня распакованной книги.
    var path: String
    var fragment: String
    var level: Int
    var id: String { "\(level)|\(path)#\(fragment)|\(title)" }
}

/// Структура книги, сохраняется рядом с содержимым (manifest.json), чтобы не разбирать OPF при каждом открытии.
struct EPUBManifest: Codable, Sendable {
    var spine: [String]
    var sizes: [Int]
    var toc: [TOCEntry]

    func title(forSpine index: Int) -> String {
        guard spine.indices.contains(index) else { return "" }
        let path = spine[index]
        if let entry = toc.first(where: { $0.path == path }) { return entry.title }
        // Глава без записи в оглавлении наследует название предыдущей.
        var i = index - 1
        while i >= 0 {
            if let entry = toc.last(where: { $0.path == spine[i] }) { return entry.title }
            i -= 1
        }
        return ""
    }

    /// Доля прочитанного с учётом размера глав.
    func progress(spineIndex: Int, fraction: Double) -> Double {
        let total = sizes.reduce(0, +)
        guard total > 0, sizes.indices.contains(spineIndex) else { return 0 }
        let before = sizes[..<spineIndex].reduce(0, +)
        return (Double(before) + Double(sizes[spineIndex]) * min(max(fraction, 0), 1)) / Double(total)
    }
}

struct EPUBInfo: Sendable {
    var title: String
    var author: String
    var coverPath: String?
    var manifest: EPUBManifest
}

enum EPUBError: LocalizedError {
    case missingContainer, missingPackage, emptySpine, protected
    var errorDescription: String? {
        switch self {
        case .missingContainer: "В EPUB нет META-INF/container.xml."
        case .missingPackage: "Не удалось прочитать описание книги (OPF)."
        case .emptySpine: "В книге не найдено ни одной главы."
        case .protected: "Книга защищена DRM и не может быть открыта."
        }
    }
}

/// Простое дерево XML поверх XMLParser.
final class XMLTreeNode {
    let name: String
    let attributes: [String: String]
    var text = ""
    var children: [XMLTreeNode] = []

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// Имя без префикса пространства имён.
    var local: String { name.split(separator: ":").last.map(String.init) ?? name }

    func first(_ local: String) -> XMLTreeNode? {
        for child in children {
            if child.local == local { return child }
            if let found = child.first(local) { return found }
        }
        return nil
    }

    func all(_ local: String) -> [XMLTreeNode] {
        var result: [XMLTreeNode] = []
        for child in children {
            if child.local == local { result.append(child) }
            result += child.all(local)
        }
        return result
    }

    var deepText: String {
        (text + children.map(\.deepText).joined(separator: " "))
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func parse(_ data: Data) -> XMLTreeNode? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldResolveExternalEntities = false
        return parser.parse() ? builder.root : nil
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLTreeNode?
        var stack: [XMLTreeNode] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let node = XMLTreeNode(name: elementName, attributes: attributeDict)
            if let parent = stack.last { parent.children.append(node) } else { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            _ = stack.popLast()
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }
    }
}

enum EPUBParser {
    /// Разбирает распакованный EPUB в папке `root`.
    static func parse(root: URL) throws -> EPUBInfo {
        let fm = FileManager.default
        guard let containerData = try? Data(contentsOf: root.appendingPathComponent("META-INF/container.xml")),
              let container = XMLTreeNode.parse(containerData),
              let opfPath = container.first("rootfile")?.attributes["full-path"] else {
            throw EPUBError.missingContainer
        }
        guard let opfData = try? Data(contentsOf: root.appendingPathComponent(opfPath)),
              let package = XMLTreeNode.parse(opfData) else {
            throw EPUBError.missingPackage
        }
        let base = (opfPath as NSString).deletingLastPathComponent

        struct Item { let href: String; let type: String; let properties: String }
        var items: [String: Item] = [:]
        for node in package.first("manifest")?.children ?? [] where node.local == "item" {
            guard let id = node.attributes["id"], let href = node.attributes["href"] else { continue }
            items[id] = Item(href: resolve(href, base: base),
                             type: node.attributes["media-type"] ?? "",
                             properties: node.attributes["properties"] ?? "")
        }

        let spineNode = package.first("spine")
        var spine: [String] = []
        for ref in spineNode?.children ?? [] where ref.local == "itemref" {
            guard let id = ref.attributes["idref"], let item = items[id] else { continue }
            guard item.type.contains("html") || item.type.contains("xml") || item.type.isEmpty else { continue }
            guard fm.fileExists(atPath: root.appendingPathComponent(item.href).path) else { continue }
            spine.append(item.href)
        }
        guard !spine.isEmpty else { throw EPUBError.emptySpine }

        // Зашифрованное содержимое (DRM) распознаётся по нечитаемой первой главе.
        if fm.fileExists(atPath: root.appendingPathComponent("META-INF/encryption.xml").path),
           let head = try? FileHandle(forReadingFrom: root.appendingPathComponent(spine[0])).read(upToCount: 2048),
           String(data: head, encoding: .utf8)?.contains("<") != true,
           String(data: head, encoding: .utf16)?.contains("<") != true {
            throw EPUBError.protected
        }

        let metadata = package.first("metadata")
        let title = metadata?.first("title")?.deepText ?? ""
        let author = (metadata?.all("creator") ?? []).map(\.deepText).filter { !$0.isEmpty }.joined(separator: ", ")

        var coverPath: String?
        if let item = items.values.first(where: { $0.properties.contains("cover-image") }) {
            coverPath = item.href
        } else if let meta = metadata?.all("meta").first(where: { $0.attributes["name"] == "cover" }),
                  let id = meta.attributes["content"], let item = items[id], item.type.hasPrefix("image") {
            coverPath = item.href
        } else if let item = items.first(where: { $0.key.lowercased().contains("cover") && $0.value.type.hasPrefix("image") })?.value {
            coverPath = item.href
        }

        var toc: [TOCEntry] = []
        if let nav = items.values.first(where: { $0.properties.split(separator: " ").contains("nav") }),
           let data = try? Data(contentsOf: root.appendingPathComponent(nav.href)), let doc = XMLTreeNode.parse(data) {
            toc = parseNav(doc, base: (nav.href as NSString).deletingLastPathComponent)
        }
        if toc.isEmpty {
            let ncxItem = spineNode?.attributes["toc"].flatMap { items[$0] }
                ?? items.values.first { $0.type == "application/x-dtbncx+xml" }
            if let ncxItem, let data = try? Data(contentsOf: root.appendingPathComponent(ncxItem.href)),
               let doc = XMLTreeNode.parse(data), let map = doc.first("navMap") {
                parseNCX(map, base: (ncxItem.href as NSString).deletingLastPathComponent, level: 0, into: &toc)
            }
        }

        let sizes = spine.map { path -> Int in
            let size = (try? fm.attributesOfItem(atPath: root.appendingPathComponent(path).path)[.size] as? NSNumber)?.intValue
            return max(size ?? 1, 1)
        }
        return EPUBInfo(title: title, author: author, coverPath: coverPath,
                        manifest: EPUBManifest(spine: spine, sizes: sizes, toc: toc))
    }

    private static func parseNav(_ doc: XMLTreeNode, base: String) -> [TOCEntry] {
        let navs = doc.all("nav")
        guard let nav = navs.first(where: { ($0.attributes["epub:type"] ?? $0.attributes["type"] ?? "").contains("toc") }) ?? navs.first,
              let list = nav.first("ol") else { return [] }
        var result: [TOCEntry] = []
        func walk(_ ol: XMLTreeNode, level: Int) {
            for li in ol.children where li.local == "li" {
                if let a = li.children.first(where: { $0.local == "a" }), let href = a.attributes["href"] {
                    let (path, fragment) = split(href, base: base)
                    result.append(TOCEntry(title: a.deepText, path: path, fragment: fragment, level: level))
                }
                for sub in li.children where sub.local == "ol" { walk(sub, level: level + 1) }
            }
        }
        walk(list, level: 0)
        return result
    }

    private static func parseNCX(_ node: XMLTreeNode, base: String, level: Int, into result: inout [TOCEntry]) {
        for point in node.children where point.local == "navPoint" {
            let title = point.children.first { $0.local == "navLabel" }?.deepText ?? ""
            if let src = point.children.first(where: { $0.local == "content" })?.attributes["src"] {
                let (path, fragment) = split(src, base: base)
                result.append(TOCEntry(title: title, path: path, fragment: fragment, level: level))
            }
            parseNCX(point, base: base, level: level + 1, into: &result)
        }
    }

    private static func split(_ href: String, base: String) -> (String, String) {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return (resolve(parts.first ?? "", base: base), parts.count > 1 ? parts[1] : "")
    }

    /// Приводит ссылку из OPF/оглавления к пути от корня книги.
    static func resolve(_ href: String, base: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        var parts: [String] = base.isEmpty ? [] : base.split(separator: "/").map(String.init)
        for part in decoded.split(separator: "/").map(String.init) {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return parts.joined(separator: "/")
    }
}
