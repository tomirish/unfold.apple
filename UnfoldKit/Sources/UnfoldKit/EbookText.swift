import Foundation

/// The words of a chapter, for the search. A place in it is the number of letters before it, without the spaces, and a picture
/// counts as one letter: the script of the pages (`EbookScript`) counts the same way, so both mean the same spot.
struct EbookText {
    /// UTF-16, every run of spaces as one.
    private(set) var letters: [UInt16] = []
    /// The place of each of them.
    private(set) var places: [Int] = []
    private var place = 0

    /// A reader for any page, also one with mistakes in it.
    init(page: Data) {
        let bytes = Array(Self.decoded(page).utf8)
        letters.reserveCapacity(bytes.count / 2)
        places.reserveCapacity(bytes.count / 2)
        var at = Self.startOfBody(bytes), end = at
        func flush() { if end > at { add(String(decoding: bytes[at..<end], as: UTF8.self)) } }
        while end < bytes.count {
            guard bytes[end] == UInt8(ascii: "<"), end + 1 < bytes.count else {
                end += 1
                continue
            }
            let next = bytes[end + 1]
            if next == UInt8(ascii: "!") || next == UInt8(ascii: "?") {
                flush()
                if Self.starts(bytes, end, "<!--") {
                    end = Self.after(bytes, end + 4, "-->")
                } else if Self.starts(bytes, end, "<![CDATA[") {
                    let last = Self.after(bytes, end + 9, "]]>")
                    addPlain(String(decoding: bytes[(end + 9)..<max(end + 9, last - 3)], as: UTF8.self))
                    end = last
                } else {
                    end = Self.after(bytes, end, ">")
                }
                at = end
            } else if next == UInt8(ascii: "/") || Self.isLetter(next) {
                flush()
                let tag = Self.tag(bytes, end)
                end = tag.end
                if !tag.isClosing, tag.name == "img" || tag.name == "svg" { addPicture() }
                if !tag.isClosing, !tag.isEmpty, ["script", "style", "svg"].contains(tag.name) { end = Self.afterElement(bytes, end, tag.name) }
                if Self.blocks.contains(tag.name) { addSpace() }
                at = end
                if tag.isClosing, tag.name == "body" { return }
            } else {
                end += 1
            }
        }
        flush()
    }

    private mutating func add(_ text: String) {
        addPlain(text.contains("&") ? Self.withoutEntities(text) : text)
    }

    private mutating func addPlain(_ text: String) {
        for letter in text.utf16 {
            // Those of HTML: the script counts all others.
            if letter == 32 || (9...10).contains(letter) || (12...13).contains(letter) {
                addSpace()
            } else {
                // A place where a word may be parted is counted, and is no letter to look for.
                if letter != 0xAD { append(letter) }
                place += 1
            }
        }
    }

    private mutating func addPicture() {
        addSpace()
        place += 1
    }

    private mutating func addSpace() { if let last = letters.last, last != 32 { append(32) } }

    private mutating func append(_ letter: UInt16) {
        letters.append(letter)
        places.append(place)
    }

    private static let blocks: Set = ["address", "article", "aside", "blockquote", "br", "dd", "div", "dl", "dt", "figcaption", "figure", "footer",
                                      "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li", "ol", "p", "pre", "section", "table", "td", "th", "tr", "ul"]

    // MARK: Tags

