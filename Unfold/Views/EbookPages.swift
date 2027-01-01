import SwiftUI
import UnfoldKit
import WebKit

/// Keeps an ebook to itself: whoever made it is not known. No script of its own runs, nothing is fetched from anywhere but the
/// file, and nothing is kept once it is closed.
enum EbookGuard {
    /// Everything but the book's own files is stopped before it leaves the web view.
    private static let list = """
    [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
     {"trigger": {"url-filter": "^\(EbookFiles.scheme):"}, "action": {"type": "ignore-previous-rules"}},
     {"trigger": {"url-filter": "^data:"}, "action": {"type": "ignore-previous-rules"}}]
    """

    /// Each page says the same of itself.
    static let policy = "default-src 'none'; img-src \(EbookFiles.scheme): data:; style-src \(EbookFiles.scheme): 'unsafe-inline'; font-src \(EbookFiles.scheme): data:; form-action 'none'; base-uri 'none'"

    @MainActor static func rules() async throws -> WKContentRuleList {
        guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "ebook", encodedContentRuleList: list) else {
            throw CocoaError(.featureUnsupported)
        }
        return rules
    }

    @MainActor static func configuration(files: EbookFiles, rules: WKContentRuleList) -> WKWebViewConfiguration {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.defaultWebpagePreferences.allowsContentJavaScript = false
        setup.preferences.javaScriptCanOpenWindowsAutomatically = false
        setup.mediaTypesRequiringUserActionForPlayback = .all
        setup.userContentController.add(rules)
        setup.setURLSchemeHandler(files, forURLScheme: EbookFiles.scheme)
        #if os(iOS)
        setup.dataDetectorTypes = []
        #endif
        return setup
    }
}

/// Gives the web view the files of one ebook, and nothing else.
@MainActor
final class EbookFiles: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "unfold-ebook"
    private let book: Ebook
    private var open: Set<ObjectIdentifier> = []

    init(_ book: Ebook) { self.book = book }

    static func url(of path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "book"
        parts.path = "/" + path
        return parts.url!
    }

    static func path(of url: URL) -> String { String(url.path(percentEncoded: false).drop { $0 == "/" }) }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let id = ObjectIdentifier(task), book = book, path = Self.path(of: url)
        open.insert(id)
        Task {
            let file = await Task.detached(priority: .userInitiated) { book.file(path) }.value
            // One that was stopped meanwhile must not be answered.
            guard open.remove(id) != nil else { return }
            guard let file, let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": file.type, "Content-Length": "\(file.data.count)", "Content-Security-Policy": EbookGuard.policy, "X-Content-Type-Options": "nosniff",
            ]) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
            task.didReceive(answer)
            task.didReceive(file.data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { open.remove(ObjectIdentifier(task)) }
}

/// The pages of a chapter beside each other, one or two of them in the window.
final class EbookWebView: WKWebView {
    fileprivate(set) var laidOut = CGSize.zero
    weak var reader: EbookReader? { didSet { prepare() } }

    private func sizeMayHaveChanged() {
        guard bounds.size != laidOut, bounds.width > 0, bounds.height > 0 else { return }
        laidOut = bounds.size
        reader?.sizeChanged()
    }

    #if os(iOS)
    private func prepare() {
        scrollView.delegate = reader
        scrollView.isPagingEnabled = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        isOpaque = false
        backgroundColor = .clear
        scrollView.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        sizeMayHaveChanged()
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) { reader?.tapped(at: tap.location(in: self)) }

    func scroll(toScreen screen: Int, isMoving: Bool) {
        scrollView.setContentOffset(CGPoint(x: CGFloat(screen) * bounds.width, y: 0), animated: isMoving && !UIAccessibility.isReduceMotionEnabled)
    }

    /// The script is done a moment before its pages are here.
    func shows(screens: Int) async {
        let width = CGFloat(screens) * bounds.width, end = ContinuousClock.now + .seconds(1)
        while abs(scrollView.contentSize.width - width) > 1, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Three fingers with VoiceOver.
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard let reader, direction == .left || direction == .right else { return false }
        if direction == .left { reader.next() } else { reader.previous() }
        UIAccessibility.post(notification: .pageScrolled, argument: reader.line)
        return true
    }
    #else
    /// Nothing here moves the pages but the script.
    func shows(screens: Int) async {}

    private var pressed: CGPoint?
    private var swiped: CGFloat = 0

    private func prepare() { allowsMagnification = false }

    override func layout() {
        super.layout()
        sizeMayHaveChanged()
    }

    func scroll(toScreen screen: Int, isMoving: Bool) {
        let isMoving = isMoving && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        Task { try? await reader?.scroll(toScreen: screen, isMoving: isMoving) }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = event.clickCount == 1 ? convert(event.locationInWindow, from: nil) : nil
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        let point = convert(event.locationInWindow, from: nil)
        // Not the end of marking some text.
        if let pressed, hypot(pressed.x - point.x, pressed.y - point.y) < 4 { reader?.tapped(at: point) }
        pressed = nil
    }

    /// Two fingers turn one page, however far they go. The pages never stand between two.
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase == [] else { return }
        if event.phase == .began { swiped = 0 }
        let before = swiped
        swiped += event.scrollingDeltaX
        if abs(before) < 40, abs(swiped) >= 40 { if swiped < 0 { reader?.next() } else { reader?.previous() } }
        if event.phase == .ended || event.phase == .cancelled { swiped = 0 }
    }
    #endif
}

#if os(iOS)
extension EbookWebView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ tap: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct EbookPages: UIViewRepresentable {
    let reader: EbookReader

    func makeUIView(context: Context) -> EbookWebView { reader.view }
    func updateUIView(_ view: EbookWebView, context: Context) {}
}
#else
struct EbookPages: NSViewRepresentable {
    let reader: EbookReader

    func makeNSView(context: Context) -> EbookWebView { reader.view }
    func updateNSView(_ view: EbookWebView, context: Context) {}
}
#endif
