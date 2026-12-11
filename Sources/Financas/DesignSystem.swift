import SwiftUI
import CoreText
#if os(macOS)
import AppKit
private typealias PlatformColor = NSColor
private typealias PlatformImage = NSImage
#else
import UIKit
private typealias PlatformColor = UIColor
private typealias PlatformImage = UIImage
#endif

/// The tokens of the "apps pessoais" design system, with orange as this app's color.
enum AppBrand {
    static let canvas = adaptive(dark: (11, 11, 13, 1), light: (244, 243, 241, 1))
    static let ambientWarm = adaptive(dark: (252, 160, 82, 0.16), light: (252, 160, 82, 0.18))
    static let ambientCool = adaptive(dark: (120, 132, 170, 0.12), light: (120, 132, 170, 0.10))
    static let tile = adaptive(dark: (255, 255, 255, 0.07), light: (255, 255, 255, 0.66))
    static let well = adaptive(dark: (255, 255, 255, 0.05), light: (0, 0, 0, 0.04))
    static let lens = adaptive(dark: (255, 255, 255, 0.14), light: (0, 0, 0, 0.06))
    static let accent = adaptive(dark: (252, 160, 82, 1), light: (252, 160, 82, 1))
    static let accentInk = adaptive(dark: (252, 160, 82, 1), light: (168, 82, 14, 1))
    static let accentSoft = adaptive(dark: (252, 160, 82, 0.16), light: (252, 160, 82, 0.20))
    static let onAccent = Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)
    static let ink = adaptive(dark: (245, 245, 247, 1), light: (29, 29, 31, 1))
    static let inkSecondary = adaptive(dark: (199, 199, 204, 1), light: (66, 66, 69, 1))
    static let inkMuted = adaptive(dark: (161, 161, 166, 1), light: (99, 99, 104, 1))
    static let line = adaptive(dark: (255, 255, 255, 0.10), light: (0, 0, 0, 0.09))
    static let cell = adaptive(dark: (255, 255, 255, 0.13), light: (0, 0, 0, 0.09))
    static let error = adaptive(dark: (255, 138, 128, 1), light: (179, 38, 30, 1))
    /// Category colors, validated for color blindness and contrast on each theme's tile. Only charts use them.
    static let chart = [
        adaptive(dark: (57, 135, 229, 1), light: (42, 120, 214, 1)),
        adaptive(dark: (217, 89, 38, 1), light: (235, 104, 52, 1)),
        adaptive(dark: (25, 158, 112, 1), light: (27, 175, 122, 1)),
        adaptive(dark: (201, 133, 0, 1), light: (237, 161, 0, 1)),
        adaptive(dark: (213, 81, 129, 1), light: (232, 123, 164, 1)),
        adaptive(dark: (0, 131, 0, 1), light: (0, 131, 0, 1)),
        adaptive(dark: (144, 133, 233, 1), light: (98, 80, 214, 1)),
    ]
    /// What glass becomes when the system asks for reduced transparency.
    static let opaqueGlass = adaptive(dark: (44, 44, 46, 1), light: (255, 255, 255, 1))

    private typealias RGBA = (CGFloat, CGFloat, CGFloat, CGFloat)

    private static func adaptive(dark: RGBA, light: RGBA) -> Color {
        let make = { (v: RGBA) in PlatformColor(red: v.0 / 255, green: v.1 / 255, blue: v.2 / 255, alpha: v.3) }
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { appearance in
            make(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
        #else
        return Color(uiColor: UIColor { traits in make(traits.userInterfaceStyle == .dark ? dark : light) })
        #endif
    }
}

/// Static instances of Fraunces and IBM Plex Sans (see Fonts/OFL.txt): iOS can't load the web fonts.
enum AppFont {
    static let display = "FinancasFraunces-Display"
    static let mark = "FinancasFraunces-Mark"

    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        let name = switch weight {
        case .semibold, .bold: "FinancasSans-SemiBold"
        case .medium: "FinancasSans-Medium"
        default: "FinancasSans-Regular"
        }
        return .custom(name, size: size, relativeTo: style)
    }

    static func serif(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        .custom(display, size: size, relativeTo: style)
    }

    static let body = sans(16)
    static let rowTitle = sans(16, .medium)
    static let control = sans(15, .medium, relativeTo: .subheadline)
    static let caption = sans(13, relativeTo: .caption)
    static let eyebrow = sans(12, .semibold, relativeTo: .caption)

    #if os(macOS)
    /// iOS declares the fonts in Info.plist; the Mac app has no such key for a SwiftPM build.
    static func register() {
        for name in [display, mark, "FinancasSans-Regular", "FinancasSans-Medium", "FinancasSans-SemiBold"] {
            guard let url = AppResource.url(name, ext: "ttf", folder: "Fonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
    #endif
}

/// Files shipped with the app: flat in the iOS bundle, in folders in the Mac app and in `swift run`.
enum AppResource {
    static func url(_ name: String, ext: String, folder: String) -> URL? {
        let main = Bundle.main
        if let url = main.url(forResource: name, withExtension: ext) { return url }
        if let url = main.url(forResource: name, withExtension: ext, subdirectory: folder) { return url }
        let package = main.bundleURL.appendingPathComponent("Financas_Financas.bundle/\(folder)/\(name).\(ext)")
        return FileManager.default.fileExists(atPath: package.path) ? package : nil
    }
}

extension String {
    /// Words that keep their case when the interface lowercases a stored label.
    private static let keptCase = ["PIX", "SaaS", "PLR", "IA", "SQLite"]

    /// A stored label as the interface shows it. Only for display: the stored text must stay as it is,
    /// because statuses, payment methods and categories are read back from the database by that text.
    var display: String {
        var result = lowercased(with: Locale(identifier: "pt_BR"))
        for word in Self.keptCase {
            result = result.replacingOccurrences(of: "\\b\(word.lowercased())\\b", with: word, options: .regularExpression)
        }
        return result
    }
}

extension BudgetMonth {
    var displayTitle: String { title.display }
}

extension AppFormat {
    static let dayAndMonth: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateFormat = "d 'de' MMMM"
        return formatter
    }()
}

// MARK: - Layers

/// Layer one: the canvas with the light that gives the glass something to refract.
struct BrandBackground: View {
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                AppBrand.canvas
                RadialGradient(colors: [AppBrand.ambientWarm, .clear], center: UnitPoint(x: 0.92, y: -0.06), startRadius: 0, endRadius: max(size.width, size.height) * 0.62)
                RadialGradient(colors: [AppBrand.ambientCool, .clear], center: UnitPoint(x: -0.06, y: 1.04), startRadius: 0, endRadius: max(size.width, size.height) * 0.5)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Layer two: where anything worth reading lives. No blur, no border, no shadow.
    func tile(cornerRadius: CGFloat = 28, fill: Color = AppBrand.tile) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Layer three: controls floating over the content.
    func glass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive))
    }

    func pointerCursor() -> some View {
        #if os(macOS)
        onHover { hovering in
            if hovering { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        #else
        self
        #endif
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let tint: Color?
    let interactive: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(tint ?? AppBrand.opaqueGlass, in: shape)
        } else if #available(macOS 26.0, iOS 26.0, *) {
            #if os(macOS)
            // On the Mac, glass applied to a view inside a scroll view is drawn over that view's
            // own text and symbols. Behind the view, it leaves them alone.
            content.background { Color.clear.glassEffect(style, in: shape) }
            #else
            content.glassEffect(style, in: shape)
            #endif
        } else {
            content
                .background { fallback }
                .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private var style: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        return interactive ? glass.interactive() : glass
    }

    @ViewBuilder private var fallback: some View {
        if let tint { shape.fill(tint) } else { shape.fill(.ultraThinMaterial) }
    }
}

