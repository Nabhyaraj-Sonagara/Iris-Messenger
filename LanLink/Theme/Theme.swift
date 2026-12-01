import SwiftUI
import AppKit

// LanLink's design system: system materials, one accent colour, Liquid
// Glass for the controls that float over content (macOS 26) and a
// translucent fallback on macOS 14–15. Content itself (messages, lists) is
// never glass, as Apple's guidance asks.

// MARK: - Accent

/// The app accent: the Mac's own accent colour by default, or one of the
/// system colours.
enum AccentTheme: String, CaseIterable, Identifiable {
    case system, blue, purple, pink, red, orange, green, graphite

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .graphite: return "Graphite"
        default: return rawValue.capitalized
        }
    }

    var color: Color {
        switch self {
        case .system:   return .accentColor
        case .blue:     return .blue
        case .purple:   return .purple
        case .pink:     return .pink
        case .red:      return .red
        case .orange:   return .orange
        case .green:    return .green
        case .graphite: return .gray
        }
    }

    /// The bubble themes of LanLink 2.0's first builds, mapped across.
    init(legacy raw: String) {
        switch raw {
        case "classic": self = .blue
        case "violet": self = .purple
        case "sunset": self = .orange
        case "forest": self = .green
        case "rose": self = .pink
        case "graphite": self = .graphite
        default: self = .system
        }
    }
}

// MARK: - Wallpaper

/// An optional backdrop behind the conversation. Off by default.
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
            return [Color(red: 0.05, green: 0.32, blue: 0.42), Color(red: 0.26, green: 0.16, blue: 0.55),
                    Color(red: 0.10, green: 0.52, blue: 0.46), Color(red: 0.06, green: 0.10, blue: 0.32)]
        case .dusk:
            return [Color(red: 0.14, green: 0.10, blue: 0.32), Color(red: 0.82, green: 0.40, blue: 0.26),
                    Color(red: 0.58, green: 0.20, blue: 0.44), Color(red: 0.10, green: 0.08, blue: 0.24)]
        case .lagoon:
            return [Color(red: 0.72, green: 0.90, blue: 0.94), Color(red: 0.50, green: 0.78, blue: 0.90),
                    Color(red: 0.62, green: 0.88, blue: 0.78), Color(red: 0.82, green: 0.94, blue: 0.90)]
        case .midnight:
            return [Color(red: 0.05, green: 0.06, blue: 0.13), Color(red: 0.10, green: 0.13, blue: 0.27),
                    Color(red: 0.02, green: 0.03, blue: 0.08), Color(red: 0.08, green: 0.09, blue: 0.20)]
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

/// User appearance choices, persisted to UserDefaults.
@MainActor
@Observable
final class ThemeManager {

    private enum Keys {
        static let accent      = "theme.accent"
        static let legacyBubble = "theme.bubble"
        static let background  = "theme.background"
        static let appearance  = "theme.appearance"
        static let dim         = "theme.backgroundDim"
        static let customImage = "theme.customBackgroundFile"
    }

    private let defaults = UserDefaults.standard

    var accent: AccentTheme {
        didSet { defaults.set(accent.rawValue, forKey: Keys.accent) }
    }
    var background: ChatBackgroundStyle {
        didSet { defaults.set(background.rawValue, forKey: Keys.background) }
    }
    var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    /// 0…0.6 dark scrim over a wallpaper, for legibility.
    var backgroundDim: Double {
        didSet { defaults.set(backgroundDim, forKey: Keys.dim) }
    }
    /// File name of the user's wallpaper photo inside the container.
    private(set) var customBackgroundFile: String? {
        didSet { defaults.set(customBackgroundFile, forKey: Keys.customImage) }
    }

    init() {
        if let raw = defaults.string(forKey: Keys.accent), let saved = AccentTheme(rawValue: raw) {
            accent = saved
        } else {
            accent = AccentTheme(legacy: defaults.string(forKey: Keys.legacyBubble) ?? "")
        }
        background = ChatBackgroundStyle(rawValue: defaults.string(forKey: Keys.background) ?? "") ?? .plain
        appearance = AppAppearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        backgroundDim = defaults.object(forKey: Keys.dim) == nil ? 0.15 : defaults.double(forKey: Keys.dim)
        customBackgroundFile = defaults.string(forKey: Keys.customImage)
    }