    private static func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte & 0xDF) }

    private static func starts(_ bytes: [UInt8], _ at: Int, _ word: StaticString) -> Bool {
        let length = word.utf8CodeUnitCount
        guard at + length <= bytes.count else { return false }
        return (0..<length).allSatisfy { bytes[at + $0] == word.utf8Start[$0] }
    }

    /// Where the text goes on after this word, or the end.
    private static func after(_ bytes: [UInt8], _ at: Int, _ word: StaticString) -> Int {
        var at = at
        while at < bytes.count {
            if starts(bytes, at, word) { return at + word.utf8CodeUnitCount }
            at += 1
        }
        return bytes.count
    }

    /// The name without its prefix, in small letters. A `>` in quotes is no end.
    private static func tag(_ bytes: [UInt8], _ start: Int) -> (name: String, isClosing: Bool, isEmpty: Bool, end: Int) {
        let isClosing = bytes[start + 1] == UInt8(ascii: "/")
        var at = start + (isClosing ? 2 : 1), name: [UInt8] = []
        while at < bytes.count, bytes[at] > 32, bytes[at] != UInt8(ascii: ">"), bytes[at] != UInt8(ascii: "/") {
            if bytes[at] == UInt8(ascii: ":") { name = [] } else { name.append(bytes[at]) }
            at += 1
        }
        var quote: UInt8?
        while at < bytes.count, quote != nil || bytes[at] != UInt8(ascii: ">") {
            if bytes[at] == quote {
                quote = nil
            } else if quote == nil, bytes[at] == UInt8(ascii: "\"") || bytes[at] == UInt8(ascii: "'") {
                quote = bytes[at]
            }
            at += 1
        }
        return (String(decoding: name, as: UTF8.self).lowercased(), isClosing, bytes[at - 1] == UInt8(ascii: "/"), min(at + 1, bytes.count))
    }

    private static func afterElement(_ bytes: [UInt8], _ start: Int, _ name: String) -> Int {
        var at = start
        while at + 1 < bytes.count {
            if bytes[at] == UInt8(ascii: "<"), bytes[at + 1] == UInt8(ascii: "/") {
                let tag = tag(bytes, at)
                if tag.name == name { return tag.end }
            }
            at += 1
        }
        return bytes.count
    }

    /// The head has words too, which no page shows.
    private static func startOfBody(_ bytes: [UInt8]) -> Int {
        var at = 0
        while at + 1 < bytes.count {
            if starts(bytes, at, "<!--") {
                at = after(bytes, at + 4, "-->")
                continue
            }
            if bytes[at] == UInt8(ascii: "<"), isLetter(bytes[at + 1]) {
                let tag = tag(bytes, at)
                if tag.name == "body" { return tag.end }
                at = tag.end
                continue
            }
            at += 1
        }
        return 0
    }

    // MARK: Letters

    /// By its first bytes, then by what it says, then as UTF-8, and as the old Windows letters where it is not that.
    static func decoded(_ page: Data) -> String {
        if page.starts(with: [0xFF, 0xFE]) || page.starts(with: [0xFE, 0xFF]) { return String(data: page, encoding: .utf16) ?? "" }
        if let text = String(data: page, encoding: .utf8) { return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text }
        return String(data: page, encoding: .windowsCP1252) ?? String(data: page, encoding: .isoLatin1) ?? ""
    }

    private static func withoutEntities(_ text: String) -> String {
        text.replacing(/&(#[0-9]{1,7}|#[xX][0-9A-Fa-f]{1,6}|[A-Za-z]{2,8}[0-9]{0,2});/) { found in
            let name = found.output.1
            guard name.hasPrefix("#") else { return names[String(name)] ?? String(found.output.0) }
            let digits = name.dropFirst()
            let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(found.output.0)
        }
    }

    private static let names: [String: String] = {
        // The names of 160 to 255, in their order.
        let latin = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil \
        sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute \
        Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc \
        atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide \
        oslash ugrave uacute ucirc uuml yacute thorn yuml
        """.split(separator: " ")
        var names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "OElig": "\u{152}", "oelig": "\u{153}", "Scaron": "\u{160}",
                     "scaron": "\u{161}", "Yuml": "\u{178}", "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}",
                     "zwj": "\u{200D}", "ndash": "\u{2013}", "mdash": "\u{2014}", "lsquo": "\u{2018}", "rsquo": "\u{2019}", "sbquo": "\u{201A}",
                     "ldquo": "\u{201C}", "rdquo": "\u{201D}", "bdquo": "\u{201E}", "dagger": "\u{2020}", "Dagger": "\u{2021}", "bull": "\u{2022}",
                     "hellip": "\u{2026}", "permil": "\u{2030}", "prime": "\u{2032}", "Prime": "\u{2033}", "lsaquo": "\u{2039}", "rsaquo": "\u{203A}",
                     "euro": "\u{20AC}", "trade": "\u{2122}", "larr": "\u{2190}", "rarr": "\u{2192}", "minus": "\u{2212}"]
        for (code, name) in zip(160..., latin) { names[String(name)] = String(Character(Unicode.Scalar(UInt8(code)))) }
        return names
    }()
}

/// Something found in an ebook.
public struct EbookHit: Sendable, Equatable, Identifiable {
    public let id: Int
    public let place: EbookPlace
    /// How far it goes, counted as places are.
    public let length: Int
    /// What stands around it.
    public let before: String, words: String, after: String
}

extension Ebook {
    /// A search ends here: nobody reads on, and a single letter is found everywhere.
    public static let mostHits = 300

    /// All chapters in their order, those of each as soon as they are known.
    public func hits(for words: String) -> AsyncStream<[EbookHit]> {
        let wanted = Self.plain(Array(words.split(whereSeparator: \.isWhitespace).joined(separator: " ").utf16))
        return AsyncStream { stream in
            let work = Task.detached(priority: .userInitiated) {
                var count = 0
                for (index, chapter) in chapters.enumerated() where !wanted.isEmpty && count < Self.mostHits {
                    guard !Task.isCancelled, let page = try? archive.read(chapter.path) else { continue }
                    let found = Self.hits(for: wanted, in: EbookText(page: page), chapter: index, from: count)
                    count += found.count
                    if !found.isEmpty { stream.yield(found) }
                }
                stream.finish()
            }
            stream.onTermination = { _ in work.cancel() }
        }
    }

    static func hits(for wanted: String, in text: EbookText, chapter: Int, from first: Int = 0) -> [EbookHit] {
        let plain = plain(text.letters) as NSString
        var found: [EbookHit] = [], at = 0
        while first + found.count < mostHits {
            let range = plain.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: at, length: plain.length - at))
            guard range.location != NSNotFound, range.length > 0 else { break }
            let end = range.location + range.length
            at = end
            let place = text.places[range.location], last = text.places[end - 1]
            func words(_ from: Int, _ to: Int) -> String { String(decoding: text.letters[from..<to], as: UTF16.self) }
            // Whole words around it.
            var start = max(0, range.location - 40), stop = min(text.letters.count, end + 60)
            while start > 0, start < range.location, text.letters[start - 1] != 32 { start += 1 }
            while stop < text.letters.count, stop > end, text.letters[stop] != 32 { stop -= 1 }
            found.append(EbookHit(id: first + found.count, place: EbookPlace(chapter: chapter, letter: place), length: last - place + 1,
                                  before: words(start, range.location), words: words(range.location, end), after: words(end, stop)))
        }
        return found
    }

    /// Typed quotes find printed ones, and a fixed space is a space. Nothing gets longer or shorter by it.
    private static func plain(_ letters: [UInt16]) -> String {
        String(decoding: letters.map { letter -> UInt16 in
            switch letter {
            case 0x2018, 0x2019: 39
            case 0x201C, 0x201D: 34
            case 0xA0: 32
            default: letter
            }
        }, as: UTF16.self)
    }
}