/// A light veil under a bar floating at the bottom, so what scrolls behind does not fight its
/// glass. It grows toward the edge and never turns solid.
struct BottomBlur: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency { Rectangle().fill(AppBrand.canvas) } else { Rectangle().fill(.ultraThinMaterial) }
        }
        .mask(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }
}

/// Lets neighboring glass shapes blend into each other, where the system offers that.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: () -> Content
    var body: some View {
        #if os(macOS)
        // The Mac draws a container's glass over the text of the views inside it.
        content()
        #else
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
        #endif
    }
}

// MARK: - Actions

/// Pills in the system's three kinds of glass. One `primary` per screen.
struct GlassPillStyle: ButtonStyle {
    enum Kind { case regular, primary, destructive }
    var kind: Kind = .regular
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.control)
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .foregroundStyle(foreground)
            .contentShape(Capsule())
            .glass(Capsule(), tint: kind == .primary ? AppBrand.accent : nil)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .regular: AppBrand.ink
        case .primary: AppBrand.onAccent
        case .destructive: AppBrand.error
        }
    }
}

extension View {
    func brandAction(_ kind: GlassPillStyle.Kind = .regular, fullWidth: Bool = false) -> some View {
        buttonStyle(GlassPillStyle(kind: kind, fullWidth: fullWidth)).pointerCursor()
    }
}

