import SwiftUI
import UIKit

// Neumorphic ("soft UI") design system. Surfaces share the background colour and read
// through paired shadows: a light one up and to the left, a dark one down and to the
// right. Raised means tappable or grouped; inset means a field, a chip or a pressed key.
// Every colour has a light and a dark value, and all text meets WCAG AA on the surface.

enum Neu {
    // MARK: Colour
    static let baseUI = UIColor(light:0xE4EAF2, dark:0x151B25)
    static let textUI = UIColor(light:0x172133, dark:0xE6ECF5)
    static let textSecondaryUI = UIColor(light:0x4E5B70, dark:0x9AA8BC)
    static let tabRestingUI = UIColor(light:0x66748A, dark:0x8592A6)
    static let accentUI = UIColor(light:0x1F5BD8, dark:0x6EA8FF)

    static let base = Color(uiColor:baseUI)
    static let text = Color(uiColor:textUI)
    static let textSecondary = Color(uiColor:textSecondaryUI)
    static let accent = Color(uiColor:accentUI)
    static let accentHigh = Color(uiColor:UIColor(light:0x2F6FE8, dark:0xA5C8FF))
    static let onAccent = Color(uiColor:UIColor(light:0xFFFFFF, dark:0x0A1D3D))
    static let shadowDark = Color(uiColor:UIColor(light:0x9EAEC6, dark:0x06090E, lightAlpha:0.7, darkAlpha:0.9))
    static let shadowLight = Color(uiColor:UIColor(light:0xFFFFFF, dark:0x2A3444, lightAlpha:0.95, darkAlpha:0.75))
    static let hairline = Color(uiColor:UIColor(light:0x172133, dark:0xFFFFFF, lightAlpha:0.08, darkAlpha:0.07))

    enum Status {
        // Teal keeps "Pending Submit" distinct from the blue accent.
        static let teal = Color(uiColor:UIColor(light:0x0B6E73, dark:0x4FD6D9))
        static let red = Color(uiColor:UIColor(light:0xB3261E, dark:0xFF8F84))
        static let amber = Color(uiColor:UIColor(light:0x8A5300, dark:0xF2BC5C))
        static let green = Color(uiColor:UIColor(light:0x146C43, dark:0x63D69E))
    }

    static func statusColor(_ status: String) -> Color {
        switch status {
        case "Pending Submit": Status.teal
        case "Discarded", "Draft expired", "Couldn’t prepare draft": Status.red
        case "Submitted": Status.green
        default: Status.amber
        }
    }

    // MARK: Layout
    /// Distance from the screen edge to a card.
    static let cardMargin: CGFloat = 16
    /// Padding inside a card. Headings and notes outside cards use the same leading edge.
    static let cardPadding: CGFloat = 16
    /// Room above and below a card for its shadows.
    static let cardGap: CGFloat = 10
    static let cardRadius: CGFloat = 22
    static var contentInset: CGFloat { cardMargin + cardPadding }

    // MARK: Bars
    static func installChrome() {
        func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
            let base = UIFont.preferredFont(forTextStyle:style)
            let font = UIFont.systemFont(ofSize:base.pointSize, weight:weight)
            guard let descriptor = font.fontDescriptor.withDesign(.rounded) else { return font }
            return UIFont(descriptor:descriptor, size:base.pointSize)
        }

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = baseUI
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: textUI, .font: rounded(.headline, weight:.semibold)]
        nav.largeTitleTextAttributes = [.foregroundColor: textUI, .font: rounded(.largeTitle, weight:.bold)]
        let navBar = UINavigationBar.appearance()
        navBar.standardAppearance = nav
        navBar.compactAppearance = nav
        navBar.scrollEdgeAppearance = nav
        navBar.compactScrollEdgeAppearance = nav
        navBar.tintColor = accentUI

        let item = UITabBarItemAppearance()
        item.normal.iconColor = tabRestingUI
        item.normal.titleTextAttributes = [.foregroundColor: tabRestingUI]
        item.selected.iconColor = accentUI
        item.selected.titleTextAttributes = [.foregroundColor: accentUI]
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = baseUI
        tab.shadowColor = UIColor(light:0x9EAEC6, dark:0x000000, lightAlpha:0.35, darkAlpha:0.5)
        tab.stackedLayoutAppearance = item
        tab.inlineLayoutAppearance = item
        tab.compactInlineLayoutAppearance = item
        let tabBar = UITabBar.appearance()
        tabBar.standardAppearance = tab
        tabBar.scrollEdgeAppearance = tab

        let segments = UISegmentedControl.appearance()
        segments.selectedSegmentTintColor = accentUI
        segments.setTitleTextAttributes([.foregroundColor: UIColor(light:0xFFFFFF, dark:0x0A1D3D),
                                         .font: rounded(.subheadline, weight:.semibold)], for:.selected)
        segments.setTitleTextAttributes([.foregroundColor: textSecondaryUI,
                                         .font: rounded(.subheadline, weight:.medium)], for:.normal)
    }
}

