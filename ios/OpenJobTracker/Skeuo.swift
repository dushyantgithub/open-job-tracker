import SwiftUI
import UIKit

// The job-hunter's desk: a green leather blotter under walnut leather bars with gold
// stitching, jobs typed on index cards, settings on manila stock, brass keys for the
// main actions, rubber stamps for status and a mechanical counter for drafts left.
// Every material here is drawn in code, so the app needs no image assets.

enum Skeuo {
    // MARK: Palette
    static let blotter = Color(hex:0x1F3D2F)
    static let blotterDeep = Color(hex:0x10241A)
    static let leather = UIColor(hex:0x3A2819)
    static let leatherDeep = UIColor(hex:0x2A1C11)
    static let stitchUI = UIColor(hex:0xC9A66B)
    static let foilUI = UIColor(hex:0xE4C47E)
    static let foil = Color(uiColor:foilUI)
    static let parchment = Color(hex:0xF1E7CD)

    static let manila = Color(hex:0xEEDFB4)
    static let manilaLight = Color(hex:0xF5EACB)
    static let manilaShade = Color(hex:0xD9C695)
    static let card = Color(hex:0xFCF8EC)
    static let cardRule = Color(hex:0xC8463D)
    static let cardLine = Color(hex:0x6F94C4)
    static let rule = Color(hex:0xC9B68A)
    static let well = Color(hex:0xFFFBF0)

    static let ink = Color(hex:0x2B2118)
    static let inkSoft = Color(hex:0x5E4E3C)
    static let inkGreen = Color(hex:0x0B5A4A)

    static let brassRim = Color(hex:0x5E4216)

    enum StampInk {
        static let red = Color(hex:0xA3271F)
        static let blue = Color(hex:0x1E4D8C)
        static let green = Color(hex:0x2D6A3B)
        static let sepia = Color(hex:0x6B4A2B)
    }

    static func stampInk(_ status: String) -> Color {
        switch status {
        case "Pending Submit": StampInk.blue
        case "Discarded", "Draft expired", "Couldn’t prepare draft": StampInk.red
        case "Submitted": StampInk.green
        default: StampInk.sepia
        }
    }

    // MARK: Type
    /// American Typewriter ships with iOS. It scales with Dynamic Type through `relativeTo`.
    static func typed(_ size: CGFloat, _ style: Font.TextStyle, weight: TypeWeight = .semibold) -> Font {
        .custom(weight.fontName, size:size, relativeTo:style)
    }

    enum TypeWeight {
        case regular, semibold, bold
        var fontName: String {
            switch self {
            case .regular: "AmericanTypewriter"
            case .semibold: "AmericanTypewriter-Semibold"
            case .bold: "AmericanTypewriter-Bold"
            }
        }
    }

    static func typedUIFont(_ size: CGFloat, _ style: UIFont.TextStyle, weight: TypeWeight) -> UIFont {
        let base = UIFont(name:weight.fontName, size:size) ?? .systemFont(ofSize:size, weight:.semibold)
        return UIFontMetrics(forTextStyle:style).scaledFont(for:base)
    }