/// A 44 pt round glass button.
struct GlassIconButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17))
                .foregroundStyle(AppBrand.ink)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glass(Circle())
        }
        .buttonStyle(PressableStyle())
        .pointerCursor()
        .accessibilityLabel(title)
    }
}

// MARK: - Text

extension Text {
    /// A title with the app's color on its final mark.
    static func titled(_ title: String, mark: String = ".") -> Text {
        Text("\(title)\(Text(mark).foregroundColor(AppBrand.accentInk))")
    }
}

/// The title that opens a screen, on the left, followed by what the screen offers.
struct ScreenTitle<Actions: View>: View {
    var eyebrow: String?
    let title: String
    var subtitle: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let eyebrow { Text(eyebrow).font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted) }
            Text.titled(title)
                .font(AppFont.serif(36, relativeTo: .largeTitle))
                .tracking(-0.5)
                .foregroundStyle(AppBrand.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let subtitle {
                Text(subtitle)
                    .font(AppFont.sans(15, relativeTo: .subheadline))
                    .foregroundStyle(AppBrand.inkSecondary)
                    .contentTransition(.opacity)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { actions } }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }
}

extension ScreenTitle where Actions == EmptyView {
    init(eyebrow: String? = nil, title: String, subtitle: String? = nil) {
        self.init(eyebrow: eyebrow, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// The quiet line above a group of content. Screens have one loud thing, the hero; the rest whispers.
struct SectionTitle<Trailing: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(AppFont.eyebrow).foregroundStyle(AppBrand.inkSecondary)
            if let caption { Text(caption).font(AppFont.sans(12, relativeTo: .caption)).foregroundStyle(AppBrand.inkMuted).lineLimit(1) }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 6)
        .padding(.top, 14)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(title: String, caption: String? = nil) {
        self.init(title: title, caption: caption) { EmptyView() }
    }
}

// MARK: - Content

/// A label over a value, for the details under a hero.
struct HeroStat: View {
    @Environment(\.hideAmounts) private var hideAmounts
    let title: String
    let value: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AppFont.sans(12, .medium, relativeTo: .caption)).foregroundStyle(AppBrand.inkMuted)
            AnimatedMoney(value: value, hidden: hideAmounts)
                .font(AppFont.sans(14, .semibold, relativeTo: .footnote))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(AppBrand.ink)
        }
    }
}

/// What opens a main screen: the number that answers its question, straight on the canvas and
/// larger than anything else. Whatever the screen can do sits beside it, in one menu; where
/// there is room and no add button, the action used most also gets a pill.
struct ScreenHero<Value: View, Details: View, Actions: View>: View {
    @Environment(\.compactLayout) private var compact
    let label: String
    /// The screen's main action. Hidden on the phone, where the add button offers it.
    var primary: (title: String, action: () -> Void)?
    var showsMenu = true
    @ViewBuilder let value: Value
    @ViewBuilder let details: Details
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(label).font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted).contentTransition(.opacity)
                Spacer(minLength: 8)
                if let primary, !compact { Button(primary.title, action: primary.action).brandAction() }
                if showsMenu { menu }
            }
            .frame(minHeight: 44)
            value
                .font(AppFont.serif(compact ? 52 : 60, relativeTo: .largeTitle))
                .tracking(-1.2)
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(AppBrand.ink)
            details
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.bottom, 12)
    }

    private var menu: some View {
        Menu { actions } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AppBrand.ink)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glass(Circle())
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointerCursor()
        .accessibilityLabel("mais ações")
    }
}

extension ScreenHero where Actions == EmptyView {
    init(label: String, primary: (title: String, action: () -> Void)? = nil, @ViewBuilder value: () -> Value, @ViewBuilder details: () -> Details) {
        self.init(label: label, primary: primary, showsMenu: false, value: value, details: details) { EmptyView() }
    }
}