// MARK: - Theme

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    static let storageKey = "AppTheme"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    private var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// Also set on the windows: SwiftUI doesn't always return to the system appearance
    /// after a forced one, and this covers sheets and the UIKit bars too.
    @MainActor func apply() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows { window.overrideUserInterfaceStyle = interfaceStyle }
        }
    }
}

// MARK: - Surfaces

/// A raised soft surface.
struct NeuRaised<S: Shape>: View {
    let shape: S
    var depth: CGFloat = 1

    var body: some View {
        shape.fill(Neu.base)
            .shadow(color:Neu.shadowDark, radius:9 * depth, x:6 * depth, y:6 * depth)
            .shadow(color:Neu.shadowLight, radius:9 * depth, x:-6 * depth, y:-6 * depth)
    }
}

/// A surface pressed into the background.
struct NeuInset<S: Shape>: View {
    let shape: S
    var depth: CGFloat = 1

    var body: some View {
        shape.fill(Neu.base
            .shadow(.inner(color:Neu.shadowDark, radius:4 * depth, x:3 * depth, y:3 * depth))
            .shadow(.inner(color:Neu.shadowLight, radius:4 * depth, x:-3 * depth, y:-3 * depth)))
    }
}

/// Where a row sits in a card made of several list rows.
enum NeuPosition {
    case single, top, middle, bottom
    var isTop: Bool { self == .single || self == .top }
    var isBottom: Bool { self == .single || self == .bottom }

    static func of(_ index: Int, in count: Int) -> NeuPosition {
        if count <= 1 { return .single }
        if index == 0 { return .top }
        return index == count - 1 ? .bottom : .middle
    }
}

/// Draws one row's slice of a card. Each slice clips its shadow at the edges it shares
/// with neighbouring rows, so a card made of several rows reads as one raised surface.
struct NeuRowBackground: View {
    let position: NeuPosition

    var body: some View {
        let radius = Neu.cardRadius
        let shape = UnevenRoundedRectangle(topLeadingRadius:position.isTop ? radius : 0,
                                           bottomLeadingRadius:position.isBottom ? radius : 0,
                                           bottomTrailingRadius:position.isBottom ? radius : 0,
                                           topTrailingRadius:position.isTop ? radius : 0,
                                           style:.continuous)
        ZStack(alignment:.top) {
            NeuRaised(shape:shape)
            if !position.isTop {
                Rectangle().fill(Neu.hairline).frame(height:0.5).padding(.horizontal, Neu.cardPadding)
            }
        }
        .padding(.horizontal, Neu.cardMargin)
        .padding(.top, position.isTop ? Neu.cardGap : 0)
        .padding(.bottom, position.isBottom ? Neu.cardGap : 0)
        .mask {
            Rectangle()
                .padding(.horizontal, -40)
                .padding(.top, position.isTop ? -40 : 0)
                .padding(.bottom, position.isBottom ? -40 : 0)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Places this list row on a raised card (or a slice of one).
    func neuRow(_ position: NeuPosition = .single, vertical: CGFloat = 14) -> some View {
        self
            .listRowInsets(EdgeInsets(top:(position.isTop ? Neu.cardGap : 0) + vertical,
                                      leading:Neu.contentInset,
                                      bottom:(position.isBottom ? Neu.cardGap : 0) + vertical,
                                      trailing:Neu.contentInset))
            .listRowBackground(NeuRowBackground(position:position))
            .listRowSeparator(.hidden)
    }

    /// Soft background, plain list rows and in-page tint for a List screen.
    func neuScreen() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Neu.base.ignoresSafeArea())
            .environment(\.defaultMinListRowHeight, 1)
            .tint(Neu.accent)
            .foregroundStyle(Neu.text)
            .textFieldStyle(NeuFieldStyle())
    }

