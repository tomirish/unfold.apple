import Foundation

/// A small XML file of a book, as a tree: its package file or its contents page. Nothing outside the file is ever fetched for
/// it, and one that defines entities of its own is refused: no book needs them there, and they can grow without end.
final class EbookXML: NSObject, XMLParserDelegate {
    final class Node {
        let name: String
        private let attributes: [String: String]
        /// Words between them are one too, with no name.
        fileprivate(set) var children: [Node] = []
        private let words: String

        fileprivate init(name: String, attributes: [String: String] = [:], words: String = "") {
            self.name = name
            self.attributes = attributes
            self.words = words
        }

        /// The attribute, whatever its prefix.
        subscript(_ name: String) -> String? { attributes[name] }

        /// All the words in it, on one line.
        var text: String { allWords.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        private var allWords: String { children.reduce(words) { $0 + $1.allWords } }

        /// Everything of this name below it, in the file's order.
        func all(_ name: String) -> [Node] { children.flatMap { ($0.name == name ? [$0] : []) + $0.all(name) } }

        func first(_ name: String) -> Node? {
            for child in children {
                if child.name == name { return child }
                if let found = child.first(name) { return found }
            }
            return nil
        }
    }

    private(set) var root: Node?
    private var open: [Node] = []
    private static let deepest = 200, largest = 20_000_000

    init(_ data: Data) {
        super.init()
        guard data.count <= Self.largest, !Self.definesEntities(data) else { return }
        let parser = Self.parser(data)
        parser.delegate = self
        if !parser.parse() { root = nil }
    }

    /// Whether a page is XML as the standard wants it.
    static func isWellFormed(_ data: Data) -> Bool { !definesEntities(data) && parser(data).parse() }

    private static func parser(_ data: Data) -> XMLParser {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        return parser
    }

    /// In UTF-16 too, where a zero stands between the letters.
    private static func definesEntities(_ data: Data) -> Bool {
        let word = "<!ENTITY"
        return [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].contains { data.range(of: word.data(using: $0)!) != nil }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard open.count < Self.deepest else { return parser.abortParsing() }
        let node = Node(name: name, attributes: Dictionary(attributes.map { ($0.split(separator: ":").last.map(String.init) ?? $0, $1) }) { first, _ in first })
        if let parent = open.last { parent.children.append(node) } else { root = node }
        open.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        open.removeLast()
    }

    func parser(_ parser: XMLParser, foundCharacters words: String) { open.last?.children.append(Node(name: "", words: words)) }
}