/// A tinted tile with a number of its own, for a figure that must not be read as part of the hero.
struct HeroMetric<Value: View, Details: View>: View {
    let label: String
    var fill: Color = AppBrand.tile
    @ViewBuilder let value: Value
    @ViewBuilder let details: Details

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(AppFont.eyebrow).foregroundStyle(fill == AppBrand.tile ? AppBrand.inkMuted : AppBrand.inkSecondary)
            value
                .font(AppFont.serif(48, relativeTo: .largeTitle))
                .tracking(-0.9)
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(AppBrand.ink)
            details
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile(fill: fill)
    }
}

/// One figure in a list of figures: what it is on the left, how much on the right.
struct FigureRow: View {
    @Environment(\.hideAmounts) private var hideAmounts
    let title: String
    var detail: String?
    let value: Double

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(AppFont.rowTitle).foregroundStyle(AppBrand.ink).lineLimit(1)
                if let detail { Text(detail).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted).lineLimit(1) }
            }
            Spacer(minLength: 8)
            AnimatedMoney(value: value, hidden: hideAmounts)
                .font(AppFont.rowTitle).monospacedDigit().foregroundStyle(AppBrand.ink).lineLimit(1).fixedSize()
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }
}

/// Rows in one tile. Put a `RowDivider` between them.
struct RowTile<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 16).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tile(cornerRadius: 24)
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(AppBrand.line).frame(height: 0.5) }
}

/// A row that does something when tapped: the quiet replacement for a pile of buttons.
struct ActionRow: View {
    let title: String
    var detail: String?
    var systemImage: String?
    var role: ButtonRole?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(AppFont.rowTitle).foregroundStyle(role == .destructive ? AppBrand.error : AppBrand.ink)
                    if let detail { Text(detail).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 15, weight: .medium)).foregroundStyle(role == .destructive ? AppBrand.error : AppBrand.inkMuted)
                }
            }
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.35)
        }
        .buttonStyle(PressableStyle())
        .pointerCursor()
    }
}

/// A line of text in a tile, for when there is nothing to list yet.
struct EmptyNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(AppFont.body).foregroundStyle(AppBrand.inkSecondary)
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .tile(cornerRadius: 24)
    }
}

/// A status never relies on color: a filled, half or empty mark, always beside its text.
struct StatusMark: View {
    enum Progress { case done, partial, open }
    let text: String
    let progress: Progress

    var body: some View {
        HStack(spacing: 6) {
            mark.frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).font(AppFont.caption).lineLimit(1)
        }
        .foregroundStyle(AppBrand.inkMuted)
    }

    @ViewBuilder private var mark: some View {
        switch progress {
        case .done:
            Circle().fill(AppBrand.inkMuted)
        case .open:
            Circle().strokeBorder(AppBrand.inkMuted, lineWidth: 1.5)
        case .partial:
            ZStack {
                Circle().strokeBorder(AppBrand.inkMuted, lineWidth: 1.5)
                Circle().fill(AppBrand.inkMuted).mask(alignment: .leading) {
                    Rectangle().frame(width: 4)
                }
            }
        }
    }
}

extension ExpenseStatus {
    var progress: StatusMark.Progress {
        switch self {
        case .paid, .prepaid: .done
        case .invoice: .partial
        case .pending: .open
        }
    }
}

/// Name and detail on the left; amount and status on the right. Tapping opens the editor.
struct EntryRow<Trailing: View>: View {
    let title: String
    let detail: String
    let amount: String
    var status: StatusMark?
    let action: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(AppFont.rowTitle).foregroundStyle(AppBrand.ink).lineLimit(1)
                        if !detail.isEmpty { Text(detail).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted).lineLimit(2) }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(amount).font(AppFont.rowTitle).monospacedDigit().foregroundStyle(AppBrand.ink).lineLimit(1).fixedSize()
                        status
                    }
                }
                .frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .pointerCursor()
            trailing
        }
    }
}

extension EntryRow where Trailing == EmptyView {
    init(title: String, detail: String, amount: String, status: StatusMark? = nil, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, amount: amount, status: status, action: action) { EmptyView() }
    }
}

/// Rows in one card, under a title and an optional total.
struct ListGroup<Item: Identifiable, Row: View>: View {
    let title: String
    var total: String?
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: title) {
                    if let total { Text(total).font(AppFont.sans(13, relativeTo: .caption)).monospacedDigit().foregroundStyle(AppBrand.inkMuted) }
                }
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        row(item)
                        if item.id != items.last?.id { RowDivider() }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 2)
                .tile(cornerRadius: 24)
            }
        }
    }
}