    /// A list row with no card, for headings and notes between cards.
    fileprivate func neuBareRow(top: CGFloat, bottom: CGFloat) -> some View {
        self
            .frame(maxWidth:.infinity, alignment:.leading)
            .listRowInsets(EdgeInsets(top:top, leading:Neu.contentInset, bottom:bottom, trailing:Neu.contentInset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// A single card holding several views, stacked.
struct NeuCard<Content: View>: View {
    let position: NeuPosition
    let spacing: CGFloat
    let content: Content

    init(_ position: NeuPosition = .single, spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.position = position
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        VStack(alignment:.leading, spacing:spacing) { content }
            .frame(maxWidth:.infinity, alignment:.leading)
            .neuRow(position)
    }
}

struct NeuHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Neu.textSecondary)
            .accessibilityAddTraits(.isHeader)
            .neuBareRow(top:18, bottom:2)
    }
}

struct NeuFootnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Neu.textSecondary)
            .neuBareRow(top:0, bottom:6)
    }
}

/// Secondary text inside a card.
struct NeuNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Neu.textSecondary)
            .frame(maxWidth:.infinity, alignment:.leading)
    }
}

struct NeuError: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage:"exclamationmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(Neu.Status.red)
    }
}

struct NeuDivider: View {
    var body: some View {
        Rectangle().fill(Neu.hairline).frame(height:0.5).accessibilityHidden(true)
    }
}

// MARK: - Controls

/// Buttons: primary is an accent key, secondary and destructive are raised keys that
/// press into the surface, and plain is accent text for links inside cards.
struct NeuButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive, plain }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        NeuButton(configuration:configuration, kind:kind, compact:compact)
    }
}

struct NeuButton: View {
    let configuration: ButtonStyleConfiguration
    let kind: NeuButtonStyle.Kind
    let compact: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed && enabled
        if kind == .plain {
            configuration.label
                .font(.body.weight(.medium))
                .foregroundStyle(Neu.accent)
                .frame(maxWidth:.infinity, minHeight:44, alignment:.leading)
                .contentShape(Rectangle())
                .opacity(enabled ? (pressed ? 0.55 : 1) : 0.4)
        } else {
            configuration.label
                .font(compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                .foregroundStyle(foreground)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, compact ? 16 : 20)
                .padding(.vertical, compact ? 10 : 14)
                .frame(maxWidth:compact ? nil : .infinity, minHeight:compact ? 44 : 52)
                .background { NeuButtonSurface(kind:kind, pressed:pressed) }
                .scaleEffect(pressed ? 0.98 : 1)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius:16, style:.continuous))
                .animation(reduceMotion ? nil : .easeOut(duration:0.12), value:pressed)
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: Neu.onAccent
        case .secondary, .plain: Neu.accent
        case .destructive: Neu.Status.red
        }
    }
}

private struct NeuButtonSurface: View {
    let kind: NeuButtonStyle.Kind
    let pressed: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:16, style:.continuous)
        if kind == .primary {
            shape.fill(LinearGradient(colors:[Neu.accentHigh, Neu.accent], startPoint:.topLeading, endPoint:.bottomTrailing))
                .overlay { if pressed { shape.fill(Color.black.opacity(0.14)) } }
                .shadow(color:Neu.shadowDark, radius:pressed ? 3 : 8, x:pressed ? 2 : 5, y:pressed ? 2 : 5)
                .shadow(color:Neu.shadowLight, radius:pressed ? 3 : 8, x:pressed ? -2 : -5, y:pressed ? -2 : -5)
        } else if pressed {
            NeuInset(shape:shape)
        } else {
            NeuRaised(shape:shape, depth:0.7)
        }
    }
}

