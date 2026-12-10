import SwiftUI
import AppKit

// The Iris design system in SwiftUI: quiet glass with one thread of
// spectrum. Glass is the frame (sidebar, toolbar groups, composer,
// notices); the conversation is solid `surface`. Values come from the
// design system's tokens; where it says "native", the system's own colour
// or material is used instead.
//
// Every colour has four values: Light, Dark, and an Increased contrast
// version of each (System Settings › Accessibility › Increase contrast).

// MARK: - Colour tokens

/// sRGB components, so the dynamic providers below capture only Sendable values.
private struct RGBA: Sendable {
    let r, g, b, a: Double

    init(_ hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 0xff) / 255
        g = Double((hex >> 8) & 0xff) / 255
        b = Double(hex & 0xff) / 255
        a = alpha
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

private func token(_ name: String, light: RGBA, dark: RGBA, lightHC: RGBA? = nil, darkHC: RGBA? = nil) -> Color {
    let lightHC = lightHC ?? light
    let darkHC = darkHC ?? dark
    return Color(nsColor: NSColor(name: NSColor.Name("Iris." + name)) { appearance in
        let match = appearance.bestMatch(from: [.aqua, .darkAqua,
                                                .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        if match == .darkAqua { return dark.nsColor }
        if match == .accessibilityHighContrastAqua { return lightHC.nsColor }
        if match == .accessibilityHighContrastDarkAqua { return darkHC.nsColor }
        return light.nsColor
    })
}

/// The design system's colour tokens. Text colours defer to the system
/// (`.primary` is ink, `.secondary` is ink-muted); `accent` is the
/// AccentColor asset, so it follows the person's own accent when they
/// pick one in System Settings. Never hard-code a colour in a view.
enum Palette {
    /// The content layer: the conversation fills the window with it.
    static let surface = token("surface", light: RGBA(0xffffff), dark: RGBA(0x15161b),
                               lightHC: RGBA(0xffffff), darkHC: RGBA(0x0e0f12))
    /// Inset wells on surface: attachment cards, emoji tiles, request cards.
    static let surfaceSunken = token("surfaceSunken", light: RGBA(0xf4f5f8), dark: RGBA(0x1b1c22),
                                     lightHC: RGBA(0xf1f2f5), darkHC: RGBA(0x16171b))
    /// Messages from others: solid, so long text stays calm.
    static let bubbleReceived = token("bubbleReceived", light: RGBA(0xeef0f4), dark: RGBA(0x25272e),
                                      lightHC: RGBA(0xeceef2), darkHC: RGBA(0x22242a))
    /// Your messages, under the prism rim. Dark keeps a deeper violet than
    /// the accent so white text holds 6.3:1.
    static let bubbleSent = token("bubbleSent", light: RGBA(0x5a3fd6), dark: RGBA(0x5b45dc),
                                  lightHC: RGBA(0x3a20ad), darkHC: RGBA(0x4a33cc))
    static let onBubbleSent = Color.white
    /// Invisible normally; a 3:1 edge on every bubble with Increase contrast.
    static let bubbleBorder = token("bubbleBorder", light: RGBA(0, alpha: 0), dark: RGBA(0, alpha: 0),
                                    lightHC: RGBA(0x6b7080), darkHC: RGBA(0x9a9eab))
    /// Timestamps, latency, section labels. Only on surface, sunken wells and glass.
    static let inkFaint = token("inkFaint", light: RGBA(0x6a6f7e), dark: RGBA(0x8f93a0),
                                lightHC: RGBA(0x3d414b), darkHC: RGBA(0xc6c9d2))
    /// Text and glyphs on accent fills. Near-black in dark, where the accent is light.
    static let onAccent = token("onAccent", light: RGBA(0xffffff), dark: RGBA(0x16112e),
                                lightHC: RGBA(0xffffff), darkHC: RGBA(0x0e0a24))
    /// The selected row and pressed toggles (lists use the system selection).
    static let selection = token("selection", light: RGBA(0xebe7fd), dark: RGBA(0x2a2445),
                                 lightHC: RGBA(0xe4defc), darkHC: RGBA(0x2e2760))
    /// Hover fills and dividers.
    static let hairline = token("hairline", light: RGBA(0x11131a, alpha: 0.08), dark: RGBA(0xffffff, alpha: 0.08),
                                lightHC: RGBA(0, alpha: 0.45), darkHC: RGBA(0xffffff, alpha: 0.4))
    /// The rim of glass shapes on macOS 14–15, where glass is a material.
    static let glassStroke = token("glassStroke", light: RGBA(0xffffff, alpha: 0.72), dark: RGBA(0xffffff, alpha: 0.10),
                                   lightHC: RGBA(0x6b7080), darkHC: RGBA(0x9a9eab))

    // Status: always with a word, a shape or a bar count, never colour alone.
    static let success = token("success", light: RGBA(0x1e7f52), dark: RGBA(0x4cc98a),
                               lightHC: RGBA(0x0b5c37), darkHC: RGBA(0x7ae6ad))
    static let warning = token("warning", light: RGBA(0x94650a), dark: RGBA(0xf2c14e),
                               lightHC: RGBA(0x6b4700), darkHC: RGBA(0xffd770))
    static let danger = token("danger", light: RGBA(0xc2361f), dark: RGBA(0xff7a64),
                              lightHC: RGBA(0x9e2311), darkHC: RGBA(0xffa596))
    /// The hollow ring of an offline Mac.
    static let offline = token("offline", light: RGBA(0x7e8392), dark: RGBA(0x6c7080),
                               lightHC: RGBA(0x5a5f6e), darkHC: RGBA(0xa3a7b3))

    // The spectrum. Decorative only, never text, always in this order. It
    // appears in four places: the rim of your bubbles, the Whisper
    // composer, the file-transfer fill, and the mark.
    static let prismRose = token("prismRose", light: RGBA(0xf07a93), dark: RGBA(0xff8fa6))
    static let prismAmber = token("prismAmber", light: RGBA(0xf2a93b), dark: RGBA(0xffbf5e))
    static let prismLime = token("prismLime", light: RGBA(0x8cc45a), dark: RGBA(0xa7dd74))
    static let prismAqua = token("prismAqua", light: RGBA(0x3fbfc4), dark: RGBA(0x62d6da))
    static let prismSky = token("prismSky", light: RGBA(0x6f9cf2), dark: RGBA(0x8eb2ff))
    static let prismViolet = token("prismViolet", light: RGBA(0x9a7cf0), dark: RGBA(0xb39bff))

    static let prism = [prismRose, prismAmber, prismLime, prismAqua, prismSky, prismViolet]

    /// `prism-rim-opacity`.
    static let prismRimOpacity = 0.85
    /// `disabled-opacity`.
    static let disabledOpacity = 0.4
}

// MARK: - Space and shape

/// 4 pt base.
enum Space {
    /// Between grouped bubbles; title-to-ID in a row.
    static let hair: CGFloat = 2
    static let s1: CGFloat = 4
    static let s2: CGFloat = 8
    static let s3: CGFloat = 12
    static let s4: CGFloat = 16
    static let s5: CGFloat = 20
    static let s6: CGFloat = 24
    static let s8: CGFloat = 32
}

/// Corners are concentric.
enum Radius {
    static let xs: CGFloat = 4
    /// Rows, menu items.
    static let sm: CGFloat = 7
    /// Buttons, fields, attachment cards.
    static let md: CGFloat = 10
    /// Popovers and sheets.
    static let lg: CGFloat = 14
    /// Message bubbles.
    static let bubble: CGFloat = 18
    static let xl: CGFloat = 20
}

// MARK: - Type

/// Cormorant Garamond is the Greek voice: the wordmark, onboarding and
/// Settings headers, empty states and sheet titles. Never in the running
/// chat UI, never below 22 pt. Everything else is SF Pro and SF Mono.
enum SerifStyle {
    /// 64 pt, Medium: the name.
    case wordmark
    /// 34 pt, Medium: one header per view.
    case display
    /// 22 pt, SemiBold: empty states and sheet titles.
    case titleSerif

    var size: CGFloat {
        switch self {
        case .wordmark: return 64
        case .display: return 34
        case .titleSerif: return 22
        }
    }

    /// PostScript names of the bundled faces (Resources/Fonts). With Bold
    /// Text on, each steps up one weight.
    func fontName(bold: Bool) -> String {
        switch (self, bold) {
        case (.titleSerif, false), (.wordmark, true), (.display, true): return "CormorantGaramond-SemiBold"
        case (.titleSerif, true): return "CormorantGaramond-Bold"
        default: return "CormorantGaramond-Medium"
        }
    }
}

private struct SerifModifier: ViewModifier {
    let style: SerifStyle
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        content.font(.custom(style.fontName(bold: legibilityWeight == .bold), fixedSize: style.size))
    }
}

extension View {
    func serif(_ style: SerifStyle) -> some View { modifier(SerifModifier(style: style)) }
}

extension Font {
    /// Chat title.
    static let irisTitle = Font.system(size: 15, weight: .semibold)
    /// Device names in rows, file names.
    static let irisHeadline = Font.system(size: 13, weight: .semibold)
    /// The composer field, notices, settings rows and dialogs.
    static let irisCallout = Font.system(size: 13)
    /// Button labels.
    static let irisLabel = Font.system(size: 12, weight: .medium)
    /// Timestamps, status, latency, section labels, badges.
    static let irisCaption = Font.system(size: 11, weight: .medium)
    /// Device IDs and addresses.
    static let irisMonoCaption = Font.system(size: 11, design: .monospaced)
    /// Addresses and IDs being typed in.
    static let irisMonoBody = Font.system(size: 13, design: .monospaced)
    /// Slash commands in the palette.
    static let irisMono = Font.system(.body, design: .monospaced)

    /// Message text, scaled by Text Size. A touch larger than the 13 pt
    /// macOS default because the thread is for reading.
    static func irisBody(scale: Double) -> Font { .system(size: 14 * scale) }
}

// MARK: - Text Size

private struct MessageTextScaleKey: EnvironmentKey {
    static let defaultValue = 1.0
}

extension EnvironmentValues {
    /// Settings › Messages › Text Size, 0.85…2. Scales message text and the
    /// composer field; chrome stays at system sizes.
    var messageTextScale: Double {
        get { self[MessageTextScaleKey.self] }
        set { self[MessageTextScaleKey.self] = newValue }
    }
}

// MARK: - Themes

/// The Iris spectrum as themes. Each hue has a deep tone for bubbles and
/// accents in light mode (white text holds 5:1 or better on it) and a light
/// tone for accents in dark mode.
enum IrisHue: String, CaseIterable, Identifiable, Sendable {
    case iris, rose, amber, lime, aqua, sky, violet

    var id: String { rawValue }

    var label: String {
        switch self {
        case .iris: return "Iris"
        case .rose: return "Rose"
        case .amber: return "Amber"
        case .lime: return "Lime"
        case .aqua: return "Aqua"
        case .sky: return "Sky"
        case .violet: return "Violet"
        }
    }

    private var tones: (bubbleLight: UInt32, bubbleDark: UInt32, accentDark: UInt32) {
        switch self {
        case .iris: return (0x5a3fd6, 0x5b45dc, 0xa896ff)
        case .rose: return (0xc02f5b, 0xb52d57, 0xff8fa6)
        case .amber: return (0x9a5800, 0x93570a, 0xffbf5e)
        case .lime: return (0x3b7a1e, 0x3a731f, 0xa7dd74)
        case .aqua: return (0x0b7a80, 0x0d7277, 0x62d6da)
        case .sky: return (0x2d62c8, 0x2f5fc0, 0x8eb2ff)
        case .violet: return (0x7b45c9, 0x7444c2, 0xb39bff)
        }
    }

    /// Fill for your bubbles; white text on it.
    var bubble: Color {
        if self == .iris { return Palette.bubbleSent }
        return token("bubble." + rawValue, light: RGBA(tones.bubbleLight), dark: RGBA(tones.bubbleDark))
    }

    /// Buttons, badges, links and selection. Iris uses the AccentColor
    /// asset, so it follows the person's own accent in System Settings.
    var accent: Color {
        if self == .iris { return .accentColor }
        return token("accent." + rawValue, light: RGBA(tones.bubbleLight), dark: RGBA(tones.accentDark))
    }
}

/// A theme: one hue of the spectrum, or the whole spectrum.
enum IrisTheme: String, CaseIterable, Identifiable, Sendable {
    case iris, rose, amber, lime, aqua, sky, violet, spectrum

    var id: String { rawValue }

    var hue: IrisHue? { IrisHue(rawValue: rawValue) }
    var label: String { hue?.label ?? "Spectrum" }

    /// Spectrum keeps the iris accent and runs the rainbow through your bubbles.
    var accent: Color { (hue ?? .iris).accent }
    var bubble: BubbleFill { hue.map { .solid($0) } ?? .spectrum }
    /// Spectrum tints its glass violet, where the arc closes.
    var tint: Color { (hue ?? .violet).bubble }
}

/// What your bubbles are filled with: the theme's colour, or the spectrum.
enum BubbleFill: Hashable, Sendable {
    case solid(IrisHue)
    /// The spectrum's deep tones, rose to aqua, behind white text.
    case spectrum

    static let spectrumColors: [Color] = [IrisHue.rose.bubble, IrisHue.violet.bubble,
                                          IrisHue.sky.bubble, IrisHue.aqua.bubble]

    var storageKey: String {
        switch self {
        case .solid(let hue): return hue.rawValue
        case .spectrum: return "spectrum"
        }
    }

    init?(storageKey: String) {
        if storageKey == "spectrum" { self = .spectrum; return }
        guard let hue = IrisHue(rawValue: storageKey) else { return nil }
        self = .solid(hue)
    }

    var label: String {
        switch self {
        case .solid(let hue): return hue.label
        case .spectrum: return "Spectrum"
        }
    }

    var style: AnyShapeStyle {
        switch self {
        case .solid(let hue): return AnyShapeStyle(hue.bubble)
        case .spectrum:
            return AnyShapeStyle(LinearGradient(colors: Self.spectrumColors,
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    static let allChoices: [BubbleFill] = IrisHue.allCases.map { .solid($0) } + [.spectrum]
}

/// Light, dark, or whatever the Mac is set to.
enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// How see-through the Liquid Glass is.
enum GlassClarity: String, CaseIterable, Identifiable, Sendable {
    /// The standard frosted glass.
    case regular
    /// Apple's clear glass: far more transparent, for a lighter look.
    case clear

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Everything the views need from the person's choices, in one value.
struct IrisStyle: Equatable, Sendable {
    var accent: Color = .accentColor
    var bubble: BubbleFill = .solid(.iris)
    /// The theme's colour in the glass and the faint wash over the window.
    var tint: Color = IrisHue.iris.bubble
    var glass: GlassClarity = .regular
    /// The conversation shows the desktop through a blur instead of solid surface.
    var seeThrough = false
}

private struct IrisStyleKey: EnvironmentKey {
    static let defaultValue = IrisStyle()
}

extension EnvironmentValues {
    var irisStyle: IrisStyle {
        get { self[IrisStyleKey.self] }
        set { self[IrisStyleKey.self] = newValue }
    }
}

/// The person's display choices, saved in UserDefaults: theme, bubble
/// colour, appearance, glass clarity, see-through window and message
/// text size (macOS has no Dynamic Type, so that one is Iris's own).
@MainActor
@Observable
final class ThemeManager {
    static let textScaleRange = 0.85...2.0
    private static let steps: [Double] = [0.85, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0]

    private enum Keys {
        static let textScale = "messages.textScale"
        static let theme = "theme.preset"
        static let appearance = "theme.appearance"
        static let glass = "theme.glass"
        static let seeThrough = "theme.seeThrough"
    }

    private let defaults = UserDefaults.standard

    var textScale: Double {
        didSet { defaults.set(textScale, forKey: Keys.textScale) }
    }
    var theme: IrisTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }
    var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    var glass: GlassClarity {
        didSet { defaults.set(glass.rawValue, forKey: Keys.glass) }
    }
    var seeThrough: Bool {
        didSet { defaults.set(seeThrough, forKey: Keys.seeThrough) }
    }

    init() {
        let saved = defaults.double(forKey: Keys.textScale)
        textScale = saved == 0 ? 1 : min(max(saved, Self.textScaleRange.lowerBound), Self.textScaleRange.upperBound)
        theme = IrisTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .iris
        appearance = AppAppearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        glass = GlassClarity(rawValue: defaults.string(forKey: Keys.glass) ?? "") ?? .regular
        seeThrough = defaults.bool(forKey: Keys.seeThrough)
    }

    /// The theme applies everywhere: accent, bubbles, glass, the window.
    var style: IrisStyle {
        IrisStyle(accent: theme.accent, bubble: theme.bubble, tint: theme.tint, glass: glass, seeThrough: seeThrough)
    }

    func resetAppearance() {
        theme = .iris
        appearance = .system
        glass = .regular
        seeThrough = false
    }

    var canGrow: Bool { textScale < Self.textScaleRange.upperBound - 0.001 }
    var canShrink: Bool { textScale > Self.textScaleRange.lowerBound + 0.001 }

    func bigger() { textScale = Self.steps.first { $0 > textScale + 0.001 } ?? Self.textScaleRange.upperBound }
    func smaller() { textScale = Self.steps.last { $0 < textScale - 0.001 } ?? Self.textScaleRange.lowerBound }
    func resetTextSize() { textScale = 1 }
}

extension View {
    /// Applies the person's theme to a window's content: accent, bubbles,
    /// glass, appearance and text size.
    @MainActor
    func irisTheme(_ theme: ThemeManager) -> some View {
        self
            .environment(\.irisStyle, theme.style)
            .environment(\.messageTextScale, theme.textScale)
            .tint(theme.style.accent)
            .preferredColorScheme(theme.appearance.colorScheme)
    }
}

// MARK: - Liquid Glass

/// How dense the glass is. `regular` sits over the window; `strong`
/// floats over moving content (the composer over the thread, notices).
enum GlassWeight {
    case regular, strong
}

extension View {
    /// The one glass material every piece of chrome is cut from. On macOS
    /// 26 it is the system's `glassEffect`; on macOS 14–15 a material with
    /// a rim; Reduce Transparency makes it opaque. Never put message text
    /// on it, never tint it, never stack it.
    func glassSurface(in shape: some Shape, weight: GlassWeight = .regular, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, weight: weight, interactive: interactive))
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let weight: GlassWeight
    let interactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.irisStyle) private var style

    func body(content: Content) -> some View {
        Group {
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
        .overlay {
            if style.glass == .clear && !reduceTransparency {
                ChromeSheen(shape: shape)
            }
        }
    }

    /// Clear glass is less tinted, so it reads as polished rather than frosted.
    private var tintAmount: Double { style.glass == .clear ? 0.18 : 0.32 }

#if compiler(>=6.2)
    @available(macOS 26.0, *)
    private var glass: Glass {
        let base: Glass = style.glass == .clear ? .clear : .regular
        let tinted = base.tint(style.tint.opacity(tintAmount))
        return interactive ? tinted.interactive() : tinted
    }
#endif

    private var material: Material {
        if style.glass == .clear { return .ultraThinMaterial }
        return weight == .strong ? .thickMaterial : .regularMaterial
    }

    @ViewBuilder
    private func fallback(_ content: Content) -> some View {
        if reduceTransparency {
            content
                .background {
                    shape.fill(Palette.surfaceSunken).overlay { shape.fill(style.tint.opacity(0.08)) }
                }
                .overlay { shape.stroke(Palette.hairline, lineWidth: 1) }
        } else {
            content
                .background {
                    // Shadows from the shape alone, not from the text and
                    // controls on top of it.
                    shape.fill(material).overlay { shape.fill(style.tint.opacity(tintAmount * 0.6)) }
                        .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                        .shadow(color: .black.opacity(0.08), radius: 12, y: 8)
                }
                .overlay { shape.stroke(Palette.glassStroke, lineWidth: 1) }
        }
    }
}

/// Polished chrome over clear glass: a bright band of reflected sky
/// across the top, a dark horizon line below the middle, a soft bounce of
/// light from the bottom, and a bright bevelled rim catching light at the
/// top-left and bottom-right corners.
private struct ChromeSheen<S: Shape>: View {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            shape.fill(LinearGradient(stops: [
                .init(color: .white.opacity(dark ? 0.34 : 0.55), location: 0),
                .init(color: .white.opacity(dark ? 0.10 : 0.18), location: 0.38),
                .init(color: .black.opacity(dark ? 0.22 : 0.10), location: 0.52),
                .init(color: .clear, location: 0.68),
                .init(color: .white.opacity(dark ? 0.12 : 0.22), location: 1)
            ], startPoint: .top, endPoint: .bottom))
            .blendMode(.overlay)
            shape.stroke(AngularGradient(stops: [
                .init(color: .white.opacity(0.95), location: 0.0),
                .init(color: .white.opacity(0.15), location: 0.18),
                .init(color: .black.opacity(0.25), location: 0.32),
                .init(color: .white.opacity(0.80), location: 0.5),
                .init(color: .white.opacity(0.15), location: 0.68),
                .init(color: .black.opacity(0.25), location: 0.82),
                .init(color: .white.opacity(0.95), location: 1.0)
            ], center: .center, angle: .degrees(-135)), lineWidth: 2)
            .clipShape(shape)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Groups glass shapes so they blend and morph into each other on macOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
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
    /// The thread fades out under the toolbar and composer on macOS 26
    /// (the scroll edge effect) instead of meeting a solid bar.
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

    /// The conversation's `surface` continues under the floating sidebar.
    /// With See-Through Window on, the desktop shows through a blur instead.
    func surfaceBackground() -> some View {
        background { SurfaceBackground().ignoresSafeArea() }
    }

    /// A panel's title bar: frosted, tinted, with a hairline under it, so
    /// the thread scrolls cleanly beneath instead of under the name.
    func panelHeaderBackground() -> some View {
        background { PanelHeaderBackground().ignoresSafeArea(edges: .top) }
    }

    /// A secondary button: glass on macOS 26, bordered before.
    @ViewBuilder
    func glassButtonStyle() -> some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
#else
        buttonStyle(.bordered)
#endif
    }

    /// A tertiary, inline action in the accent colour.
    func plainAccentButtonStyle() -> some View {
        buttonStyle(.borderless).foregroundStyle(.tint)
    }
}

private struct PanelHeaderBackground: View {
    @Environment(\.irisStyle) private var style

    var body: some View {
        Rectangle()
            .fill(.bar)
            .overlay { style.tint.opacity(0.06) }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Palette.hairline).frame(height: 1)
            }
    }
}

private struct SurfaceBackground: View {
    @Environment(\.irisStyle) private var style
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        extended(base)
    }

    @ViewBuilder
    private var base: some View {
        if style.seeThrough && !reduceTransparency {
            ZStack {
                BehindWindowBlur()
                Palette.surface.opacity(style.glass == .clear ? 0.18 : 0.42)
                style.tint.opacity(0.10)
            }
        } else {
            Palette.surface
                .overlay { style.tint.opacity(0.05) }
        }
    }

    @ViewBuilder
    private func extended(_ view: some View) -> some View {
#if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            view.backgroundExtensionEffect()
        } else {
            view
        }
#else
        view
#endif
    }
}

/// The desktop behind the window, blurred.
private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Prism

extension View {
    /// The iridescent rim: a 1 pt spectrum edge just inside the shape.
    func prismRim<S: Shape>(_ shape: S, opacity: Double = Palette.prismRimOpacity) -> some View {
        overlay {
            // A 2 pt stroke centred on the edge, clipped to the inner half.
            shape
                .stroke(LinearGradient(colors: Palette.prism,
                                       startPoint: UnitPoint(x: 0.08, y: 0.15),
                                       endPoint: UnitPoint(x: 0.92, y: 0.85)),
                        lineWidth: 2)
                .clipShape(shape)
                .opacity(opacity)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Motion

enum Motion {
    /// Hover and press colour changes.
    static let quick = Animation.easeOut(duration: 0.12)
    /// A new bubble, selection, the Whisper reveal.
    static let standard = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.18)
    static let reveal = Animation.easeInOut(duration: 0.24)
}
