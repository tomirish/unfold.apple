import Foundation

/// An EPUB, opened for reading: its chapters in their order and its contents page. What is in them stays in the file until
/// it is asked for.
public struct Ebook: Sendable {
    /// Why it can't be shown here. Another app may still be able to.
    public enum Problem: Error, Equatable {
        case damaged, protected, fixedLayout, tooLarge

        public var reason: String {
            switch self {
            case .damaged: "This ebook can't be read. The file on your server may be damaged."
            case .protected: "This ebook is copy-protected. Only the app it was bought for can open it."
            case .fixedLayout: "This ebook has pages of a fixed size, like a picture book. AudioLibrary can't show those."
            case .tooLarge: "This ebook is too large to open here."
            }
        }
    }

    /// One file of the text.
    public struct Chapter: Sendable, Equatable {
        /// Its name in the archive.
        public let path: String
        let size: Int
    }

    /// A line of the contents page.
    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: Int
        public let title: String
        /// 0 for a part or a chapter, 1 for what belongs to that.
        public let level: Int
        /// Counted from 0.
        public let chapter: Int
        /// The place in the chapter, by its name there.
        public let mark: String?
    }

    public let chapters: [Chapter]
    public let contents: [Entry]
    let archive: ZipArchive
    private let types: [String: String]
    private let places: [String: Int]
    /// The size of all chapters before each one, and of them all at the end.
    private let sizes: [Int]

    public init(url: URL) throws(Problem) {
        do {
            try self.init(ZipArchive(url: url))
        } catch let problem as Problem {
            throw problem
        } catch ZipArchive.Problem.tooLarge {
            throw .tooLarge
        } catch ZipArchive.Problem.encrypted {
            throw .protected
        } catch {
            throw .damaged
        }
    }

    init(_ archive: ZipArchive) throws {
        try Self.refuseProtected(archive)
        guard let container = EbookXML(try archive.read("META-INF/container.xml")).root,
              let path = container.first("rootfile")?["full-path"],
              let package = EbookXML(try archive.read(path)).root else { throw Problem.damaged }
        if package.all("meta").contains(where: { $0["property"] == "rendition:layout" && $0.text == "pre-paginated" }) { throw Problem.fixedLayout }

        var items: [String: (path: String, type: String, properties: String)] = [:], types: [String: String] = [:]
        for item in package.first("manifest")?.all("item") ?? [] {
            guard let id = item["id"], let href = item["href"], let path = EbookPath(href, from: path)?.file else { continue }
            let type = item["media-type"]?.lowercased() ?? ""
            items[id] = (path, type, item["properties"] ?? "")
            types[path] = type
        }
        let spine = package.first("spine")
        var seen: Set<String> = []
        let chapters = (spine?.all("itemref") ?? []).compactMap { row -> Chapter? in
            guard let item = row["idref"].flatMap({ items[$0] }), archive.has(item.path),
                  Self.texts.contains(item.type) || Self.type(byEnding: item.path) == "application/xhtml+xml",
                  seen.insert(item.path).inserted else { return nil }
            return Chapter(path: item.path, size: archive.size(of: item.path))
        }
        guard !chapters.isEmpty else { throw Problem.damaged }
        let places = Dictionary(uniqueKeysWithValues: chapters.enumerated().map { ($1.path, $0) })

        // The contents page of EPUB 3, else the one of EPUB 2. A book may have neither.
        let nav = items.values.first { $0.properties.split(separator: " ").contains("nav") }?.path
        let ncx = spine?["toc"].flatMap { items[$0]?.path } ?? items.values.first { $0.type == "application/x-dtbncx+xml" }?.path
        func rows(_ file: String?, _ read: (EbookXML.Node) -> [EbookContents.Row]) -> [Entry] {
            guard let file, let root = (try? archive.read(file)).flatMap({ EbookXML($0).root }) else { return [] }
            return read(root).enumerated().compactMap { index, row in
                guard let target = EbookPath(row.href, from: file), let chapter = places[target.file] else { return nil }
                return Entry(id: index, title: row.title, level: row.level, chapter: chapter, mark: target.mark)
            }
        }
        let first = rows(nav, EbookContents.nav)

        self.archive = archive
        self.chapters = chapters
        self.types = types
        self.places = places
        contents = first.isEmpty ? rows(ncx, EbookContents.ncx) : first
        sizes = chapters.reduce(into: [0]) { $0.append($0.last! + max($1.size, 1)) }
    }

    private static let texts: Set = ["application/xhtml+xml", "text/html"]

    /// A font that is only scrambled, as the EPUB standard allows, protects nothing: the book is read in another one.
    private static func refuseProtected(_ archive: ZipArchive) throws {
        if archive.has("META-INF/license.lcpl") || archive.has("META-INF/sinf.xml") { throw Problem.protected }
        guard archive.has("META-INF/encryption.xml") else { return }
        let fonts: Set = ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"]
        guard let root = EbookXML(try archive.read("META-INF/encryption.xml")).root,
              root.all("EncryptedData").allSatisfy({ fonts.contains($0.first("EncryptionMethod")?["Algorithm"] ?? "") }) else { throw Problem.protected }
    }

    /// Which chapter this file is.
    public func chapter(at path: String) -> Int? { places[path] }

    /// How much of the book lies before this part of a chapter, 0 to 1.
    public func part(chapter: Int, _ part: Double) -> Double {
        guard chapters.indices.contains(chapter) else { return 0 }
        return (Double(sizes[chapter]) + Double(sizes[chapter + 1] - sizes[chapter]) * min(max(part, 0), 1)) / Double(sizes.last!)
    }

    /// A file of the book for its pages, with its type. Nil for what isn't there, and for what a page has no use for: a script say.
    public func file(_ path: String) -> (data: Data, type: String)? {
        let named = types[path].flatMap { Self.shown($0) ? $0 : nil }
        guard let type = named ?? Self.type(byEnding: path), let data = try? archive.read(path) else { return nil }
        return type == "application/xhtml+xml" || type == "text/html" ? Self.readable(data) : (data, type)
    }

    private static func shown(_ type: String) -> Bool {
        texts.contains(type) || type == "text/css" || type.hasPrefix("image/") || type.hasPrefix("font/")
            || type.hasPrefix("application/font") || type.hasPrefix("application/x-font") || type == "application/vnd.ms-opentype"
    }

    /// For what the book's own list leaves out or names wrongly.
    private static func type(byEnding path: String) -> String? {
        switch path.split(separator: ".").last?.lowercased() {
        case "xhtml", "html", "htm": "application/xhtml+xml"
        case "css": "text/css"
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "svg": "image/svg+xml"
        case "ttf": "font/ttf"
        case "otf": "font/otf"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        default: nil
        }
    }

    /// WebKit shows an error in the place of XHTML with a mistake in it, and forgives anything in HTML. There a `<title/>`
    /// would stay open to the end of the book, so it is closed first.
    private static func readable(_ data: Data) -> (Data, String) {
        if EbookXML.isWellFormed(data) { return (data, "application/xhtml+xml") }
        let text = EbookText.decoded(data)
        let closed = text.replacing(/<(a|abbr|b|big|div|em|h[1-6]|i|iframe|li|object|p|script|small|span|strong|style|sub|sup|td|textarea|th|title|u)(\s[^<>]*)?\/>/.ignoresCase()) {
            "<\($0.1)\($0.2 ?? "")></\($0.1)>"
        }
        return (Data(closed.utf8), "text/html; charset=utf-8")
    }
}

