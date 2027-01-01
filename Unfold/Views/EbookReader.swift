import SwiftUI
import UnfoldKit
import WebKit

/// How the pages look: what was picked, in the colors of the window's mode.
struct EbookLook: Equatable {
    var points = 19.0
    var font = EbookSettings.Font.serif
    var pages = EbookSettings.Pages.automatic
    var isDark = false
    /// "#0E779D". For links, and for what the search found.
    var accent = "#0E779D"

    private var colors: (paper: UInt32, ink: UInt32) {
        switch pages {
        case .paper: (0xF6EEDD, 0x3A2E20)
        case .dark: (0x111113, 0xE6E3DC)
        case .automatic: isDark ? (0x111113, 0xE6E3DC) : (0xFFFFFF, 0x1B1B1D)
        }
    }

    private static func hex(_ color: UInt32) -> String { String(format: "#%06X", color) }

    var paper: Color { Color(hex: colors.paper) }

    /// What holds where the book says nothing.
    var usual: String {
        """
        html { line-height: 1.5; font-family: Georgia, serif; color: \(Self.hex(colors.ink)); hyphens: auto; -webkit-hyphens: auto; orphans: 2; widows: 2; }
        a:link { color: \(accent); }
        """
    }

    /// What holds whatever the book says.
    func strict(height: Double) -> String {
        let paper = Self.hex(colors.paper), ink = Self.hex(colors.ink)
        var rules = """
        :root:root { background: \(paper) !important; -webkit-text-size-adjust: none !important; }
        :root:root body { background: none !important; }
        :root:root :is(img, svg, video) { max-width: 100% !important; max-height: \(Int(height / points * 16))px !important; object-fit: contain; break-inside: avoid; }
        :root:root pre { white-space: pre-wrap !important; overflow-wrap: anywhere; }
        ::highlight(found) { background-color: \(accent); color: \(paper); }
        """
        let face: String? = switch font {
        case .serif: "Georgia, serif"
        case .sans: "system-ui, sans-serif"
        case .own: nil
        }
        if let face { rules += ":root:root body, :root:root body :not(pre, code, kbd, samp, pre *, code *) { font-family: \(face) !important; }" }
        // Black letters a book asks for would be lost, and so would a drawing of black lines on nothing.
        if pages != .paper, pages == .dark || isDark {
            rules += """
            :root:root body, :root:root body * { color: \(ink) !important; background-color: transparent !important; }
            :root:root body :is(a:link, a:link *) { color: \(accent) !important; }
            :root:root body :is(img, svg) { background-color: #F2F0EB !important; }
            """
        }
        return rules
    }
}

extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
}

/// An ebook being read: which page of which chapter is on the screen, and the ways to another. It keeps the spot in the text and
/// finds the page for it anew whenever the window or the look of the text changes.
@MainActor
@Observable
final class EbookReader: NSObject {
    let book: Ebook
    private(set) var place: EbookPlace
    /// Pages of this chapter, and the first one on the screen, counted from 0.
    private(set) var pageCount = 1
    private(set) var page = 0
    /// Two beside each other on a wide screen.
    private(set) var perScreen = 1
    /// What stays free beside the text.
    private(set) var margin = 24.0
    /// The chapter stands on the screen. While another one comes, nothing is there.
    private(set) var isReady = false
    /// A chapter that could not be shown.
    private(set) var hasFailed = false
    /// Where links were followed from, the last one at the end.
    private(set) var waysBack: [EbookPlace] = []
    /// The spots of the marks in this chapter that the contents name.
    private var marks: [String: Int] = [:]

    var look: EbookLook { didSet { if look != oldValue { layAgain() } } }
    @ObservationIgnored let view: EbookWebView
    @ObservationIgnored private let files: EbookFiles
    /// Is told each place the reader gets to.
    @ObservationIgnored private let left: (EbookPlace) -> Void
    @ObservationIgnored private var goal = Goal.letter(0)
    @ObservationIgnored private var loading: WKNavigation?
    @ObservationIgnored private var loadingURL: URL?
    @ObservationIgnored private var laying: Task<Void, Never>?
    @ObservationIgnored private var mustLay = false
    @ObservationIgnored private var ends = 0

    private enum Goal { case letter(Int), mark(String), end, hit(Int, length: Int) }

    private static let world = WKContentWorld.world(name: "reader")

    /// `place` is where it was left.
    static func open(_ book: Ebook, at place: EbookPlace?, look: EbookLook, left: @escaping (EbookPlace) -> Void) async throws -> EbookReader {
        EbookReader(book, at: place, look: look, rules: try await EbookGuard.rules(), left: left)
    }

