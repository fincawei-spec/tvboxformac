import Foundation

/// 轻量 XML 树。苹果 CMS 的 XML 接口结构简单，用 Foundation.XMLParser 足够。
public final class XMLNode {
    public let name: String
    public var attributes: [String: String]
    public var children: [XMLNode]
    public var rawText: String

    public init(name: String, attributes: [String: String] = [:], children: [XMLNode] = [], text: String = "") {
        self.name = name
        self.attributes = attributes
        self.children = children
        self.rawText = text
    }

    public var text: String {
        rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func child(_ name: String) -> XMLNode? {
        children.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func children(named name: String) -> [XMLNode] {
        children.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    public func value(_ name: String) -> String? {
        guard let node = child(name) else { return nil }
        let text = node.text
        return text.isEmpty ? nil : text
    }

    /// 按路径逐级取值，例如 ["rss", "list", "video"]。
    public func descendant(_ path: [String]) -> XMLNode? {
        var current: XMLNode? = self
        for component in path {
            current = current?.child(component)
        }
        return current
    }

    public func allDescendants(named name: String) -> [XMLNode] {
        var result: [XMLNode] = []
        if self.name.caseInsensitiveCompare(name) == .orderedSame { result.append(self) }
        for child in children {
            result.append(contentsOf: child.allDescendants(named: name))
        }
        return result
    }
}

public enum XMLDocument {
    public static func parse(_ data: Data) throws -> XMLNode {
        let delegate = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            throw TVBoxError.decoding("XML 解析失败：\(parser.parserError?.localizedDescription ?? "未知错误")")
        }
        guard let root = delegate.root else {
            throw TVBoxError.decoding("XML 没有根节点")
        }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        private var stack: [XMLNode] = []
        private var buffer = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let node = XMLNode(
                name: elementName,
                attributes: attributeDict.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            )
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                root = node
            }
            stack.append(node)
            buffer = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            buffer += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let text = String(data: CDATABlock, encoding: .utf8) {
                buffer += text
            } else {
                buffer += TextDecoder.decode(data: CDATABlock, contentType: nil)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if let node = stack.popLast() {
                node.rawText = buffer.isEmpty ? node.rawText : buffer
            }
            buffer = ""
        }
    }
}
