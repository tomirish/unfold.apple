import Foundation
import Observation

/// Where somebody is in an ebook: a spot in the text and no page, as the pages change with the size of the text and the window.
public struct EbookPlace: Codable, Sendable, Equatable {
    /// Counted from 0.
    public let chapter: Int
    /// The letters before it in the chapter, as `EbookText` counts them.
    public let letter: Int

    public init(chapter: Int, letter: Int) {
        self.chapter = chapter
        self.letter = letter
    }
}

/// How the text of all ebooks looks on this device.
@MainActor
@Observable
public final class EbookSettings {
    public enum Font: String, CaseIterable, Sendable {
        case serif, sans, own

        public var title: String {
            switch self {
            case .serif: "Serif"
            case .sans: "Sans"
            case .own: "Book's Own"
            }
        }
    }

    public enum Pages: String, CaseIterable, Sendable {
        case automatic, paper, dark

        public var title: String { rawValue.capitalized }
    }

    /// In points, for what a book calls its usual size.
    public static let sizes: [Double] = [13, 15, 17, 19, 21, 24, 27, 31, 36]

    /// Which of the sizes.
    public var size: Int { didSet { defaults.set(size, forKey: Self.sizeKey) } }
    public var font: Font { didSet { defaults.set(font.rawValue, forKey: Self.fontKey) } }
    public var pages: Pages { didSet { defaults.set(pages.rawValue, forKey: Self.pagesKey) } }
    public var points: Double { Self.sizes[size] }

    private let defaults: UserDefaults
    private static let sizeKey = "ebookSize", fontKey = "ebookFont", pagesKey = "ebookPages"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let kept = defaults.object(forKey: Self.sizeKey) as? Int
        size = kept.flatMap { Self.sizes.indices.contains($0) ? $0 : nil } ?? 3
        font = defaults.string(forKey: Self.fontKey).flatMap(Font.init) ?? .serif
        pages = defaults.string(forKey: Self.pagesKey).flatMap(Pages.init) ?? .automatic
    }
}