/// A link in a book, followed from the file it stands in. Nil for one that leads out of the book.
struct EbookPath: Equatable {
    let file: String
    let mark: String?

    init?(_ link: String, from base: String) {
        let parts = link.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let path = String(first).removingPercentEncoding, !path.hasPrefix("/"), !path.contains(":"), !path.contains("\\") else { return nil }
        mark = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]).removingPercentEncoding : nil
        var folders = base.split(separator: "/").map(String.init)
        if path.isEmpty {
            file = base
            return
        }
        folders = folders.dropLast()
        for part in path.split(separator: "/") where part != "." {
            if part != ".." {
                folders.append(String(part))
            } else if folders.popLast() == nil {
                return nil
            }
        }
        guard !folders.isEmpty else { return nil }
        file = folders.joined(separator: "/")
    }
}

/// The lines of a contents page, from either kind of it.
enum EbookContents {
    struct Row { let title: String, href: String, level: Int }

    static func nav(_ root: EbookXML.Node) -> [Row] {
        let navs = root.all("nav")
        let toc = navs.first { ($0["type"] ?? "").split(separator: " ").contains("toc") } ?? navs.first
        return toc?.first("ol").map { list($0, level: 0) } ?? []
    }

    private static func list(_ list: EbookXML.Node, level: Int) -> [Row] {
        list.children.filter { $0.name == "li" }.flatMap { item -> [Row] in
            let link = item.children.first { $0.name == "a" } ?? item.children.first { $0.name == "span" }?.first("a")
            // A part of the book with no page of its own gives its chapters no heading, but they stay.
            let own = row(link?.text, link?["href"], level)
            return own + item.children.filter { $0.name == "ol" }.flatMap { Self.list($0, level: own.isEmpty ? level : level + 1) }
        }
    }

    static func ncx(_ root: EbookXML.Node) -> [Row] { root.first("navMap").map { points($0, level: 0) } ?? [] }

    private static func points(_ parent: EbookXML.Node, level: Int) -> [Row] {
        parent.children.filter { $0.name == "navPoint" }.flatMap { point -> [Row] in
            let own = row(point.children.first { $0.name == "navLabel" }?.text, point.children.first { $0.name == "content" }?["src"], level)
            return own + points(point, level: own.isEmpty ? level : level + 1)
        }
    }

    private static func row(_ title: String?, _ href: String?, _ level: Int) -> [Row] {
        guard let title, !title.isEmpty, let href else { return [] }
        return [Row(title: title, href: href, level: level)]
    }
}
