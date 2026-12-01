import SwiftUI

/// Settings (⌘,): General and Messages. Light and dark, contrast and
/// transparency follow System Settings; Iris has no switches of its own
/// for them.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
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
                Toggle("Open at login", isOn: Binding(get: { loginItem.isEnabled },
                                                      set: { loginItem.setEnabled($0) }))
                if loginItem.requiresApproval {
                    Button("Allow in System Settings…") { loginItem.openSystemSettings() }
                }
                if let error = loginItem.errorText {
                    Text(error).font(.irisCaption).foregroundStyle(Palette.danger)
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