/// Text fields sit in an inset well.
struct NeuFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .foregroundStyle(Neu.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background { NeuInset(shape:RoundedRectangle(cornerRadius:14, style:.continuous)) }
    }
}

extension View {
    /// An inset well for multi-line editors that don't take a text field style.
    func neuWell(minHeight: CGFloat = 0) -> some View {
        self
            .scrollContentBackground(.hidden)
            .foregroundStyle(Neu.text)
            .padding(8)
            .frame(minHeight:minHeight)
            .background { NeuInset(shape:RoundedRectangle(cornerRadius:14, style:.continuous)) }
    }
}

/// Application status as an inset pill with a coloured dot.
struct StatusChip: View {
    let text: String
    let color: Color

    init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color ?? Neu.statusColor(text)
    }

    var body: some View {
        HStack(spacing:6) {
            Circle().fill(color).frame(width:7, height:7).accessibilityHidden(true)
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background { NeuInset(shape:Capsule(), depth:0.6) }
    }
}

/// The company's initial in an inset disc.
struct CompanyBadge: View {
    let name: String
    @ScaledMetric(relativeTo:.headline) private var size: CGFloat = 44

    var body: some View {
        let letter = name.trimmingCharacters(in:.whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "•"
        Text(letter)
            .font(.headline.weight(.bold))
            .foregroundStyle(Neu.accent)
            .frame(width:size, height:size)
            .background { NeuInset(shape:Circle(), depth:0.8) }
            .accessibilityHidden(true)
    }
}

/// Drafts left, as a number in an inset dial.
struct DraftDial: View {
    let value: Int
    @ScaledMetric(relativeTo:.title) private var size: CGFloat = 68
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(String(value))
            .font(.title2.weight(.bold).monospacedDigit())
            .foregroundStyle(Neu.accent)
            .contentTransition(.numericText(value:Double(value)))
            .minimumScaleFactor(0.6)
            .frame(width:size, height:size)
            .background {
                ZStack {
                    NeuInset(shape:Circle())
                    NeuRaised(shape:Circle(), depth:0.45).padding(size * 0.14)
                }
            }
            .animation(reduceMotion ? nil : .snappy, value:value)
    }
}

struct NeuEmptyState: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing:10) {
            Image(systemName:systemImage)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Neu.accent)
                .frame(width:60, height:60)
                .background { NeuInset(shape:Circle()) }
                .accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(Neu.text)
            Text(message).font(.subheadline).foregroundStyle(Neu.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth:.infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children:.combine)
    }
}

// MARK: - Logo and splash

/// The app's name and maker. The home-screen name is CFBundleDisplayName in Info.plist.
enum AppBrand {
    static let name = "RolePilot"
    static let byline = "by ultraaer"
}

/// The app mark: a progress ring that closes on a check, set into a raised disc.
/// The app icon (Assets/AppIcon) is drawn from the same geometry.
struct AppLogoMark: View {
    var size: CGFloat = 120
    var ring: CGFloat = 1
    var check: CGFloat = 1
    /// A glowing head that rides the end of the ring while it draws.
    var comet: Double = 0

