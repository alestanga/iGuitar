import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Tiny DOM-like XML tree used by the TuxGuitar and Guitar Pro X readers.
final class XMLNode {
    let name: String
    var attributes: [String: String]
    var children: [XMLNode] = []
    var text: String = ""

    init(name: String, attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    func child(_ name: String) -> XMLNode? {
        children.first { $0.name == name }
    }

    func children(named name: String) -> [XMLNode] {
        children.filter { $0.name == name }
    }

    func attribute(_ name: String) -> String? { attributes[name] }

    func intAttribute(_ name: String, default defaultValue: Int = 0) -> Int {
        attributes[name].flatMap { Int($0) } ?? defaultValue
    }

    func boolAttribute(_ name: String) -> Bool {
        attributes[name] == "true" || attributes[name] == "1"
    }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var intText: Int { Int(trimmedText) ?? 0 }

    /// Depth-first search for the first descendant with a given name.
    func firstDescendant(named name: String) -> XMLNode? {
        for child in children {
            if child.name == name { return child }
            if let found = child.firstDescendant(named: name) { return found }
        }
        return nil
    }
}

/// Parses XML data into an `XMLNode` tree.
final class XMLTreeParser: NSObject, XMLParserDelegate {
    enum XMLError: LocalizedError {
        case parseFailed(String)

        var errorDescription: String? {
            switch self {
            case .parseFailed(let message): return "XML parse error: \(message)"
            }
        }
    }

    private var root: XMLNode?
    private var stack: [XMLNode] = []
    private var parseError: Error?
    private var textBuffer = ""

    static func parse(_ data: Data) throws -> XMLNode {
        let delegate = XMLTreeParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse(), let root = delegate.root, delegate.parseError == nil else {
            let message = delegate.parseError?.localizedDescription
                ?? parser.parserError?.localizedDescription
                ?? "unknown error"
            throw XMLError.parseFailed(message)
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        let node = XMLNode(name: elementName, attributes: attributeDict)
        stack.last?.children.append(node)
        stack.append(node)
        textBuffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        guard let node = stack.popLast() else { return }
        node.text = textBuffer
        if stack.isEmpty { root = node }
        textBuffer = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}
