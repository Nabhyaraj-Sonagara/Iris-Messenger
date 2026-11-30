import SwiftUI
import AppKit

// MARK: - Bubble color themes

/// The gradient painted on sent-message bubbles; the first stop doubles as
/// the app-wide accent (send button, badges, selection tint).
enum BubbleTheme: String, CaseIterable, Identifiable {
    case classic, violet, sunset, forest, rose, graphite

    var id: String { rawValue }

    var label: String {
        switch self {
        case .classic:  return "Classic Blue"
        case .violet:   return "Violet"
        case .sunset:   return "Sunset"
        case .forest:   return "Forest"
        case .rose:     return "Rose"
        case .graphite: return "Graphite"
        }
    }

    var colors: [Color] {
        switch self {
        case .classic:
            return [Color(red: 0.25, green: 0.55, blue: 1.00), Color(red: 0.05, green: 0.35, blue: 0.90)]
        case .violet:
            return [Color(red: 0.62, green: 0.36, blue: 0.98), Color(red: 0.40, green: 0.20, blue: 0.85)]
        case .sunset:
            return [Color(red: 1.00, green: 0.55, blue: 0.30), Color(red: 0.93, green: 0.28, blue: 0.45)]
        case .forest:
            return [Color(red: 0.20, green: 0.72, blue: 0.48), Color(red: 0.08, green: 0.52, blue: 0.45)]
        case .rose:
            return [Color(red: 0.98, green: 0.42, blue: 0.62), Color(red: 0.84, green: 0.20, blue: 0.45)]
        case .graphite:
            return [Color(white: 0.48), Color(white: 0.28)]
        }
    }

    var accent: Color { colors[0] }

    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Chat backgrounds

/// The backdrop behind the conversation. Presets render as a MeshGradient
/// on macOS 15+ (soft, liquid-looking color fields) with a LinearGradient
/// fallback on macOS 14; `custom` is a user-picked image.
enum ChatBackgroundStyle: String, CaseIterable, Identifiable {
    case plain, aurora, dusk, lagoon, midnight, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .plain:    return "None"
        case .aurora:   return "Aurora"
        case .dusk:     return "Dusk"
        case .lagoon:   return "Lagoon"
        case .midnight: return "Midnight"
        case .custom:   return "Photo"
        }
    }

    /// Gradient stops for the presets; nil for plain/custom.
    var gradientColors: [Color]? {
        switch self {
        case .plain, .custom:
            return nil
        case .aurora:
            return [Color(red: 0.05, green: 0.32, blue: 0.42),
                    Color(red: 0.26, green: 0.16, blue: 0.55),
                    Color(red: 0.10, green: 0.52, blue: 0.46),
                    Color(red: 0.06, green: 0.10, blue: 0.32)]
        case .dusk:
            return [Color(red: 0.14, green: 0.10, blue: 0.32),
                    Color(red: 0.82, green: 0.40, blue: 0.26),
                    Color(red: 0.58, green: 0.20, blue: 0.44),
                    Color(red: 0.10, green: 0.08, blue: 0.24)]
        case .lagoon:
            return [Color(red: 0.72, green: 0.90, blue: 0.94),
                    Color(red: 0.50, green: 0.78, blue: 0.90),
                    Color(red: 0.62, green: 0.88, blue: 0.78),
                    Color(red: 0.82, green: 0.94, blue: 0.90)]
        case .midnight:
            return [Color(red: 0.05, green: 0.06, blue: 0.13),
                    Color(red: 0.10, green: 0.13, blue: 0.27),
                    Color(red: 0.02, green: 0.03, blue: 0.08),
                    Color(red: 0.08, green: 0.09, blue: 0.20)]
        }
    }
}

// MARK: - Appearance override

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

// MARK: - Theme manager

/// User-customizable appearance, persisted to UserDefaults and injected
/// into the environment at the App level so every surface reacts live.
@MainActor
@Observable
final class ThemeManager {

    private enum Keys {
        static let bubble      = "theme.bubble"
        static let background  = "theme.background"
        static let appearance  = "theme.appearance"
        static let glass       = "theme.glassEnabled"
        static let dim         = "theme.backgroundDim"
        static let customImage = "theme.customBackgroundFile"
    }

    private let defaults = UserDefaults.standard

    var bubbleTheme: BubbleTheme {
        didSet { defaults.set(bubbleTheme.rawValue, forKey: Keys.bubble) }
    }
    var background: ChatBackgroundStyle {
        didSet { defaults.set(background.rawValue, forKey: Keys.background) }
    }
    var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    /// Glass surfaces on chrome (input bar, received bubbles, banners).
    /// Off = flat system bar fills, for users who want maximum contrast.
    var glassEnabled: Bool {
        didSet { defaults.set(glassEnabled, forKey: Keys.glass) }
    }
    /// 0…0.6 dark scrim over non-plain backgrounds, for text readability.
    var backgroundDim: Double {
        didSet { defaults.set(backgroundDim, forKey: Keys.dim) }
    }
    /// File name of the user's background photo inside the container.
    private(set) var customBackgroundFile: String? {
        didSet { defaults.set(customBackgroundFile, forKey: Keys.customImage) }
    }

