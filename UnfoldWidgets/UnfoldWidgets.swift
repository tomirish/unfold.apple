import SwiftUI
import WidgetKit

@main
struct UnfoldWidgets: WidgetBundle {
    var body: some Widget { CurrentBookWidget() }
}

/// The book you're on, how much is left, and Play; the large one has the next three books too.
struct CurrentBookWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CurrentBook", provider: BookProvider()) { BookWidgetView(entry: $0) }
            .configurationDisplayName("Current Book")
            .description("The book you're on, how much is left, and Play. The large one has what is up next.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}
