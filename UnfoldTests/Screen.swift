import Testing
import UIKit
import Vision

/// The words that can be read on a page, for the tests that look at one. SwiftUI's list for VoiceOver is
/// empty in these tests, so the letters are recognized in a picture, and now and then one is read wrong.
/// Compare the values behind a page first, and use this for what only the page can show.
struct Screen {
    let text: String

    init(text: String) { self.text = text }

    @MainActor init(_ window: UIWindow) throws { text = try Self.lines(of: window).map(\.text).joined(separator: "\n") }

    /// Each line that is read, with where it is in the window.
    @MainActor static func lines(of window: UIWindow) throws -> [(text: String, place: CGRect)] {
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let reading = VNRecognizeTextRequest()
        reading.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try #require(picture.cgImage)).perform([reading])
        return (reading.results ?? []).compactMap { line in
            line.topCandidates(1).first.map { ($0.string, VNImageRectForNormalizedRect(line.boundingBox, Int(window.bounds.width), Int(window.bounds.height))) }
        }
    }

    /// Allows for what recognition gets wrong, all of it seen in a test of a right page: a space that is
    /// lost, a line that breaks elsewhere, a zero read as the letter O, a capital S as a
    /// small one, and the dot between two words read as
    /// a bullet or a full stop. A number has to be the whole
    /// number: "1 of 4" is not on a page that says "11 of 4".
    func says(_ wanted: String, inAnyCase: Bool = false) -> Bool {
        guard let first = wanted.first, let last = wanted.last else { return false }
        var pattern = wanted.map { letter in
            if letter.isWhitespace { return #"\s*"# }
            if letter == "·" { return "[·•.∙⋅・]" }
            if letter == "S" { return "[Ss]" }
            return letter == "0" || letter == "O" ? "[0O]" : NSRegularExpression.escapedPattern(for: String(letter))
        }.joined()
        if first.isNumber { pattern = #"(?<![\dO]|\d[.,:])"# + pattern }
        if last.isNumber { pattern += #"(?![\dO]|[.,:]\d)"# }
        return text.range(of: pattern, options: inAnyCase ? [.regularExpression, .caseInsensitive] : .regularExpression) != nil
    }
}

/// Looks at a window until it says all of this, for ten seconds at most. `not` must not be there, nor come
/// in the second after; a page that shows nothing would pass that alone, so something to find is needed too.
/// `headers` are found in capitals too, as some versions of iOS write them.
@MainActor func expect(_ window: UIWindow, says wanted: [String], headers: [String] = [], not unwanted: [String] = [],
                       _ comment: Comment? = nil, at place: SourceLocation = #_sourceLocation) async throws {
    #expect(!wanted.isEmpty, "nothing to look for", sourceLocation: place)
    func problems(_ screen: Screen) -> [String] {
        wanted.filter { !screen.says($0) }.map { "no \"\($0)\"" } + headers.filter { !screen.says($0, inAnyCase: true) }.map { "no \"\($0)\"" }
            + unwanted.filter { screen.says($0) }.map { "still \"\($0)\"" }
    }
    let end = ContinuousClock.now + .seconds(10)
    var screen = try Screen(window)
    while !problems(screen).isEmpty, ContinuousClock.now < end {
        try await Task.sleep(for: .milliseconds(100))
        screen = try Screen(window)
    }
    if problems(screen).isEmpty, !unwanted.isEmpty {
        try await Task.sleep(for: .seconds(1))
        screen = try Screen(window)
    }
    let found = problems(screen)
    #expect(found.isEmpty, "\(comment.map { "\($0): " } ?? "")\(found.joined(separator: ", ")) in:\n\(screen.text)", sourceLocation: place)
}

extension UINavigationBar {
    /// The names of its buttons, from the left.
    var buttonNames: [String] {
        guard let item = topItem else { return [] }
        return (item.leadingItemGroups + item.trailingItemGroups + [item.pinnedTrailingGroup].compactMap(\.self)).flatMap(\.barButtonItems).compactMap { $0.accessibilityLabel ?? $0.title }
    }
}

/// Waits until something is so, for ten seconds at most.
@MainActor func becomes(_ isSo: () -> Bool) async throws -> Bool {
    let end = ContinuousClock.now + .seconds(10)
    while !isSo(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
    return isSo()
}

extension UIWindow {
    /// The size of a closed phone, also where the simulator is an open one: the page is another there.
    func closed() {
        guard traitCollection.horizontalSizeClass == .regular else { return }
        frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        traitOverrides.horizontalSizeClass = .compact
    }

    /// An open Duo's, whatever the simulator is.
    func open() {
        frame = CGRect(x: 0, y: 0, width: 960, height: 690)
        traitOverrides.horizontalSizeClass = .regular
        traitOverrides.verticalSizeClass = .regular
    }
}

/// The reader forgives a misreading, and never a wrong number.
@MainActor
struct ScreenTests {
    @Test(arguments: [("1 h 23 m", "1h 23 m\nListened"), ("0 of 4", "8 h 37 min left\nO of 4\nFinished"),
                      ("after a longer break", "Goes back further after a\nlonger break"), ("Turn Off", "TurnOff"),
                      ("#0E779D", "Light Mode\n#OE779D"), ("10 h", "Book n1\n1O h"), ("1.5", "1.5x -"), ("Book 1", "Book 1\n0 h"),
                      ("On the Way", "0n the Way"), ("Sync", "O sync O All on your server"), ("Book n1 · 8 h", "Book n1 • 8 h"), ("Book n1 · 8 h", "Book n1. 8h")])
    func aMisreadingIsForgiven(wanted: String, read: String) {
        #expect(Screen(text: read).says(wanted))
    }

    @Test(arguments: [("0 of 4", "1 of 4"), ("1 of 4", "11 of 4"), ("1 of 4", "1 of 5"), ("10 h", "110 h"), ("10 h", "1.10 h"),
                      ("10 h", "Book n1\n0 h"), ("38 h 37 m", "38 h 31 m"), ("1 h 23 m", "1 h 28 m"), ("3 days", "13 days"),
                      ("1:02:03", "11:02:03"), ("1:02:03", "1:02:030"), ("1.5", "1.55"), ("1.5", "11.5"), ("Next 3", "Next 30"),
                      ("30 minutes", "3 minutes"), ("Turn Off", "Turn On"), ("Turn Off", ""), ("Book n1 · 8 h", "Book n1 8 h")])
    func aWrongTextIsNot(wanted: String, read: String) {
        #expect(!Screen(text: read).says(wanted))
    }

    @Test func headersMayBeInCapitals() {
        #expect(Screen(text: "AT NIGHT").says("At Night", inAnyCase: true) && !Screen(text: "AT NIGHT").says("At Night"))
    }

    /// The same with letters that were really drawn and really read.
    @Test func aDrawnNumberIsReadAsItIs() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), label = UILabel()
        label.text = "1 of 4 finished, 38 h 37 m left"
        label.textAlignment = .center
        label.numberOfLines = 0
        label.backgroundColor = .white
        label.textColor = .black
        window.rootViewController = UIViewController()
        window.rootViewController?.view = label
        window.isHidden = false
        defer { window.isHidden = true }
        let screen = try Screen(window)
        #expect(screen.says("1 of 4") && screen.says("38 h 37 m"), "\(screen.text)")
        #expect(!screen.says("0 of 4") && !screen.says("11 of 4") && !screen.says("38 h 31 m"), "\(screen.text)")
    }
}
