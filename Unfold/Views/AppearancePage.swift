import SwiftUI
import UnfoldKit

/// The app's color and, apart from it, the icon: iOS shows a note each time the icon changes.
struct AppearancePage: View {
    @Bindable var settings: AppearanceSettings
    @Bindable var playback: PlaybackSettings
    @Environment(AppModel.self) private var app
    @Environment(\.self) private var environment
    @State private var icon = UIApplication.shared.alternateIconName

    var body: some View {
        PlainRows {
            Section {
                Samples(shades: settings.shades).listRowSeparator(.hidden)
            }
            .listSectionSeparator(.hidden, edges: .top)
            Section {
                ForEach(AppColor.allCases.filter { $0 != .own }, id: \.self) { row($0) }
                HStack {
                    // Only its own part of the row: the rest opens the system's color picker.
                    row(.own).buttonStyle(.borderless)
                    ColorPicker("Choose Your Own Color", selection: own, supportsOpacity: false).labelsHidden()
                }
            } header: {
                Text("Color")
            } footer: {
                Text("Your Own can be any color. Unfold makes it lighter or darker where needed, so it stays easy to read.")
            }
            if UIApplication.shared.supportsAlternateIcons {
                Section("App Icon") {
                    ForEach(AppColor.icons, id: \.self) { color in
                        PickRow(name: color.name, isPicked: icon == color.iconName) { pickIcon(color) } picture: {
                            Image(color == .unfold ? "Logo" : "Logo-\(color.name)").resizable()
                                .frame(width: 52, height: 52)
                                .clipShape(.rect(cornerRadius: 12))
                        }
                    }
                }
            }
            Section { Toggle("Words Under the Player's Buttons", isOn: $playback.hasButtonWords) }
        }
    }

    private func row(_ color: AppColor) -> some View {
        PickRow(name: color.name, isPicked: settings.color == color) { settings.color = color } picture: {
            Swatch(shades: color.shades ?? Shades(of: settings.own))
        }
    }

    private var own: Binding<Color> {
        Binding(get: { settings.own.color }, set: {
            let color = $0.resolve(in: environment)
            settings.pick(RGB(red: Double(color.red), green: Double(color.green), blue: Double(color.blue)))
        })
    }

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
}

/// One of the choices, with a checkmark at the one in use.
private struct PickRow<Picture: View>: View {
    let name: String
    let isPicked: Bool
    let pick: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 14) {
                picture.accessibilityHidden(true)
                Text(name)
                Spacer(minLength: 8)
                if isPicked { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Both shades of a color: some differ in one mode only.
private struct Swatch: View {
    let shades: Shades

    var body: some View {
        HStack(spacing: 0) {
            shades.light.color
            shades.dark.color
        }
        .frame(width: 30, height: 30)
        .clipShape(.circle)
    }
}

/// The color in use as it looks in each mode, side by side, or one under another when the text is large.
private struct Samples: View {
    let shades: Shades
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            sample("Light Mode", shades.light).environment(\.colorScheme, .light)
            sample("Dark Mode", shades.dark).environment(\.colorScheme, .dark)
        }
        .padding(.vertical, 8)
    }

    private func sample(_ mode: String, _ shade: RGB) -> some View {
        VStack(spacing: 8) {
            Text(mode).font(.footnote).foregroundStyle(.secondary)
            Text(shade.hex).font(.headline).foregroundStyle(.tint)
            Text("Play").font(.subheadline.weight(.semibold)).onAccent()
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(.tint, in: .capsule)
        }
        .tint(shade.color)
        .padding(14)
        .background(Color(.systemBackground), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(.quaternary) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mode), \(shade.hex)")
    }
}