    private init(_ book: Ebook, at place: EbookPlace?, look: EbookLook, rules: WKContentRuleList, left: @escaping (EbookPlace) -> Void) {
        self.book = book
        self.look = look
        self.left = left
        self.place = place.flatMap { book.chapters.indices.contains($0.chapter) ? $0 : nil } ?? EbookPlace(chapter: 0, letter: 0)
        files = EbookFiles(book)
        let setup = EbookGuard.configuration(files: files, rules: rules)
        setup.userContentController.addUserScript(WKUserScript(source: EbookScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        view = EbookWebView(frame: .zero, configuration: setup)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.reader = self
        show(self.place.chapter, .letter(self.place.letter))
    }

    // MARK: What the page says

    private var lastPage: Int { min(page + perScreen, pageCount) }

    /// "Page 3 of 14 in this chapter".
    var line: String {
        lastPage > page + 1 ? "Pages \(page + 1) and \(lastPage) of \(pageCount) in this chapter" : "Page \(page + 1) of \(pageCount) in this chapter"
    }

    /// How far the book is, rounded down: only its end is 100%.
    var percent: Int { Int(book.part(chapter: place.chapter, Double(lastPage) / Double(pageCount)) * 100) }

    /// The line of the contents this page belongs to.
    var entry: Ebook.Entry? {
        book.contents.last { $0.chapter < place.chapter || $0.chapter == place.chapter && ($0.mark.map { marks[$0] ?? 0 } ?? 0) <= place.letter }
    }

    // MARK: Turning

    var hasNext: Bool { lastPage < pageCount || place.chapter + 1 < book.chapters.count }
    var hasPrevious: Bool { page > 0 || place.chapter > 0 }

    func next() {
        guard isReady, hasNext else { return }
        if lastPage < pageCount { turn(to: page + perScreen) } else { nextChapter() }
    }

    func previous() {
        guard isReady, hasPrevious else { return }
        if page > 0 { turn(to: page - perScreen) } else { previousChapter() }
    }

    /// From a swipe that goes on at the chapter's end.
    fileprivate func nextChapter() { if isReady, place.chapter + 1 < book.chapters.count { show(place.chapter + 1, .letter(0)) } }
    fileprivate func previousChapter() { if isReady, place.chapter > 0 { show(place.chapter - 1, .end) } }

    private func turn(to new: Int) {
        reached(new)
        view.scroll(toScreen: new / perScreen, isMoving: true)
    }

    /// The pages moved, by a button or a finger.
    fileprivate func reached(_ new: Int) {
        let new = min(max(new, 0), pageCount - 1) / perScreen * perScreen
        guard isReady, new != page else { return }
        page = new
        let chapter = place.chapter
        Task {
            await highlight(0, length: 0)
            guard let letter = try? await call("return reader.letterAt(page)", ["page": new]) as? Int, new == page, chapter == place.chapter, isReady else { return }
            stands(at: EbookPlace(chapter: chapter, letter: letter))
        }
    }

    /// Kept until the reader turns: a smaller window and back again is the same page.
    private func stands(at new: EbookPlace) {
        if !mustLay { goal = .letter(new.letter) }
        place = new
        left(new)
    }

    // MARK: Going elsewhere

    func go(to entry: Ebook.Entry) { show(entry.chapter, entry.mark.map(Goal.mark) ?? .letter(0)) }

    func go(to hit: EbookHit) { show(hit.place.chapter, .hit(hit.place.letter, length: hit.length)) }

    func goBack() {
        guard let back = waysBack.popLast() else { return }
        show(back.chapter, .letter(back.letter))
    }

    /// A link was tapped: to another spot in the book, or to the web.
    private func follow(_ url: URL) {
        guard url.scheme == EbookFiles.scheme else { return PDFLinks.open(url) }
        guard let chapter = book.chapter(at: EbookFiles.path(of: url)) else { return }
        waysBack.append(place)
        show(chapter, url.fragment(percentEncoded: false).map(Goal.mark) ?? .letter(0))
    }

    private func show(_ chapter: Int, _ new: Goal) {
        goal = new
        if chapter == place.chapter, isReady { return layAgain() }
        ends = chapter == place.chapter ? ends : 0
        place = EbookPlace(chapter: chapter, letter: place.chapter == chapter ? place.letter : 0)
        load()
    }

    private func load() {
        isReady = false
        let url = EbookFiles.url(of: book.chapters[place.chapter].path)
        loadingURL = url
        loading = view.load(URLRequest(url: url))
    }

    // MARK: Laying out

    /// The window has another size.
    func sizeChanged() { layAgain() }

    /// One at a time, and the last one for how things are by then.
    private func layAgain() {
        mustLay = true
        guard laying == nil, loading == nil, loadingURL != nil else { return }
        laying = Task {
            while mustLay, loading == nil {
                mustLay = false
                await lay()
            }
            laying = nil
        }
    }

    /// A wide screen has two pages. A phone on its side is wide too, and too low for them.
    static func isTwoWide(_ size: CGSize) -> Bool { size.width >= 700 && size.height >= 360 }

    /// A line is easy to read up to some 70 letters.
    static func margin(width: Double, points: Double) -> Double { max(width >= 430 ? 32 : 22, (width - points * 36) / 2).rounded() }

    private func lay() async {
        let size = view.bounds.size, chapter = place.chapter, goal = goal
        guard size.width > 0, size.height > 0 else { return }
        let perScreen = Self.isTwoWide(size) ? 2 : 1, top = 20.0, bottom = 8.0
        let margin = Self.margin(width: size.width / Double(perScreen), points: look.points)
        let wanted: [String: Any] = switch goal {
        case .letter(let letter), .hit(let letter, _): ["letter": letter]
        case .mark(let mark): ["mark": mark]
        case .end: ["isEnd": true]
        }
        let look: [String: Any] = [
            "width": size.width, "height": size.height, "perScreen": perScreen, "margin": margin, "top": top, "bottom": bottom, "zoom": look.points / 16,
            "usual": look.usual, "strict": look.strict(height: size.height - top - bottom),
            "marks": book.contents.filter { $0.chapter == chapter }.compactMap(\.mark),
        ]
        guard let found = try? await call("return await reader.lay(look, goal)", ["look": look, "goal": wanted]) as? [String: Any],
              let columns = found["columns"] as? Int, let column = found["column"] as? Int, let letter = found["letter"] as? Int else {
            // A chapter that went meanwhile says nothing of this one.
            if loading == nil, chapter == place.chapter { hasFailed = true }
            return
        }
        await view.shows(screens: (columns + perScreen - 1) / perScreen)
        guard loading == nil, chapter == place.chapter else { return }
        self.perScreen = perScreen
        self.margin = margin
        pageCount = columns
        page = column
        marks = found["marks"] as? [String: Int] ?? [:]
        if case .hit(let letter, let length) = goal { await highlight(letter, length: length) }
        stands(at: EbookPlace(chapter: chapter, letter: letter))
        isReady = true
        ends = 0
    }

    private func highlight(_ letter: Int, length: Int) async { _ = try? await call("reader.highlight(letter, length)", ["letter": letter, "length": length]) }

    @discardableResult fileprivate func call(_ script: String, _ arguments: [String: Any]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: Self.world)
    }

    /// A tap near an edge turns the page, unless it is on a link.
    func tapped(at point: CGPoint) {
        let part = point.x / max(view.bounds.width, 1)
        guard isReady, part < 0.25 || part > 0.75 else { return }
        Task {
            guard (try? await call("return reader.isLink(x, y)", ["x": point.x, "y": point.y])) as? Bool == false else { return }
            if part < 0.25 { previous() } else { next() }
        }
    }
}

extension EbookReader: WKNavigationDelegate, WKUIDelegate {
    /// Only what the reader itself loads is shown. All else is a link that somebody tapped, or nothing.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.allowsContentJavaScript = false
        if action.navigationType == .other, action.targetFrame?.isMainFrame == true, let url = action.request.url, url == loadingURL, loading != nil { return (.allow, preferences) }
        if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame, let url = action.request.url { follow(url) }
        return (.cancel, preferences)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === loading else { return }
        loading = nil
        layAgain()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed(navigation) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed(navigation) }

