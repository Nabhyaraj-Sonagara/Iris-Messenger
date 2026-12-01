import SwiftUI

/// Settings (⌘,): General, Appearance and Messages. Increase contrast and
/// Reduce transparency always follow System Settings.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettingsView()
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
            MessagesSettingsView()
                .tabItem { Label("Messages", systemImage: "text.bubble") }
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
        return "Version \(short) (\(build))"
    }

    var body: some View {
        @Bindable var updater = updater

        Form {
            Section {
                HStack(spacing: Space.s3) {
                    IrisMark(size: 44)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text("Iris").serif(.display)
                        Text(version)
                            .font(.irisCaption)
                            .foregroundStyle(Palette.inkFaint)
                    }
                }
                .padding(.vertical, Space.s1)
            }
            Section {
                LabeledContent("Running from") {
                    HStack(spacing: Space.s2) {
                        Text(AppLocation.folderName)
                        Button("Show in Finder") { AppLocation.revealInFinder() }
                            .plainAccentButtonStyle()
                    }
                }
                Toggle("Open at login", isOn: Binding(get: { loginItem.isEnabled },
                                                      set: { loginItem.setEnabled($0) }))
                    .disabled(AppLocation.isTranslocated)
                if loginItem.requiresApproval {
                    Button("Allow in System Settings…") { loginItem.openSystemSettings() }
                }
                if let error = loginItem.errorText {
                    Text(error).font(.irisCaption).foregroundStyle(Palette.danger)
                }
            } footer: {
                if AppLocation.isTranslocated {
                    Text("Iris was opened straight from a download, so macOS is running a temporary copy. Everything works, but to open at login, move Iris with Finder to any folder you like (Downloads is fine) and open it from there.")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Iris runs from any folder. Keep it where it is, so Open at login can find it.")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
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
                    Text("Updates are off in this build. Run the install command again to update.")
                        .font(.irisCaption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { loginItem.refresh() }
    }
}

/// Theme, bubble colour, light or dark, and how clear the glass is.
private struct AppearanceSettingsView: View {
    @Environment(ThemeManager.self) private var theme

    var body: some View {
        @Bindable var theme = theme

        Form {
            Section("Theme") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.s3), count: 4),
                          spacing: Space.s3) {
                    ForEach(IrisTheme.allCases) { option in
                        ThemeSwatch(option: option, isSelected: theme.theme == option) {
                            theme.theme = option
                        }
                    }
                }
                .padding(.vertical, Space.s1)
            }

            Section {
                LabeledContent("Your bubbles") {
                    HStack(spacing: Space.s2) {
                        BubbleDot(fill: theme.theme.bubble, isSelected: theme.bubbleOverride == nil,
                                  help: "Match theme") {
                            theme.bubbleOverride = nil
                        }
                        Rectangle().fill(Palette.hairline).frame(width: 1, height: 18)
                        ForEach(BubbleFill.allChoices, id: \.self) { fill in
                            BubbleDot(fill: fill, isSelected: theme.bubbleOverride == fill, help: fill.label) {
                                theme.bubbleOverride = fill
                            }
                        }
                    }
                }
                Picker("Appearance", selection: $theme.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(theme.bubbleOverride == nil ? "Bubbles match the theme." : "Bubbles: \(theme.bubble.label).")
                    .font(.irisCaption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Liquid Glass", selection: $theme.glass) {
                    ForEach(GlassClarity.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("See-through window", isOn: $theme.seeThrough)
            } footer: {
                Text(glassFootnote)
                    .font(.irisCaption)
                    .foregroundStyle(.secondary)
            }

            Section("Preview") {
                AppearancePreview()
            }

            HStack {
                Spacer()
                Button("Restore Defaults") { theme.resetAppearance() }
            }
        }
        .formStyle(.grouped)
    }

    private var glassFootnote: String {
        let clear = "Clear glass is far more transparent. See-through window lets the desktop show through the conversation."
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
            ? clear + " Reduce transparency in System Settings › Accessibility overrides both."
            : clear + " Liquid Glass needs macOS 26; this Mac uses a translucent material instead."
    }
}

/// A theme: its colour, a sample bubble and its name.
private struct ThemeSwatch: View {
    let option: IrisTheme
    let isSelected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: Space.s1) {
                ZStack(alignment: .bottomTrailing) {
                    shape.fill(Palette.surface)
                    Capsule()
                        .fill(option.bubble.style)
                        .frame(width: 34, height: 14)
                        .padding(Space.s2)
                }
                .frame(height: 44)
                .overlay {
                    shape.stroke(isSelected ? AnyShapeStyle(option.accent) : AnyShapeStyle(Palette.hairline),
                                 lineWidth: isSelected ? 2 : 1)
                }
                Text(option.label)
                    .font(.irisCaption)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(option.label) theme")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One bubble colour choice.
private struct BubbleDot: View {
    let fill: BubbleFill
    let isSelected: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(fill.style)
                .frame(width: 20, height: 20)
                .overlay {
                    if isSelected { Circle().fill(.white).frame(width: 7, height: 7) }
                }
                .overlay { Circle().stroke(Palette.hairline, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A few bubbles on the conversation surface, with a glass capsule over them.
private struct AppearancePreview: View {
    var body: some View {
        VStack(spacing: Space.hair) {
            row("Are you still in the studio?", fromMe: false, position: .first)
            row("Need the cut from this morning.", fromMe: false, position: .last)
            row("Sending it over now.", fromMe: true, position: .first).padding(.top, Space.s3)
            row("It's about 40 MB.", fromMe: true, position: .last)
            HStack(spacing: Space.s1) {
                Image(systemName: "paperclip").foregroundStyle(.secondary).frame(width: 30, height: 30)
                Text("Message").font(.irisCallout).foregroundStyle(Palette.inkFaint)
                Spacer()
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.onAccent)
                    .frame(width: 30, height: 30)
                    .background(.tint, in: Circle())
            }
            .padding(3)
            .glassSurface(in: Capsule(), weight: .strong)
            .padding(.top, Space.s3)
        }
        .padding(Space.s3)
        .surfaceBackground()
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func row(_ text: String, fromMe: Bool, position: BubblePosition) -> some View {
        HStack {
            if fromMe { Spacer(minLength: 40) }
            Text(text)
                .font(.irisBody(scale: 1))
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
                .bubble(fromMe: fromMe, position: position)
            if !fromMe { Spacer(minLength: 40) }
        }
    }
}

/// Text Size: macOS has no Dynamic Type, so message text has its own
/// slider, 85% to 200%. The window chrome stays at system sizes.
private struct MessagesSettingsView: View {
    @Environment(ThemeManager.self) private var theme

    var body: some View {
        @Bindable var theme = theme

        Form {
            Section {
                LabeledContent("Text Size") {
                    HStack(spacing: Space.s2) {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: $theme.textScale, in: ThemeManager.textScaleRange)
                            .frame(width: 200)
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                        Text(theme.textScale.formatted(.percent.precision(.fractionLength(0))))
                            .font(.irisCaption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                HStack {
                    Spacer()
                    Button("Default") { theme.resetTextSize() }
                        .disabled(theme.textScale == 1)
                }
            } footer: {
                Text("Also in View › Text Size: ⌘+ and ⌘− change it, ⌘0 resets it.")
                    .font(.irisCaption)
                    .foregroundStyle(.secondary)
            }

            Section("Preview") {
                VStack(spacing: Space.hair) {
                    sample("Are you still in the studio?", fromMe: false, position: .first)
                    sample("Need the cut from this morning.", fromMe: false, position: .last)
                    sample("Sending it over now.", fromMe: true, position: .single)
                        .padding(.top, Space.s3)
                }
                .padding(Space.s3)
                .frame(maxWidth: .infinity)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
        }
        .formStyle(.grouped)
    }

    private func sample(_ text: String, fromMe: Bool, position: BubblePosition) -> some View {
        HStack {
            if fromMe { Spacer(minLength: 40) }
            Text(text)
                .font(.irisBody(scale: theme.textScale))
                .lineSpacing(3 * theme.textScale)
                .padding(.horizontal, Space.s3)
                .padding(.vertical, Space.s2)
                .bubble(fromMe: fromMe, position: position)
            if !fromMe { Spacer(minLength: 40) }
        }
    }
}