    // MARK: Bars
    /// Walnut leather navigation and tab bars with a gold stitch along their inner edge.
    static func installChrome() {
        let engraved = NSShadow()
        engraved.shadowColor = UIColor.black.withAlphaComponent(0.65)
        engraved.shadowOffset = CGSize(width:0, height:-1)
        engraved.shadowBlurRadius = 0

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(patternImage:Grain.leather)
        nav.shadowColor = stitchUI
        nav.shadowImage = Grain.stitch
        nav.titleTextAttributes = [
            .foregroundColor: foilUI, .shadow: engraved,
            .font: typedUIFont(18, .headline, weight:.semibold),
        ]
        nav.largeTitleTextAttributes = [
            .foregroundColor: foilUI, .shadow: engraved,
            .font: typedUIFont(30, .largeTitle, weight:.bold),
        ]
        let buttons = UIBarButtonItemAppearance()
        buttons.normal.titleTextAttributes = [.foregroundColor: foilUI]
        buttons.disabled.titleTextAttributes = [.foregroundColor: foilUI.withAlphaComponent(0.4)]
        nav.buttonAppearance = buttons
        nav.doneButtonAppearance = buttons
        nav.backButtonAppearance = buttons

        let navBar = UINavigationBar.appearance()
        navBar.standardAppearance = nav
        navBar.compactAppearance = nav
        navBar.scrollEdgeAppearance = nav
        navBar.compactScrollEdgeAppearance = nav
        navBar.tintColor = foilUI

        let searchField = UISearchTextField.appearance(whenContainedInInstancesOf:[UINavigationBar.self])
        searchField.backgroundColor = UIColor(hex:0xF5EACB)
        searchField.textColor = UIColor(hex:0x2B2118)

        let item = UITabBarItemAppearance()
        let resting = UIColor(hex:0xF1E7CD).withAlphaComponent(0.62)
        item.normal.iconColor = resting
        item.normal.titleTextAttributes = [.foregroundColor: resting]
        item.selected.iconColor = foilUI
        item.selected.titleTextAttributes = [.foregroundColor: foilUI]

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(patternImage:Grain.leatherDeep)
        tab.shadowColor = stitchUI
        tab.shadowImage = Grain.stitch
        tab.stackedLayoutAppearance = item
        tab.inlineLayoutAppearance = item
        tab.compactInlineLayoutAppearance = item
        let tabBar = UITabBar.appearance()
        tabBar.standardAppearance = tab
        tabBar.scrollEdgeAppearance = tab
    }
}

// MARK: - Materials

enum Grain {
    /// A repeatable speckle tile. Specks are light and dark dots, so the same tile reads
    /// as felt, paper or leather depending on the colour underneath.
    static func tile(size: CGFloat, base: UIColor?, specks: Int, seed: UInt64, light: CGFloat, dark: CGFloat,
                     maxDot: CGFloat = 1.4) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = base != nil
        return UIGraphicsImageRenderer(size:CGSize(width:size, height:size), format:format).image { context in
            let cg = context.cgContext
            if let base {
                base.setFill()
                cg.fill(CGRect(x:0, y:0, width:size, height:size))
            }
            var random = SeededRandom(seed:seed)
            for _ in 0..<specks {
                let x = CGFloat.random(in:0..<size, using:&random)
                let y = CGFloat.random(in:0..<size, using:&random)
                let dot = CGFloat.random(in:0.4...maxDot, using:&random)
                let color = Bool.random(using:&random) ? UIColor.white.withAlphaComponent(light) : UIColor.black.withAlphaComponent(dark)
                color.setFill()
                cg.fillEllipse(in:CGRect(x:x, y:y, width:dot, height:dot))
            }
        }
    }

    static let felt = tile(size:128, base:nil, specks:1500, seed:7, light:0.05, dark:0.14)
    static let paper = tile(size:128, base:nil, specks:700, seed:11, light:0.25, dark:0.07, maxDot:1.1)
    static let leather = tile(size:96, base:Skeuo.leather, specks:2200, seed:3, light:0.06, dark:0.22, maxDot:2.2)
    static let leatherDeep = tile(size:96, base:Skeuo.leatherDeep, specks:2200, seed:5, light:0.05, dark:0.25, maxDot:2.2)

    /// Horizontal hairlines for brushed brass.
    static let brushed: UIImage = {
        let size = CGSize(width:160, height:64)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(size:size, format:format).image { context in
            var random = SeededRandom(seed:19)
            for _ in 0..<90 {
                let y = CGFloat.random(in:0..<size.height, using:&random)
                let x = CGFloat.random(in:-40..<size.width, using:&random)
                let length = CGFloat.random(in:30...140, using:&random)
                let alpha = CGFloat.random(in:0.04...0.12, using:&random)
                (Bool.random(using:&random) ? UIColor.white : UIColor.black).withAlphaComponent(alpha).setFill()
                context.cgContext.fill(CGRect(x:x, y:y, width:length, height:0.5))
            }
        }
    }()

    /// A dashed stitch, tiled along the edge of the bars and tinted by the bar's shadow colour.
    static let stitch: UIImage = {
        let size = CGSize(width:9, height:3)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let image = UIGraphicsImageRenderer(size:size, format:format).image { context in
            UIColor.black.setFill()
            context.cgContext.fill(CGRect(x:0, y:1, width:5.5, height:1.2))
        }
        return image.resizableImage(withCapInsets:.zero, resizingMode:.tile).withRenderingMode(.alwaysTemplate)
    }()
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The desk surface behind every screen.
struct BlotterBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors:[Skeuo.blotter, Skeuo.blotterDeep], startPoint:.top, endPoint:.bottom)
            Image(uiImage:Grain.felt).resizable(resizingMode:.tile)
            RadialGradient(colors:[.clear, .black.opacity(0.35)], center:.center, startRadius:160, endRadius:720)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Manila stock for settings, forms and detail sections.