/// Progress toward a countable goal: one cell per unit, the partial one in the app's color.
struct ProgressCells: View {
    let value: Double
    let total: Int

    /// How full each cell is, from 0 to 1.
    static func fill(value: Double, total: Int) -> [Double] {
        (0..<max(total, 0)).map { min(max(value - Double($0), 0), 1) }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(Self.fill(value: value, total: total).enumerated()), id: \.offset) { _, fill in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill >= 1 ? AppBrand.ink : AppBrand.cell)
                    .overlay(alignment: .leading) {
                        if fill > 0 && fill < 1 {
                            GeometryReader { geometry in
                                Rectangle().fill(AppBrand.accent).frame(width: geometry.size.width * fill)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .frame(height: 22)
            }
        }
    }
}

/// Filters that scroll edge to edge.
struct ChipPicker<Value: Hashable & Identifiable>: View {
    @Binding var selection: Value
    let options: [Value]
    let title: (Value) -> String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(options) { option in chip(option) }
                }
                .padding(.horizontal, 16)
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .padding(.horizontal, -16)
    }

    @ViewBuilder private func chip(_ option: Value) -> some View {
        let selected = option == selection
        Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = option } } label: {
            Group {
                if selected {
                    label(option).foregroundStyle(AppBrand.canvas).background(AppBrand.ink, in: Capsule())
                } else {
                    label(option).foregroundStyle(AppBrand.inkSecondary).glass(Capsule())
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .pointerCursor()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func label(_ option: Value) -> some View {
        Text(title(option))
            .font(AppFont.sans(14, .medium, relativeTo: .subheadline))
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
    }
}

/// The number at the top of a form, the first thing to fill in.
struct MetricField: View {
    let title: String
    var prefix = "R$"
    @Binding var value: Double
    @State private var text = ""

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(AppFont.eyebrow).foregroundStyle(AppBrand.inkSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(prefix)
                TextField("0", text: $text)
                    .fixedSize()
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .textFieldStyle(.plain)
            }
            .font(AppFont.serif(48, relativeTo: .largeTitle))
            .tracking(-0.9)
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(AppBrand.ink)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .listRowBackground(Color.clear)
        .onAppear { text = value == 0 ? "" : NumberInput.string(from: value) }
        .onChange(of: text) { _, newValue in value = NumberInput.double(from: newValue) ?? 0 }
    }
}

/// Text in a form explaining the row above it, outside any card.
struct FormNote: View {
    let text: String
    var isError = false
    init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }
    var body: some View {
        Text(text)
            .font(AppFont.caption)
            .foregroundStyle(isError ? AppBrand.error : AppBrand.inkSecondary)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }
}

/// The app's mark: the initial and its dot on the canvas.
struct BrandMark: View {
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.23, style: .continuous).fill(Color(red: 11 / 255, green: 11 / 255, blue: 13 / 255))
                Text("f\(Text(".").foregroundColor(Color(red: 252 / 255, green: 160 / 255, blue: 82 / 255)))")
                    .font(.custom(AppFont.mark, size: side * 0.72))
                    .foregroundStyle(Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255))
            }
            .frame(width: side, height: side)
        }
        .accessibilityHidden(true)
    }
}

/// Tostão, the person's finance agent, as he looks everywhere else: a furry orange square.
struct Tostao: View {
    private static let image: PlatformImage? = {
        guard let url = AppResource.url("tostao", ext: "png", folder: "Art") else { return nil }
        #if os(macOS)
        return NSImage(contentsOf: url)
        #else
        return UIImage(contentsOfFile: url.path)
        #endif
    }()

    var body: some View {
        if let image = Self.image {
            #if os(macOS)
            Image(nsImage: image).resizable().scaledToFit().accessibilityHidden(true)
            #else
            Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true)
            #endif
        }
    }
}

#if os(macOS)
extension AppBrand {
    /// Template artwork lets macOS choose the correct color for the menu bar.
    static let menuBarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let font = NSFont(name: AppFont.mark, size: 17) ?? .systemFont(ofSize: 15, weight: .bold)
            let text = NSAttributedString(string: "f.", attributes: [.font: font, .foregroundColor: NSColor.black])
            let size = text.size()
            text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tostão"
        return image
    }()
}
#endif
