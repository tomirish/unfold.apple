import PDFKit
import SwiftUI
import UnfoldKit

/// The pages of a PDF: two beside each other in a window that lies on its side and is no phone, else one below the
/// other. It begins at `start` and tells each page it gets to.
struct PDFPages {
    let document: PDFDocument
    let start: Int
    let tools: PDFTools
    let left: (Int) -> Void

    @MainActor static func isTwoWide(in size: CGSize) -> Bool { size.width > size.height && size.height >= 440 }

    @MainActor private func made(for coordinator: PDFLinks) -> FittedPDFView {
        let view = FittedPDFView()
        view.backgroundColor = .clear
        view.delegate = coordinator
        view.show(document, at: start, left: left)
        tools.view = view
        return view
    }

    func makeCoordinator() -> PDFLinks { PDFLinks() }
}

#if canImport(UIKit)
extension PDFPages: UIViewRepresentable {
    func makeUIView(context: Context) -> FittedPDFView {
        let view = made(for: context.coordinator)
        view.isFindInteractionEnabled = true
        return view
    }

    func updateUIView(_ view: FittedPDFView, context: Context) {}
}
#else
extension PDFPages: NSViewRepresentable {
    func makeNSView(context: Context) -> FittedPDFView { made(for: context.coordinator) }

    func updateNSView(_ view: FittedPDFView, context: Context) {}
}
#endif

/// A link in a PDF opens when it is tapped, and only a web address: a file can name any other kind.
final class PDFLinks: NSObject, PDFViewDelegate {
    static func mayOpen(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) && url.host() != nil }

    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        // A tap comes on the main thread.
        MainActor.assumeIsolated { Self.open(url) }
    }

    @MainActor static func open(_ url: URL) {
        guard mayOpen(url) else { return }
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }
}

/// Fits its pages into the window: again when that turns, folds or unfolds, at the same page.
final class FittedPDFView: PDFView {
    private var left: ((Int) -> Void)?
    private var page = 0
    private var fittedSize = CGSize.zero

    func show(_ document: PDFDocument, at page: Int, left: @escaping (Int) -> Void) {
        self.document = document
        self.page = min(max(page, 0), max(document.pageCount - 1, 0))
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: self)
        self.left = left
    }

    #if canImport(UIKit)
    override func layoutSubviews() {
        super.layoutSubviews()
        fit()
    }
    #else
    override func layout() {
        super.layout()
        fit()
    }
    #endif

    private func fit() {
        guard let document, let shown = document.page(at: page), bounds.width > 0, bounds.height > 0, bounds.size != fittedSize else { return }
        let here = page
        fittedSize = .zero
        let isTwoWide = PDFPages.isTwoWide(in: bounds.size)
        displayMode = isTwoWide ? .twoUpContinuous : .singlePageContinuous
        layoutDocumentView()
        var scale = scaleFactorForSizeToFit
        if isTwoWide {
            // Both whole pages and nothing of the next: their width alone would leave their feet below the window.
            let margins = pageBreakMargins.top + pageBreakMargins.bottom
            let box = shown.bounds(for: displayBox), height = shown.rotation % 180 == 0 ? box.height : box.width
            scale = min(scale, bounds.height / max(height + margins, 1))
        }
        guard scale > 0 else { return }
        minScaleFactor = scale
        maxScaleFactor = max(scale * 8, 4)
        scaleFactor = scale
        go(to: shown)
        page = here
        fittedSize = bounds.size
    }

    /// Only what the reader does: while the pages are fitted others go by.
    @objc private func pageChanged() {
        guard bounds.size == fittedSize, let now = currentPage, let index = document?.index(for: now), index != page else { return }
        // Of two beside each other the first counts as the current one, also when the second was come to.
        if displayMode == .twoUpContinuous, index / 2 == page / 2 { return }
        page = index
        left?(index)
    }
}

/// What the buttons around the pages do with them.
@MainActor
@Observable
final class PDFTools {
    @ObservationIgnored fileprivate(set) weak var view: FittedPDFView?

    #if canImport(UIKit)
    /// The system's own search, with its count and its arrows.
    func search() {
        view?.findInteraction.presentFindNavigator(showingReplace: false)
        guard !isSearching else { return }
        isSearching = true
        // PDFKit keeps the end of a search to itself.
        Task {
            repeat { try? await Task.sleep(for: .milliseconds(200)) } while view?.findInteraction.isFindNavigatorVisible == true
            isSearching = false
        }
    }

    /// The search field stands at the foot of the window, where the small player is.
    private(set) var isSearching = false
    #endif
}

#if os(macOS)
/// The Mac's PDF view has no search of its own.
@MainActor
@Observable
final class PDFSearch: NSObject, PDFDocumentDelegate {
    private(set) var found: [PDFSelection] = []
    private(set) var index = 0
    private var tools: PDFTools?

    func look(for words: String, with tools: PDFTools) {
        self.tools = tools
        guard let view = tools.view, let document = view.document else { return }
        document.cancelFindString()
        found = []
        index = 0
        view.highlightedSelections = nil
        document.delegate = self
        if words.count > 1 { document.beginFindString(words, withOptions: .caseInsensitive) }
    }

    func next() {
        guard !found.isEmpty else { return }
        index = (index + 1) % found.count
        show()
    }

    nonisolated func didMatchString(_ instance: PDFSelection) {
        nonisolated(unsafe) let match = instance
        // PDFKit calls this where the search was begun.
        MainActor.assumeIsolated {
            found.append(match)
            tools?.view?.highlightedSelections = found
            if found.count == 1 { show() }
        }
    }

    private func show() {
        tools?.view?.setCurrentSelection(found[index], animate: false)
        tools?.view?.scrollSelectionToVisible(nil)
    }
}
#endif