    private func failed(_ navigation: WKNavigation?) {
        guard navigation === loading else { return }
        loading = nil
        hasFailed = true
    }

    /// The system ends the pages' process when memory is short. A chapter that ends it each time is no good.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ends += 1
        guard ends < 3 else { return hasFailed = true }
        goal = .letter(place.letter)
        load()
    }
}

#if os(macOS)
extension EbookReader {
    func scroll(toScreen screen: Int, isMoving: Bool) async throws { try await call("reader.scroll(screen, isMoving)", ["screen": screen, "isMoving": isMoving]) }
}
#else
/// The pages follow the finger. At the end of a chapter a swipe goes on into the next one.
extension EbookReader: UIScrollViewDelegate {
    func scrollViewWillEndDragging(_ scroll: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
        let x = scroll.contentOffset.x, last = scroll.contentSize.width - scroll.bounds.width
        func goesOn(_ beyond: CGFloat, _ speed: CGFloat) -> Bool { beyond > 50 || beyond > 4 && speed > 0.2 }
        if goesOn(x - last, velocity.x) {
            nextChapter()
        } else if goesOn(-x, -velocity.x) {
            previousChapter()
        } else {
            settled(at: target.pointee.x)
        }
    }

    func scrollViewDidEndDecelerating(_ scroll: UIScrollView) { settled(at: scroll.contentOffset.x) }

    private func settled(at x: CGFloat) {
        guard laying == nil, view.bounds.width > 0 else { return }
        reached(Int((x / view.bounds.width).rounded()) * perScreen)
    }
}
#endif