struct ManilaBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors:[Skeuo.manilaLight, Skeuo.manila], startPoint:.top, endPoint:.bottom)
            Image(uiImage:Grain.paper).resizable(resizingMode:.tile).blendMode(.multiply)
        }
    }
}

/// A ruled index card: one red header rule and faint blue lines.
struct IndexCardBackground: View {
    var body: some View {
        ZStack(alignment:.topLeading) {
            Skeuo.card
            Canvas { context, size in
                // The red rule sits above the content so it never crosses the job title.
                context.fill(Path(CGRect(x:0, y:6, width:size.width, height:1)), with:.color(Skeuo.cardRule.opacity(0.5)))
                var y: CGFloat = 30
                while y < size.height - 4 {
                    context.fill(Path(CGRect(x:0, y:y, width:size.width, height:0.6)), with:.color(Skeuo.cardLine.opacity(0.14)))
                    y += 22
                }
            }
            Image(uiImage:Grain.paper).resizable(resizingMode:.tile).blendMode(.multiply).opacity(0.7)
        }
    }
}

/// Brushed brass, used for the counter bezel.
struct BrassFace: View {
    var body: some View {
        ZStack {
            LinearGradient(colors:[Color(hex:0xF0D592), Color(hex:0xC99A45), Color(hex:0xE3C077), Color(hex:0xA87A33)],
                           startPoint:.topLeading, endPoint:.bottomTrailing)
            Image(uiImage:Grain.brushed).resizable(resizingMode:.tile)
        }
    }
}

// MARK: - Screens and sections

extension View {
    /// Puts a list or form on the desk. Apply it straight after the List or Form, before
    /// navigation and toolbar modifiers, so toolbar items keep the bar's gold tint while
    /// in-page controls, alerts and dialogs use the darker ink.
    func deskScreen() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background { BlotterBackground() }
            .tint(Skeuo.inkGreen)
            .foregroundStyle(Skeuo.ink)
            .textFieldStyle(InkWellFieldStyle())
    }

    /// Manila row background for every row in a section.
    func onManila() -> some View {
        self.listRowBackground(ManilaBackground()).listRowSeparatorTint(Skeuo.rule)
    }

    /// Index-card row background for a job.
    func onIndexCard() -> some View {
        self.listRowBackground(IndexCardBackground()).listRowSeparator(.hidden)
    }
}

/// Section with an engraved gold header and a footer note set onto the blotter.
struct DeskSection<Content: View>: View {
    let title: String?
    let footer: String?
    let content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        Section {
            content
        } header: {
            if let title { EngravedHeader(title) }
        } footer: {
            if let footer { BlotterNote(footer) }
        }
        .onManila()
    }
}

struct EngravedHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Skeuo.typed(15, .subheadline))
            .foregroundStyle(Skeuo.foil)
            .shadow(color:.black.opacity(0.7), radius:0, x:0, y:-1)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

struct BlotterNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Skeuo.parchment.opacity(0.86))
    }
}

/// Secondary notes inside a card or manila row.
struct MarginNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Skeuo.inkSoft)
    }
}

/// Error text in red typewriter ink.
struct InkError: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage:"exclamationmark.triangle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(Skeuo.StampInk.red)
    }
}

// MARK: - Controls