    var accentColor: Color { accent.color }
    var hasWallpaper: Bool { background != .plain }

    var customBackgroundURL: URL? {
        customBackgroundFile.map { backgroundsDirectory.appendingPathComponent($0) }
    }

    private var backgroundsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("LanLink/Backgrounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copies the picked image into the container (the picker's
    /// security-scoped URL wouldn't be readable on the next launch).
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

// MARK: - Metrics

enum Metrics {
    /// Chat bubbles.
    static let bubbleRadius: CGFloat = 18
    /// Floating controls (composer, buttons): 36 pt tall, fully rounded.
    static let controlHeight: CGFloat = 36
    /// Panels such as the command palette.
    static let panelRadius: CGFloat = 24
    /// Cards inside sheets.
    static let cardRadius: CGFloat = 14
}

extension Color {
    /// Received-bubble grey, as in Messages.
    static let receivedBubble = Color(nsColor: NSColor(name: "LanLinkReceivedBubble") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.23, green: 0.23, blue: 0.24, alpha: 1)
            : NSColor(srgbRed: 0.91, green: 0.91, blue: 0.92, alpha: 1)
    })
}

// MARK: - Liquid Glass

extension View {
    /// A Liquid Glass surface for controls that float above content. On
    /// macOS 26 this is the system's `glassEffect`; macOS 14–15 get a
    /// translucent material with a hairline edge; Reduce Transparency gets
    /// an opaque fill.
    func glassSurface(in shape: some Shape, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive, tint: tint))
    }

    /// A circular glass button face (36 pt).
    func glassCircle(tint: Color? = nil) -> some View {
        frame(width: Metrics.controlHeight, height: Metrics.controlHeight)
            .contentShape(Circle())
            .glassSurface(in: Circle(), interactive: true, tint: tint)
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
#if compiler(>=6.2) // glassEffect needs the macOS 26 SDK (Xcode 26+)
        if #available(macOS 26.0, *) {
            content.glassEffect(glass, in: shape)
        } else {
            fallback(content)
        }
#else
        fallback(content)
#endif
    }

#if compiler(>=6.2)
    @available(macOS 26.0, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
#endif

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        if let tint {
            content.background(tint, in: shape)
        } else if reduceTransparency {
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay { shape.stroke(.separator, lineWidth: 1) }
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay { shape.stroke(.white.opacity(0.18), lineWidth: 1) }
                .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
        }
    }
}

/// Groups glass shapes so they blend and morph into each other on macOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
#else
        content
#endif
    }
}

extension View {
    /// Content fades softly under floating bars on macOS 26.
    @ViewBuilder
    func softScrollEdges() -> some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
#else
        self
#endif
    }
}

// MARK: - Wallpaper view

/// The optional conversation wallpaper with its dimming scrim.
struct ChatBackgroundView: View {
    @Environment(ThemeManager.self) private var theme
    @State private var customImage: NSImage?

    var body: some View {
        ZStack {
            base
            if theme.hasWallpaper {
                Color.black.opacity(theme.backgroundDim)
            }
        }
        .task(id: "\(theme.background.rawValue)|\(theme.customBackgroundFile ?? "")") {
            guard theme.background == .custom, let url = theme.customBackgroundURL else {
                customImage = nil
                return
            }
            customImage = NSImage(contentsOf: url)
        }
    }

    @ViewBuilder
    private var base: some View {
        switch theme.background {
        case .plain:
            Color(nsColor: .textBackgroundColor)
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
                Color(nsColor: .textBackgroundColor)
            }
        default:
            PresetGradient(colors: theme.background.gradientColors ?? [])
        }
    }
}

/// A preset wallpaper: a MeshGradient on macOS 15+, linear on macOS 14.
struct PresetGradient: View {
    let colors: [Color]

    var body: some View {
        if #available(macOS 15.0, *) {
            MeshGradient(width: 3, height: 3,
                         points: [[0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                                  [0.0, 0.5], [0.55, 0.45], [1.0, 0.5],
                                  [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]],
                         colors: (0..<9).map { colors[$0 % colors.count] })
        } else {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - Monospace (IDs and slash commands)

extension Font {
    static let lanlinkMono = Font.system(.body, design: .monospaced)
}