    init() {
        bubbleTheme = BubbleTheme(rawValue: defaults.string(forKey: Keys.bubble) ?? "") ?? .classic
        background = ChatBackgroundStyle(rawValue: defaults.string(forKey: Keys.background) ?? "") ?? .plain
        appearance = AppAppearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        glassEnabled = defaults.object(forKey: Keys.glass) == nil
            ? true : defaults.bool(forKey: Keys.glass)
        backgroundDim = defaults.object(forKey: Keys.dim) == nil
            ? 0.15 : defaults.double(forKey: Keys.dim)
        customBackgroundFile = defaults.string(forKey: Keys.customImage)
    }

    var customBackgroundURL: URL? {
        customBackgroundFile.map { backgroundsDirectory.appendingPathComponent($0) }
    }

    private var backgroundsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        let dir = base.appendingPathComponent("LanLink/Backgrounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copies the picked image into the container (the picker's
    /// security-scoped URL wouldn't be readable on the next launch) and
    /// switches the background to it.
    func setCustomBackground(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }

        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let name = "background-\(UUID().uuidString.prefix(8)).\(ext)"
        let destination = backgroundsDirectory.appendingPathComponent(name)
        guard (try? data.write(to: destination, options: .atomic)) != nil else { return }

        if let old = customBackgroundFile {
            try? FileManager.default.removeItem(at: backgroundsDirectory.appendingPathComponent(old))
        }
        customBackgroundFile = name
        background = .custom
    }
}

// MARK: - Liquid Glass surface

extension View {
    /// LanLink's glass surface. On macOS 26+ this is the system's real
    /// Liquid Glass (`glassEffect`); earlier systems get a hand-built
    /// approximation — translucent material plus a specular edge highlight.
    /// `enabled: false` (user preference) falls back to a flat bar fill.
    @ViewBuilder
    func liquidGlass(in shape: some InsettableShape, enabled: Bool = true) -> some View {
        if enabled {
            modifier(LiquidGlassModifier(shape: shape))
        } else {
            background(.bar, in: shape)
        }
    }
}

private struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
#if compiler(>=6.2) // glassEffect needs the macOS 26 SDK (Xcode 26+)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            legacy(content)
        }
#else
        legacy(content)
#endif
    }

    private func legacy(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

// MARK: - Chat backdrop

/// The customizable conversation backdrop: preset gradients (MeshGradient
/// on macOS 15+), the user's photo, or the plain window background — with
/// an adjustable dimming scrim for readability.
struct ChatBackgroundView: View {
    @Environment(ThemeManager.self) private var theme

    @State private var customImage: NSImage?

    var body: some View {
        ZStack {
            base
            if theme.background != .plain {
                Color.black.opacity(theme.backgroundDim)
            }
        }
        .task(id: taskKey) {
            guard theme.background == .custom, let url = theme.customBackgroundURL else {
                customImage = nil
                return
            }
            customImage = NSImage(contentsOf: url)
        }
    }

    /// Reload trigger for the photo when either the style or file changes.
    private var taskKey: String {
        "\(theme.background.rawValue)|\(theme.customBackgroundFile ?? "")"
    }

    @ViewBuilder
    private var base: some View {
        switch theme.background {
        case .plain:
            Color(nsColor: .windowBackgroundColor)
        case .custom:
            if let customImage {
                GeometryReader { proxy in
                    Image(nsImage: customImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
            } else {
                Color(nsColor: .windowBackgroundColor)
            }
        default:
            PresetGradient(colors: theme.background.gradientColors ?? [])
        }
    }
}

/// One preset backdrop. MeshGradient gives the soft "liquid" color field;
/// macOS 14 falls back to a diagonal linear gradient of the same stops.
private struct PresetGradient: View {
    let colors: [Color]

    var body: some View {
        if #available(macOS 15.0, *) {
            MeshGradient(width: 3, height: 3,
                         points: [
                            [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                            [0.0, 0.5], [0.55, 0.45], [1.0, 0.5],
                            [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
                         ],
                         colors: (0..<9).map { colors[$0 % colors.count] })
        } else {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - Monospace (the palette and IDs)

extension Font {
    /// The one new visual style of the command palette (Technical Plan §10).
    static let lanlinkMono = Font.system(.body, design: .monospaced)
}