    var body: some View {
        let tile = RoundedRectangle(cornerRadius:size * 0.225, style:.continuous)
        let ringSize = size * 0.52
        ZStack {
            tile.fill(Neu.base)
                .overlay(tile.fill(LinearGradient(colors:[Neu.shadowLight.opacity(0.6), .clear], startPoint:.topLeading, endPoint:.bottomTrailing)))
                .shadow(color:Neu.shadowDark, radius:size * 0.09, x:size * 0.06, y:size * 0.06)
                .shadow(color:Neu.shadowLight, radius:size * 0.09, x:-size * 0.06, y:-size * 0.06)
            Circle().fill(Neu.base)
                .frame(width:size * 0.74, height:size * 0.74)
                .shadow(color:Neu.shadowDark, radius:size * 0.05, x:size * 0.035, y:size * 0.035)
                .shadow(color:Neu.shadowLight, radius:size * 0.05, x:-size * 0.035, y:-size * 0.035)
            Circle()
                .stroke(Neu.base
                    .shadow(.inner(color:Neu.shadowDark, radius:size * 0.02, x:size * 0.012, y:size * 0.012))
                    .shadow(.inner(color:Neu.shadowLight, radius:size * 0.02, x:-size * 0.012, y:-size * 0.012)),
                        lineWidth:size * 0.1)
                .frame(width:ringSize, height:ringSize)
            Circle()
                .trim(from:0, to:0.78 * ring)
                .stroke(AngularGradient(colors:[Neu.accentHigh, Neu.accent, Neu.accentHigh], center:.center),
                        style:StrokeStyle(lineWidth:size * 0.075, lineCap:.round))
                .rotationEffect(.degrees(-90))
                .frame(width:ringSize, height:ringSize)
                .shadow(color:Neu.accent.opacity(0.35), radius:size * 0.02, y:size * 0.008)
            Circle()
                .fill(Neu.accentHigh)
                .frame(width:size * 0.085, height:size * 0.085)
                .shadow(color:Neu.accentHigh, radius:size * 0.05)
                .shadow(color:Neu.accent.opacity(0.8), radius:size * 0.1)
                .offset(y:-ringSize / 2)
                .rotationEffect(.degrees(360 * 0.78 * Double(ring)))
                .opacity(comet)
            LogoCheck()
                .trim(from:0, to:check)
                .stroke(Neu.accent, style:StrokeStyle(lineWidth:size * 0.07, lineCap:.round, lineJoin:.round))
                .frame(width:size * 0.2, height:size * 0.15)
                .offset(x:size * 0.005, y:size * 0.005)
        }
        .frame(width:size, height:size)
        .accessibilityElement()
        .accessibilityLabel(AppBrand.name)
    }
}

struct LogoCheck: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to:CGPoint(x:rect.minX, y:rect.minY + rect.height * 0.55))
        path.addLine(to:CGPoint(x:rect.minX + rect.width * 0.38, y:rect.maxY))
        path.addLine(to:CGPoint(x:rect.maxX, y:rect.minY))
        return path
    }
}

/// The launch sequence, about three seconds:
/// soft ripples spread out; the tile flips and springs in; a glowing comet draws the ring;
/// the check lands with a pulse, a burst of particles and a haptic tap; the name cascades in
/// letter by letter with the byline after it; then everything zooms past into the app.
/// With Reduce Motion on, it shows the finished logo briefly and fades.
struct SplashView: View {
    let onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ripple = false
    @State private var appeared = false
    @State private var ring: CGFloat = 0
    @State private var comet = 0.0
    @State private var check: CGFloat = 0
    @State private var pop = false
    @State private var landed = false
    @State private var burst = false
    @State private var burstFade = false
    @State private var showName = false
    @State private var showByline = false
    @State private var exiting = false

    private let logoSize: CGFloat = 150
    private let particles = 16

