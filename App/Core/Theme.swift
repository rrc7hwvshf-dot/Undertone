import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Undertone's three looks. Ink is a blue-black room with a sea-glass lamp; Daylight is cool white with
/// deep green; Paper is warm stock with rust.
struct Palette: Equatable {
    let isDark: Bool
    let page: UIColor
    let raised: UIColor
    let text: UIColor
    let quiet: UIColor
    let line: UIColor
    let accent: UIColor
    let onAccent: UIColor
    let added: UIColor
    let removed: UIColor

    static let ink = Palette(isDark: true, page: UIColor(hex: 0x11161C), raised: UIColor(hex: 0x1B222A), text: UIColor(hex: 0xE8EAE5), quiet: UIColor(hex: 0x97A2AB), line: UIColor(hex: 0x2B343D), accent: UIColor(hex: 0x8FC9B4), onAccent: UIColor(hex: 0x10201A), added: UIColor(hex: 0x8FC9B4), removed: UIColor(hex: 0xE39A8D))
    static let daylight = Palette(isDark: false, page: UIColor(hex: 0xFAFBF9), raised: UIColor(hex: 0xEEF2EE), text: UIColor(hex: 0x1A2320), quiet: UIColor(hex: 0x5E6A65), line: UIColor(hex: 0xDCE3DE), accent: UIColor(hex: 0x1D6B58), onAccent: UIColor(hex: 0xFFFFFF), added: UIColor(hex: 0x1D6B58), removed: UIColor(hex: 0xA63D2B))
    static let paper = Palette(isDark: false, page: UIColor(hex: 0xF3E9D7), raised: UIColor(hex: 0xE9DCC5), text: UIColor(hex: 0x382D22), quiet: UIColor(hex: 0x6E5D49), line: UIColor(hex: 0xD8C8AB), accent: UIColor(hex: 0x8A4324), onAccent: UIColor(hex: 0xFFF8EC), added: UIColor(hex: 0x3F6B3A), removed: UIColor(hex: 0x9C3A22))

    static func resolve(_ choice: ThemeChoice, system: ColorScheme) -> Palette {
        switch choice {
        case .ink: return .ink
        case .daylight: return .daylight
        case .paper: return .paper
        case .system: return system == .dark ? .ink : .daylight
        }
    }

    var pageColor: Color { Color(uiColor: page) }
    var raisedColor: Color { Color(uiColor: raised) }
    var textColor: Color { Color(uiColor: text) }
    var quietColor: Color { Color(uiColor: quiet) }
    var lineColor: Color { Color(uiColor: line) }
    var accentColor: Color { Color(uiColor: accent) }
    var onAccentColor: Color { Color(uiColor: onAccent) }
    var addedColor: Color { Color(uiColor: added) }
    var removedColor: Color { Color(uiColor: removed) }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.ink }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension WritingFont {
    func uiFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular).fontDescriptor
        let design: UIFontDescriptor.SystemDesign
        switch self { case .serif: design = .serif; case .sans: design = .default; case .rounded: design = .rounded; case .mono: design = .monospaced }
        var d = base.withDesign(design) ?? base
        if italic, let i = d.withSymbolicTraits(bold ? [.traitItalic, .traitBold] : .traitItalic) { d = i }
        return UIFont(descriptor: d, size: size)
    }
    var design: Font.Design {
        switch self { case .serif: .serif; case .sans: .default; case .rounded: .rounded; case .mono: .monospaced }
    }
}

/// Applies the palette to a screen and everything presented from it.
struct Themed: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var system

    func body(content: Content) -> some View {
        let p = Palette.resolve(app.settings.theme, system: system)
        content
            .environment(\.palette, p)
            .tint(p.accentColor)
            .foregroundStyle(p.textColor)
            .preferredColorScheme(app.settings.theme == .system ? nil : (p.isDark ? .dark : .light))
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }

    /// A list or form that sits on the page colour.
    func pageBackground(_ p: Palette) -> some View {
        scrollContentBackground(.hidden).background(p.pageColor.ignoresSafeArea())
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 22)
            .frame(minHeight: 50)
            .foregroundStyle(palette.onAccentColor)
            .background(palette.accentColor, in: Capsule())
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.palette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .foregroundStyle(palette.textColor)
            .background(palette.raisedColor, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The mark: a text cursor standing in a sound wave.
struct UndertoneMark: View {
    @Environment(\.palette) private var palette
    var height: CGFloat = 40
    private let bars: [CGFloat] = [0.28, 0.5, 0.36, 1, 0.42, 0.6, 0.24]
    var body: some View {
        HStack(alignment: .center, spacing: height * 0.11) {
            ForEach(Array(bars.enumerated()), id: \.offset) { i, h in
                Capsule()
                    .fill(i == 3 ? palette.accentColor : palette.textColor.opacity(0.55))
                    .frame(width: height * 0.09, height: height * h)
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
enum Haptic {
    static var enabled = true
    static func tap() { if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func soft() { if enabled { UIImpactFeedbackGenerator(style: .soft).impactOccurred() } }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func warning() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
}

enum Format {
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s) sec" }
        if s < 3600 { return s % 60 == 0 || s > 600 ? "\((s + 30) / 60) min" : "\(s / 60) min \(s % 60) sec" }
        return "\(s / 3600) h \((s % 3600) / 60) min"
    }
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    static func words(_ n: Int) -> String { n == 1 ? "1 word" : "\(n.formatted()) words" }
    static func bytes(_ n: Int) -> String { Int64(n).formatted(.byteCount(style: .file)) }
    static func ago(_ d: Date) -> String {
        Date().timeIntervalSince(d) < 60 ? "just now" : d.formatted(.relative(presentation: .named))
    }
}
