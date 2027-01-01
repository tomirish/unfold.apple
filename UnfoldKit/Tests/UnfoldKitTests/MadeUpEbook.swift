import Compression
import Foundation

/// An EPUB or any other zip file, made for a test. The app's tests use it too.
struct MadeUpZip {
    struct Entry {
        var name: String
        var data: Data
        var isDeflated = true
        /// What the file says its size is, where that is a lie.
        var size: Int?
        var isEncrypted = false
    }

    var entries: [Entry]

    var data: Data {
        var out = Data(), directory = Data()
        func put(_ value: Int, _ bytes: Int, in data: inout Data) { for byte in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (8 * byte))) } }
        for entry in entries {
            let packed = entry.isDeflated ? Self.deflate(entry.data) : entry.data, place = out.count, name = Data(entry.name.utf8)
            func common(in data: inout Data) {
                put(20, 2, in: &data)
                put(0x800 | (entry.isEncrypted ? 1 : 0), 2, in: &data)
                put(entry.isDeflated ? 8 : 0, 2, in: &data)
                put(0, 8, in: &data)
                put(packed.count, 4, in: &data)
                put(entry.size ?? entry.data.count, 4, in: &data)
                put(name.count, 2, in: &data)
                put(0, 2, in: &data)
            }
            put(0x0403_4B50, 4, in: &out)
            common(in: &out)
            out += name + packed
            put(0x0201_4B50, 4, in: &directory)
            put(20, 2, in: &directory)
            common(in: &directory)
            put(0, 10, in: &directory)
            put(place, 4, in: &directory)
            directory += name
        }
        let start = out.count
        out += directory
        put(0x0605_4B50, 4, in: &out)
        put(0, 4, in: &out)
        put(entries.count, 2, in: &out)
        put(entries.count, 2, in: &out)
        put(directory.count, 4, in: &out)
        put(start, 4, in: &out)
        put(0, 2, in: &out)
        return out
    }

    private static func deflate(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data([3, 0]) }
        var out = Data(count: data.count + 1000)
        let count = out.withUnsafeMutableBytes { to in
            data.withUnsafeBytes { from in
                compression_encode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, to.count, from.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return out.prefix(count)
    }
}

/// A book of made-up chapters. The names of its files say where they lie: "text/one.xhtml".
struct MadeUpEbook {
    struct Chapter {
        var file: String
        var title: String
        var body: String
        var head = ""
    }

    var chapters: [Chapter]
    /// Styles, pictures and the like, by their names.
    var files: [String: Data] = [:]
    /// What the contents page has, as an EPUB 3 `<ol>`. Nil for a line for each chapter.
    var contents: String?
    /// With the contents page of EPUB 2 and not that of EPUB 3.
    var isOld = false
    var metadata = ""
    /// Beside the package, by their full names.
    var extra: [String: Data] = [:]

    static func page(_ title: String, _ body: String, head: String = "") -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en"><head><title>\(title)</title>\(head)</head><body>\(body)</body></html>
        """
    }

    private static let types = ["css": "text/css", "png": "image/png", "jpg": "image/jpeg", "svg": "image/svg+xml", "js": "text/javascript", "ttf": "font/ttf"]

    var zip: MadeUpZip {
        let all = files.keys.sorted()
        let items = chapters.enumerated().map { #"<item id="c\#($0)" href="\#($1.file)" media-type="application/xhtml+xml"/>"# }
            + all.enumerated().map { #"<item id="f\#($0)" href="\#($1)" media-type="\#(Self.types[String($1.split(separator: ".").last!)] ?? "application/octet-stream")"/>"# }
            + [isOld ? #"<item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"# : #"<item id="toc" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#]
        let package = """
        <?xml version="1.0"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata>\(metadata)</metadata><manifest>\(items.joined())</manifest>
        <spine\(isOld ? " toc=\"toc\"" : "")>\(chapters.indices.map { #"<itemref idref="c\#($0)"/>"# }.joined())</spine></package>
        """
        let toc: String
        if isOld {
            let points = chapters.enumerated().map { #"<navPoint id="n\#($0)"><navLabel><text>\#($1.title)</text></navLabel><content src="\#($1.file)"/></navPoint>"# }
            toc = #"<?xml version="1.0"?><!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN" "http://www.daisy.org/z3986/2005/ncx-2005-1.dtd"><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>\#(points.joined())</navMap></ncx>"#
        } else {
            let lines = contents ?? "<ol>" + chapters.map { #"<li><a href="\#($0.file)">\#($0.title)</a></li>"# }.joined() + "</ol>"
            toc = Self.page("Contents", #"<nav epub:type="toc">\#(lines)</nav>"#)
        }
        let container = #"<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#
        var entries = [MadeUpZip.Entry(name: "mimetype", data: Data("application/epub+zip".utf8), isDeflated: false),
                       MadeUpZip.Entry(name: "META-INF/container.xml", data: Data(container.utf8)),
                       MadeUpZip.Entry(name: "OEBPS/content.opf", data: Data(package.utf8)),
                       MadeUpZip.Entry(name: isOld ? "OEBPS/toc.ncx" : "OEBPS/nav.xhtml", data: Data(toc.utf8))]
        entries += chapters.map { .init(name: "OEBPS/\($0.file)", data: Data(Self.page($0.title, $0.body, head: $0.head).utf8)) }
        entries += all.map { .init(name: "OEBPS/\($0)", data: files[$0]!) }
        entries += extra.sorted { $0.key < $1.key }.map { .init(name: $0.key, data: $0.value) }
        return MadeUpZip(entries: entries)
    }

    var data: Data { zip.data }
}