    var body: some View {
        ZStack {
            Neu.base.ignoresSafeArea()
            ZStack {
                ForEach(0..<3, id:\.self) { index in
                    Circle()
                        .stroke(Neu.accent.opacity(0.35), lineWidth:2)
                        .frame(width:logoSize, height:logoSize)
                        .scaleEffect(ripple ? 3.2 : 0.6)
                        .opacity(ripple ? 0 : 0.9)
                        .animation(.easeOut(duration:1.6).delay(Double(index) * 0.22), value:ripple)
                }
                ForEach(0..<particles, id:\.self) { index in
                    let angle = Double(index) / Double(particles) * 2 * .pi
                    let distance = logoSize * (index.isMultiple(of:2) ? 1.05 : 0.8)
                    Circle()
                        .fill(index.isMultiple(of:3) ? Neu.accentHigh : Neu.accent)
                        .frame(width:index.isMultiple(of:2) ? 9 : 6, height:index.isMultiple(of:2) ? 9 : 6)
                        .offset(x:burst ? cos(angle) * distance : 0, y:burst ? sin(angle) * distance : 0)
                        .scaleEffect(burstFade ? 0.2 : 1)
                        .opacity(burst ? (burstFade ? 0 : 1) : 0)
                }
                AppLogoMark(size:logoSize, ring:ring, check:check, comet:comet)
                    .scaleEffect(appeared ? (pop ? 1.08 : 1) : 0.3)
                    .rotation3DEffect(.degrees(appeared ? 0 : -70), axis:(x:1, y:0.4, z:0), perspective:0.6)
                    .rotationEffect(.degrees(appeared ? 0 : -18))
                    .opacity(appeared ? 1 : 0)
            }
            .offset(y:-60)
            VStack(spacing:8) {
                HStack(spacing:0) {
                    ForEach(Array(AppBrand.name.enumerated()), id:\.offset) { index, letter in
                        Text(String(letter))
                            .font(.system(size:44, weight:.heavy, design:.rounded))
                            .foregroundStyle(Neu.text)
                            .opacity(showName ? 1 : 0)
                            .offset(y:showName ? 0 : 26)
                            .blur(radius:showName ? 0 : 8)
                            .scaleEffect(showName ? 1 : 0.6, anchor:.bottom)
                            .animation(.spring(response:0.5, dampingFraction:0.62).delay(Double(index) * 0.055), value:showName)
                    }
                }
                Text(AppBrand.byline)
                    .font(.system(.subheadline, design:.rounded).weight(.semibold))
                    .foregroundStyle(Neu.textSecondary)
                    .kerning(showByline ? 1.2 : 6)
                    .opacity(showByline ? 1 : 0)
                    .offset(y:showByline ? 0 : 10)
            }
            .offset(y:logoSize * 0.5 + 50)
        }
        .scaleEffect(exiting ? 1.18 : 1)
        .opacity(exiting ? 0 : 1)
        .sensoryFeedback(.success, trigger:landed)
        .task { await play() }
    }

    private func play() async {
        if reduceMotion {
            appeared = true
            ring = 1
            check = 1
            showName = true
            showByline = true
            try? await Task.sleep(for:.milliseconds(1100))
            withAnimation(.easeOut(duration:0.3)) { exiting = true }
            try? await Task.sleep(for:.milliseconds(300))
            onFinish()
            return
        }
        ripple = true
        withAnimation(.spring(response:0.7, dampingFraction:0.58)) { appeared = true }
        try? await Task.sleep(for:.milliseconds(350))
        withAnimation(.easeIn(duration:0.15)) { comet = 1 }
        withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration:0.8)) { ring = 1 }
        try? await Task.sleep(for:.milliseconds(780))
        withAnimation(.easeOut(duration:0.25)) { comet = 0 }
        withAnimation(.easeOut(duration:0.22)) { check = 1 }
        try? await Task.sleep(for:.milliseconds(180))
        landed = true
        withAnimation(.spring(response:0.18, dampingFraction:0.4)) { pop = true }
        withAnimation(.easeOut(duration:0.7)) { burst = true }
        withAnimation(.easeIn(duration:0.5).delay(0.25)) { burstFade = true }
        try? await Task.sleep(for:.milliseconds(140))
        withAnimation(.spring(response:0.35, dampingFraction:0.55)) { pop = false }
        showName = true
        try? await Task.sleep(for:.milliseconds(420))
        withAnimation(.spring(response:0.6, dampingFraction:0.8)) { showByline = true }
        try? await Task.sleep(for:.milliseconds(1000))
        withAnimation(.easeIn(duration:0.4)) { exiting = true }
        try? await Task.sleep(for:.milliseconds(400))
        onFinish()
    }
}

// MARK: - Colour helpers

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red:CGFloat((hex >> 16) & 0xFF) / 255, green:CGFloat((hex >> 8) & 0xFF) / 255,
                  blue:CGFloat(hex & 0xFF) / 255, alpha:alpha)
    }

    convenience init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex:dark, alpha:darkAlpha) : UIColor(hex:light, alpha:lightAlpha)
        }
    }
}
