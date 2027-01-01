import SwiftUI
import UnfoldKit

/// The app's color and, apart from it, the icon: iOS shows a note each time the icon changes.
struct AppearancePage: View {
    @Bindable var settings: AppearanceSettings
    @Bindable var playback: PlaybackSettings
    @Environment(\.self) private var environment
    #if os(iOS)
    @Environment(AppModel.self) private var app
    @State private var isChoosingOwn = false
    @State private var icon = UIApplication.shared.alternateIconName
    #endif

    var body: some View {
        SettingsCards {
            Section("Color") {
                PickGrid(columns: 4) {
                    ForEach(AppColor.allCases, id: \.self) { color in
                        Pick(name: color.name, isPicked: settings.color == color) {
                            settings.color = color
                            #if os(iOS)
                            if color == .own { isChoosingOwn = true }
                            #endif
                        } picture: { Swatch(shades: color.shades).padding(4).overlay { if settings.color == color { Circle().stroke(.tint, lineWidth: 3) } } }
                    }
                }
                #if os(macOS)
                if settings.color == .own { ColorPicker("Your Own Color", selection: own, supportsOpacity: false) }
                #endif
            }
            #if os(iOS)
            if UIApplication.shared.supportsAlternateIcons {
                Section("App Icon") {
                    PickGrid(columns: 3) {
                        ForEach(AppColor.icons, id: \.self) { color in
                            Pick(name: color.name, isPicked: icon == color.iconName) { pickIcon(color) } picture: {
                                Image(color == .unfold ? "Logo" : "Logo-\(color.name)").resizable().scaledToFit()
                                    .frame(width: 56)
                                    .clipShape(.rect(cornerRadius: 13))
                                    .padding(4)
                                    .overlay { if icon == color.iconName { RoundedRectangle(cornerRadius: 17).stroke(.tint, lineWidth: 3) } }
                            }
                        }
                    }
                }
            }
            #endif
            Section { Toggle("Words Under the Player's Buttons", isOn: $playback.hasButtonWords) }
        }
        #if os(iOS)
        .sheet(isPresented: $isChoosingOwn) {
            ColorChooser(color: own) { isChoosingOwn = false }.presentationDetents([.medium, .large]).ignoresSafeArea()
        }
        #endif
    }

    private var own: Binding<Color> {
        Binding(get: { settings.own.color }, set: {
            let color = $0.resolve(in: environment)
            settings.pick(RGB(red: Double(color.red), green: Double(color.green), blue: Double(color.blue)))
        })
    }

    #if os(iOS)
    private func pickIcon(_ color: AppColor) {
        guard icon != color.iconName else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(color.iconName)
            } catch {
                app.problem = "Couldn't change the icon. Try again."
            }
            icon = UIApplication.shared.alternateIconName
        }
    }
    #endif
}

/// The choices beside each other in one row of a card. At the largest text there are two, so that a name has room.
private struct PickGrid<Picks: View>: View {
    let columns: Int
    @ViewBuilder let picks: Picks
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: type.isAccessibilitySize ? 2 : columns), spacing: 14) { picks }
            .padding(.vertical, 6)
    }
}

/// One of the choices: its picture, which has a ring when it is the one in use, and its name.
private struct Pick<Picture: View>: View {
    let name: String
    let isPicked: Bool
    let pick: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 5) {
                picture.accessibilityHidden(true)
                Text(name).font(.caption).fontWeight(isPicked ? .semibold : .regular)
                    .foregroundStyle(isPicked ? .primary : .secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        // Each has only its own part of the row.
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Both shades of a color: some differ in one mode only. Your own can be any.
private struct Swatch: View {
    let shades: Shades?

    var body: some View {
        Group {
            if let shades {
                HStack(spacing: 0) {
                    shades.light.color
                    shades.dark.color
                }
            } else {
                AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .pink, .red], center: .center)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(.circle)
    }
}

#if os(iOS)
/// The system's picker for any color. `ColorPicker` is a button of its own, with no way to pick the color it has already.
private struct ColorChooser: UIViewControllerRepresentable {
    @Binding var color: Color
    let close: () -> Void

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let chooser = UIColorPickerViewController()
        chooser.title = "Your Own Color"
        chooser.supportsAlpha = false
        chooser.selectedColor = UIColor(color)
        chooser.delegate = context.coordinator
        return chooser
    }

    func updateUIViewController(_ chooser: UIColorPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(of: self) }

    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        private let chooser: ColorChooser
        init(of chooser: ColorChooser) { self.chooser = chooser }

        func colorPickerViewController(_ controller: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) { chooser.color = Color(uiColor: color) }
        func colorPickerViewControllerDidFinish(_ controller: UIColorPickerViewController) { chooser.close() }
    }
}
#endif
