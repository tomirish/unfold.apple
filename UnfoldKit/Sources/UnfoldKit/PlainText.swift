import Foundation

/// Book descriptions often come from shops and catalogues as HTML. This is their text: a paragraph
/// or a break becomes a new line, other tags go, and `&amp;` reads as &.
public enum PlainText {
    public static func from(html: String) -> String {
        // A tag starts with a letter, a slash or !, so "a < b" stays as written.
        let hasTags = html.firstMatch(of: /<[\/!]?[A-Za-z\-][^>]*>/) != nil
        var text = html
        if hasTags {
            // Line ends inside HTML are only spaces.
            text = text.replacing(/\s+/, with: " ")
                .replacing(/<(script|style)\b.*?<\/\1>/.ignoresCase(), with: "")
                .replacing(/<br\s*\/?>\s*/.ignoresCase(), with: "\n")
                .replacing(/<li\b[^>]*>\s*/.ignoresCase(), with: "\n• ")
                .replacing(/\s*<\/?(p|div|h[1-6]|ul|ol|blockquote)\b[^>]*>\s*/.ignoresCase(), with: "\n\n")
                .replacing(/<[\/!]?[A-Za-z\-][^>]*>/, with: "")
        }
        text = text.replacing(/&(#[0-9]{1,7}|#[xX][0-9A-Fa-f]{1,6}|[A-Za-z]{2,8});/) { found in
            character(String(found.output.1)) ?? String(found.output.0)
        }
        return text.replacing(/[ \t\u{A0}]*\n[ \t\u{A0}]*/, with: "\n").replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func character(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let code = digits.first?.lowercased() == "x" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        return names[name]
    }

    private static let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "hellip": "…",
                                "mdash": "\u{2014}", "ndash": "\u{2013}", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
                                "bull": "•", "middot": "·", "eacute": "é", "egrave": "è", "agrave": "à", "ccedil": "ç",
                                "ouml": "ö", "uuml": "ü", "auml": "ä", "ntilde": "ñ", "copy": "©", "reg": "®", "trade": "™"]
}