/// Physical keys: brass for the main action on a screen, ivory for secondary actions and
/// red enamel for destructive ones. Pressing sinks the key into its rim.
struct DeskKeyStyle: ButtonStyle {
    enum Kind { case brass, ivory, enamel }
    var kind: Kind = .brass
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Key(configuration:configuration, kind:kind, compact:compact)
    }

    struct Key: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let pressed = configuration.isPressed && enabled
            configuration.label
                .font(compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                .foregroundStyle(kind.text)
                .shadow(color:kind.emboss, radius:0, x:0, y:1)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, compact ? 14 : 16)
                .padding(.vertical, compact ? 7 : 11)
                .frame(maxWidth:compact ? nil : .infinity, minHeight:compact ? 41 : 46)
                .background { KeyCap(kind:kind, pressed:pressed) }
                .padding(.bottom, 3)
                .offset(y:pressed ? 2 : 0)
                .opacity(enabled ? 1 : 0.55)
                .saturation(enabled ? 1 : 0.15)
                .contentShape(Rectangle())
                .animation(reduceMotion ? nil : .spring(response:0.16, dampingFraction:0.72), value:pressed)
        }
    }
}

extension DeskKeyStyle.Kind {
    var face: [Color] {
        switch self {
        case .brass: [Color(hex:0xF2D38E), Color(hex:0xD4A655), Color(hex:0xAE8037)]
        case .ivory: [Color(hex:0xFFFCF2), Color(hex:0xF0E6CA), Color(hex:0xDCCDA7)]
        case .enamel: [Color(hex:0xCB4B3F), Color(hex:0xA8322A), Color(hex:0x86241D)]
        }
    }
    var rim: Color {
        switch self {
        case .brass: Color(hex:0x5E4216)
        case .ivory: Color(hex:0x8F7B54)
        case .enamel: Color(hex:0x4E120D)
        }
    }
    var text: Color {
        switch self {
        case .brass: Color(hex:0x2A1C08)
        case .ivory: Skeuo.ink
        case .enamel: Color(hex:0xFFF4E0)
        }
    }
    var emboss: Color {
        switch self {
        case .brass: .white.opacity(0.45)
        case .ivory: .white.opacity(0.8)
        case .enamel: .black.opacity(0.35)
        }
    }
}

private struct KeyCap: View {
    let kind: DeskKeyStyle.Kind
    let pressed: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:10, style:.continuous)
        ZStack {
            shape.fill(kind.rim).offset(y:pressed ? 1 : 3)
            shape.fill(LinearGradient(colors:pressed ? Array(kind.face.reversed()) : kind.face, startPoint:.top, endPoint:.bottom))
            shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.6), .white.opacity(0)], startPoint:.top, endPoint:.center), lineWidth:1)
            shape.strokeBorder(kind.rim.opacity(0.75), lineWidth:0.75)
        }
        .shadow(color:.black.opacity(pressed ? 0.12 : 0.3), radius:pressed ? 1 : 3, x:0, y:pressed ? 1 : 3)
    }
}

/// Text fields sit in a recessed well, as if pressed into the card.
struct InkWellFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .foregroundStyle(Skeuo.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius:8, style:.continuous)
                    .fill(Skeuo.well.shadow(.inner(color:.black.opacity(0.28), radius:2, x:0, y:1.5)))
                    .overlay(RoundedRectangle(cornerRadius:8, style:.continuous).strokeBorder(Skeuo.brassRim.opacity(0.3), lineWidth:0.75))
            }
    }
}

/// A rubber-stamp status mark.
struct Stamp: View {
    let text: String
    var ink: Color

    init(_ text: String, ink: Color? = nil) {
        self.text = text
        self.ink = ink ?? Skeuo.stampInk(text)
    }

    var body: some View {
        Text(text)
            .font(Skeuo.typed(13, .caption, weight:.bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(ink, lineWidth:1.6))
            .opacity(0.9)
            .rotationEffect(.degrees(-2.5))
            .padding(.vertical, 2)
    }
}

/// The company's initial pressed into the card like a blind-embossed seal.
struct Monogram: View {
    let name: String
    @ScaledMetric(relativeTo:.headline) private var size: CGFloat = 40

