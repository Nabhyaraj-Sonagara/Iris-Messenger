import SwiftUI
import UniformTypeIdentifiers

/// The app's Settings window (⌘,) — appearance customization: bubble
/// colors, chat backgrounds, Liquid Glass surfaces, light/dark override.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettingsView()
                .tabItem { Label("Appearance", systemImage: "paintbrush") }
        }
        .frame(width: 480)
    }
}

private struct GeneralSettingsView: View {
    @Environment(Updater.self) private var updater
    @State private var loginItem = LoginItem()

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        @Bindable var updater = updater

        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { loginItem.isEnabled },
                                                        set: { loginItem.setEnabled($0) }))
                if loginItem.requiresApproval {
                    Button("Allow in System Settings…") { loginItem.openSystemSettings() }
                }
                if let error = loginItem.errorText {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Updates") {
                Toggle("Automatically check for updates", isOn: $updater.automaticallyChecksForUpdates)
                    .disabled(!updater.isConfigured)
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
                if !updater.isConfigured {
                    Text("Updates are off in this build.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Text(version).font(.caption).foregroundStyle(.secondary)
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
            Section("Theme") {
                Picker("Appearance", selection: $theme.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                Toggle("Liquid Glass surfaces", isOn: $theme.glassEnabled)
                Text(glassFootnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Message Bubbles") {
                HStack(spacing: 12) {
                    ForEach(BubbleTheme.allCases) { bubble in
                        BubbleSwatch(bubble: bubble,
                                     isSelected: theme.bubbleTheme == bubble) {
                            theme.bubbleTheme = bubble
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Section("Chat Background") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                          spacing: 10) {
                    ForEach(ChatBackgroundStyle.allCases) { style in
                        BackgroundSwatch(style: style,
                                         isSelected: theme.background == style) {
                            if style == .custom && theme.customBackgroundFile == nil {
                                showingImagePicker = true
                            } else {
                                theme.background = style
                            }
                        }
                    }
                }
                .padding(.vertical, 2)

                Button("Choose Photo…") { showingImagePicker = true }

                if theme.background != .plain {
                    Slider(value: $theme.backgroundDim, in: 0...0.6) {
                        Text("Dimming")
                    } minimumValueLabel: {
                        Image(systemName: "sun.max").font(.caption)
                    } maximumValueLabel: {
                        Image(systemName: "moon").font(.caption)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $showingImagePicker,
                      allowedContentTypes: [.image]) { result in
            if case .success(let url) = result {
                theme.setCustomBackground(from: url)
            }
        }
    }

    private var glassFootnote: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
            ? "Chrome surfaces use the system Liquid Glass material."
            : "macOS 26 renders true Liquid Glass; this Mac uses a translucent approximation."
    }
}

private struct BubbleSwatch: View {
    let bubble: BubbleTheme
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(bubble.gradient)
                .frame(width: 30, height: 30)
                .overlay {
                    if isSelected {
                        Circle().strokeBorder(.white, lineWidth: 2)
                            .padding(3)
                        Circle().strokeBorder(bubble.accent, lineWidth: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(bubble.label)
        .accessibilityLabel(bubble.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct BackgroundSwatch: View {
    @Environment(ThemeManager.self) private var theme

    let style: ChatBackgroundStyle
    let isSelected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                preview
                    .frame(height: 52)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(isSelected ? theme.bubbleTheme.accent : Color.secondary.opacity(0.25),
                                           lineWidth: isSelected ? 2 : 1)
                    }
                Text(style.label)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var preview: some View {
        if let colors = style.gradientColors {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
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
                    Image(systemName: "photo.badge.plus")
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Color(nsColor: .windowBackgroundColor)
        }
    }
}
