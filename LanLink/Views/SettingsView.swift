import SwiftUI
import UniformTypeIdentifiers

/// Settings (⌘,): General and Appearance.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettingsView()
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
        }
        .frame(width: 500)
    }
}

private struct GeneralSettingsView: View {
    @Environment(Updater.self) private var updater
    @State private var loginItem = LoginItem()

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "LanLink \(short) (\(build))"
    }

    var body: some View {
        @Bindable var updater = updater

        Form {
            Section {
                HStack(spacing: 14) {
                    AppIconView(size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(version).font(.headline)
                        Text("Private messages on your local network.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { loginItem.isEnabled },
                                                      set: { loginItem.setEnabled($0) }))
                if loginItem.requiresApproval {
                    Button("Allow in System Settings…") { loginItem.openSystemSettings() }
                }
                if let error = loginItem.errorText {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
                    .disabled(!updater.isConfigured)
                LabeledContent("Updates") {
                    Button("Check Now") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
            } footer: {
                if !updater.isConfigured {
                    Text("Updates are off in this build.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem.refresh() }
    }
}

private struct AppearanceSettingsView: View {
    @Environment(ThemeManager.self) private var theme
    @State private var showingImagePicker = false

    var body: some View {
        @Bindable var theme = theme

        Form {
            Section {
                Picker("Appearance", selection: $theme.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                LabeledContent("Accent colour") {
                    HStack(spacing: 8) {
                        ForEach(AccentTheme.allCases) { accent in
                            AccentSwatch(accent: accent, isSelected: theme.accent == accent) {
                                theme.accent = accent
                            }
                        }
                    }
                }
            }

            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(ChatBackgroundStyle.allCases) { style in
                        WallpaperSwatch(style: style, isSelected: theme.background == style) {
                            if style == .custom && theme.customBackgroundFile == nil {
                                showingImagePicker = true
                            } else {
                                theme.background = style
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                if theme.background == .custom {
                    Button("Choose Another Photo…") { showingImagePicker = true }
                }
                if theme.hasWallpaper {
                    Slider(value: $theme.backgroundDim, in: 0...0.6) {
                        Text("Dim")
                    } minimumValueLabel: {
                        Image(systemName: "sun.max")
                    } maximumValueLabel: {
                        Image(systemName: "moon")
                    }
                }
            } header: {
                Text("Chat wallpaper")
            } footer: {
                Text(glassFootnote).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $showingImagePicker, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { theme.setCustomBackground(from: url) }
        }
    }

    private var glassFootnote: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
            ? "Controls use Liquid Glass. Turn on Reduce Transparency in System Settings › Accessibility for solid controls."
            : "Liquid Glass needs macOS 26; this Mac shows translucent controls instead."
    }
}

private struct AccentSwatch: View {
    let accent: AccentTheme
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if accent == .system {
                    Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red],
                                                  center: .center))
                } else {
                    Circle().fill(accent.color)
                }
            }
            .frame(width: 20, height: 20)
            .overlay {
                if isSelected {
                    Circle().fill(.white).frame(width: 7, height: 7)
                }
            }
            .overlay { Circle().stroke(.black.opacity(0.1), lineWidth: 0.5) }
        }
        .buttonStyle(.plain)
        .help(accent.label)
        .accessibilityLabel(accent.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct WallpaperSwatch: View {
    @Environment(ThemeManager.self) private var theme

    let style: ChatBackgroundStyle
    let isSelected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview
                    .frame(height: 56)
                    .clipShape(shape)
                    .overlay {
                        shape.stroke(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                                     lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(style.label)
                    .font(.caption)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var preview: some View {
        if let colors = style.gradientColors {
            PresetGradient(colors: colors)
        } else if style == .custom {
            ZStack {
                if let url = theme.customBackgroundURL, let image = NSImage(contentsOf: url) {
                    GeometryReader { proxy in
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                    }
                } else {
                    Color(nsColor: .quaternarySystemFill)
                    Image(systemName: "photo.badge.plus").foregroundStyle(.secondary)
                }
            }
        } else {
            ZStack {
                Color(nsColor: .textBackgroundColor)
                Image(systemName: "circle.slash").foregroundStyle(.tertiary)
            }
        }
    }
}