    var body: some View {
        let letter = name.trimmingCharacters(in:.whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "•"
        Text(letter)
            .font(Skeuo.typed(18, .headline, weight:.bold))
            .foregroundStyle(Skeuo.brassRim)
            .shadow(color:.white.opacity(0.7), radius:0, x:0, y:1)
            .frame(width:size, height:size)
            .background {
                Circle().fill(Skeuo.manilaShade.shadow(.inner(color:.black.opacity(0.4), radius:2.5, x:0, y:1.5)))
            }
            .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth:0.5).offset(y:0.5))
            .accessibilityHidden(true)
    }
}

/// A mechanical counter: black number wheels in a brushed brass bezel.
struct Odometer: View {
    let value: Int
    var digits = 3
    @ScaledMetric(relativeTo:.title) private var height: CGFloat = 38
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = String(format:"%0\(digits)d", min(max(value, 0), Int(pow(10, Double(digits))) - 1))
        HStack(spacing:2) {
            ForEach(Array(shown.enumerated()), id:\.offset) { _, digit in
                Text(String(digit))
                    .font(.system(size:height * 0.64, weight:.bold, design:.serif).monospacedDigit())
                    .foregroundStyle(Color(hex:0xF6EEDC))
                    .contentTransition(.numericText(value:Double(value)))
                    .frame(width:height * 0.62, height:height)
                    .background(LinearGradient(colors:[Color(hex:0x0C0C0C), Color(hex:0x34312C), Color(hex:0x0C0C0C)],
                                               startPoint:.top, endPoint:.bottom))
                    .overlay(LinearGradient(stops:[.init(color:.black.opacity(0.6), location:0), .init(color:.clear, location:0.3),
                                                   .init(color:.clear, location:0.7), .init(color:.black.opacity(0.6), location:1)],
                                            startPoint:.top, endPoint:.bottom))
                    .clipShape(RoundedRectangle(cornerRadius:3, style:.continuous))
            }
        }
        .padding(5)
        .background {
            RoundedRectangle(cornerRadius:8, style:.continuous).fill(Color.clear)
                .background(BrassFace())
                .clipShape(RoundedRectangle(cornerRadius:8, style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:8, style:.continuous).strokeBorder(Skeuo.brassRim, lineWidth:1))
                .shadow(color:.black.opacity(0.35), radius:2, x:0, y:2)
        }
        .animation(reduceMotion ? nil : .snappy, value:value)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(Text(String(value)))
    }
}

/// Empty and loading states read as a note clipped to the card.
struct DeskEmptyState: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing:8) {
            Image(systemName:systemImage)
                .font(.system(size:30, weight:.regular))
                .foregroundStyle(Skeuo.inkSoft)
                .accessibilityHidden(true)
            Text(title).font(Skeuo.typed(19, .title3))
                .foregroundStyle(Skeuo.ink)
            Text(message).font(.subheadline).foregroundStyle(Skeuo.inkSoft).multilineTextAlignment(.center)
        }
        .frame(maxWidth:.infinity)
        .padding(.vertical, 22)
        .accessibilityElement(children:.combine)
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red:Double((hex >> 16) & 0xFF) / 255, green:Double((hex >> 8) & 0xFF) / 255,
                  blue:Double(hex & 0xFF) / 255, opacity:1)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red:CGFloat((hex >> 16) & 0xFF) / 255, green:CGFloat((hex >> 8) & 0xFF) / 255,
                  blue:CGFloat(hex & 0xFF) / 255, alpha:1)
    }
}

extension View {
    /// A recessed well for multi-line editors that don't use a text field style.
    func inkWell(minHeight: CGFloat = 0) -> some View {
        self
            .scrollContentBackground(.hidden)
            .foregroundStyle(Skeuo.ink)
            .padding(6)
            .frame(minHeight:minHeight)
            .background {
                RoundedRectangle(cornerRadius:8, style:.continuous)
                    .fill(Skeuo.well.shadow(.inner(color:.black.opacity(0.28), radius:2, x:0, y:1.5)))
                    .overlay(RoundedRectangle(cornerRadius:8, style:.continuous).strokeBorder(Skeuo.brassRim.opacity(0.3), lineWidth:0.75))
            }
    }
}
