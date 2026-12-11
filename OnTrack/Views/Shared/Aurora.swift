import SwiftUI

/// Aurora: the app-wide glass design system (dark). One place for colour, radius and the
/// glass surface, so every screen reads as one product. Values come from the approved
/// "OnTrack Focus: glass rebuild mockups" canvas (6 Dec 2026).
///
/// Mint (`accent`) is a signal, not a surface. It is for the one main action on a screen, for
/// progress, and for "done". Switchers, filters, header buttons, row icons and labels stay
/// glass and white, and the backdrop stays night blue, so mint still means something when it
/// shows up. (Matt, 8 Dec 2026: "there is too much green through the app".)
/// Second pass the same day ("way too much green"): the backdrop has NO green at all, a done
/// tick is a small mint check on a frosted disc (not a solid mint disc), the tab bar selection is
/// white, and chart area fills are neutral. Do not add green back to any of those.
enum Aurora {
    // MARK: Colour
    static let accent = Color(red: 0x3D / 255, green: 0xF2 / 255, blue: 0xA6 / 255)      // #3DF2A6
    static let accentInk = Color(red: 0x04 / 255, green: 0x23 / 255, blue: 0x1A / 255)   // #04231A, text on accent
    static let base = Color(red: 0x07 / 255, green: 0x0C / 255, blue: 0x1A / 255)        // #070C1A, navy with no green cast
    static let glowGreen = Color(red: 0x1F / 255, green: 0x8A / 255, blue: 0x70 / 255)   // #1F8A70
    static let glowBlue = Color(red: 0x2B / 255, green: 0x4C / 255, blue: 0x9B / 255)    // #2B4C9B
    static let glowDeep = Color(red: 0x0E / 255, green: 0x6B / 255, blue: 0x5C / 255)    // #0E6B5C
    /// Backdrop only: the night-blue glow at the top of every screen.
    static let glowNight = Color(red: 0x1B / 255, green: 0x2C / 255, blue: 0x66 / 255)   // #1B2C66
    /// Brand mark only: the blue end of the app icon's ring. The other end is `accent`.
    static let brandBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)   // #0A84FF

    static let text = Color.white
    static let textSecondary = Color.white.opacity(0.74)
    static let textTertiary = Color.white.opacity(0.5)

    static let glassFill = Color.white.opacity(0.09)
    static let glassStroke = Color.white.opacity(0.18)
    static let glassHighlight = Color.white.opacity(0.22)
    static let accentTint = accent.opacity(0.14)

    static let warn = Color(red: 1.0, green: 0.72, blue: 0.35)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.45)

    // MARK: Shape
    static let radiusHero: CGFloat = 28
    static let radiusCard: CGFloat = 22
    static let radiusTile: CGFloat = 14
    static let tapTarget: CGFloat = 44
    /// House motion: strong ease-out, quick. Use for state changes (toggles, tabs, expanding rows).
    static let ease = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.25)

    // MARK: Type
    static func eyebrow() -> Font { .system(size: 13, weight: .semibold) }
    static func title() -> Font { .system(size: 34, weight: .bold) }
}

/// The gradient backdrop. No GeometryReader or fixed frame: floating sheets measured short and left a
/// strip on the right and bottom. Radii are sized for a full phone screen.
struct AuroraSheetBackground: View {
    var body: some View {
        ZStack {
            Aurora.base
            // Night blue only. No green anywhere in the backdrop: it tinted the lower half of every
            // screen and every glass card on top of it.
            RadialGradient(colors: [Aurora.glowNight, .clear], center: UnitPoint(x: 0.12, y: 0.08),
                           startRadius: 0, endRadius: 420)
            RadialGradient(colors: [Aurora.glowBlue.opacity(0.8), .clear], center: UnitPoint(x: 0.95, y: 0.38),
                           startRadius: 0, endRadius: 460)
            RadialGradient(colors: [Aurora.glowNight.opacity(0.55), .clear], center: UnitPoint(x: 0.3, y: 1.0),
                           startRadius: 0, endRadius: 460)
        }
        // No drawingGroup: it rendered at the size measured before a floating sheet settled, leaving a strip.
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct AuroraBackground: View {
    var body: some View { AuroraSheetBackground() }
}

/// The OnTrack mark: the app icon's open ring and tick, drawn for the dark backdrop with no
/// white tile behind it. Proportions are measured from the 1024pt app icon, so it reads as the
/// same logo the person just tapped on their Home Screen.
struct AuroraBrandMark: View {
    var size: CGFloat = 96
    /// Draws the ring round, then ticks it. Off: shown complete.
    var animated: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ring: CGFloat
    @State private var tick: CGFloat

    /// The ring is open at the top: 298 of 360 degrees.
    private static let sweep: Double = 298

    init(size: CGFloat = 96, animated: Bool = false) {
        self.size = size
        self.animated = animated
        _ring = State(initialValue: animated ? 0 : 1)
        _tick = State(initialValue: animated ? 0 : 1)
    }

    var body: some View {
        let ringWidth = size * 0.164
        ZStack {
            Circle()
                .trim(from: 0, to: Self.sweep / 360 * ring)
                .stroke(
                    AngularGradient(colors: [Aurora.accent, Aurora.brandBlue], center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(Self.sweep)),
                    style: StrokeStyle(lineWidth: ringWidth, lineCap: .round)
                )
                // Starts top right (mint) and runs clockwise round to top left (blue).
                .rotationEffect(.degrees(301))
                .padding(ringWidth / 2)
            BrandTick()
                .trim(from: 0, to: tick)
                .stroke(Aurora.text,
                        style: StrokeStyle(lineWidth: size * 0.137, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear {
            guard animated else { return }
            if reduceMotion {
                ring = 1
                tick = 1
            } else {
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.9)) { ring = 1 }
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.35).delay(0.5)) { tick = 1 }
            }
        }
    }
}

/// The tick inside the brand mark, as offsets from the centre of a square frame.
private struct BrandTick: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: CGPoint(x: c.x - 0.166 * s, y: c.y + 0.011 * s))
        path.addLine(to: CGPoint(x: c.x - 0.067 * s, y: c.y + 0.133 * s))
        path.addLine(to: CGPoint(x: c.x + 0.189 * s, y: c.y - 0.121 * s))
        return path
    }
}

/// Frosted glass surface: faint white fill, hairline edge, a lit top edge and a soft drop.
struct GlassSurface: ViewModifier {
    var radius: CGFloat = Aurora.radiusCard
    var tint: Color? = nil
    var lifted: Bool = false
    @Environment(\.glassBacking) private var backing

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    if let backing { shape.fill(backing) }
                    shape.fill(Aurora.glassFill)
                    if let tint { shape.fill(tint.opacity(0.10)) }
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [Aurora.glassHighlight, Aurora.glassStroke.opacity(0.6)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            }
            .clipShape(shape)
            // Shadows force an off-screen render pass per card, which costs frames while scrolling.
            // Only hero cards get one, drawn from a plain shape rather than the whole card.
            .background {
                if lifted {
                    shape.fill(Color.black.opacity(0.22)).offset(y: 8).blur(radius: 14)
                }
            }
    }
}

extension EnvironmentValues {
    /// A solid colour under every glass card below this point. For a screen whose backdrop
    /// changes colour (heart rate zones), so its cards keep their usual look on top.
    @Entry var glassBacking: Color? = nil
}

extension View {
    /// Wrap content in an Aurora glass card.
    func glass(radius: CGFloat = Aurora.radiusCard, tint: Color? = nil, lifted: Bool = false) -> some View {
        modifier(GlassSurface(radius: radius, tint: tint, lifted: lifted))
    }

    /// Round glass button chrome (44pt), used for header icons.
    func glassCircle(size: CGFloat = Aurora.tapTarget) -> some View {
        frame(width: size, height: size)
            .background(Circle().fill(Aurora.glassFill))
            .overlay(Circle().strokeBorder(Aurora.glassStroke, lineWidth: 1))
            .contentShape(Circle())
    }
}

/// Icon in a soft glass tile, leading every list row. White by default; pass a colour only when
/// the colour carries meaning (a heart, a warning, a done state).
struct AuroraIconTile: View {
    let systemName: String
    var color: Color = Aurora.text

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: Aurora.radiusTile, style: .continuous).fill(color.opacity(0.14)))
            .accessibilityHidden(true)
    }
}

/// The 44pt round tick. Empty ring when open; when done, a mint check on a frosted disc.
/// Not a solid mint disc: a list of done rows turned the whole screen green.
struct AuroraTick: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(isOn ? 0 : 0.55), lineWidth: 2)
            Circle()
                .fill(Color.white.opacity(0.12))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                .scaleEffect(isOn ? 1 : 0.6)
                .opacity(isOn ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(Aurora.accent)
                .opacity(isOn ? 1 : 0)
        }
        .frame(width: Aurora.tapTarget, height: Aurora.tapTarget)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18), value: isOn)
    }
}

/// Progress ring used on the Home summary and readiness.
struct AuroraRing: View {
    let progress: Double   // 0...1
    var lineWidth: CGFloat = 9
    var color: Color = Aurora.accent

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.5), value: progress)
        }
    }
}

/// Small uppercase-free section label ("Still to do").
struct AuroraSectionLabel: View {
    let text: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(text)
                .scaledFont(size: 13, weight: .semibold)
                .tracking(0.4)
                .foregroundStyle(Aurora.textSecondary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Aurora.textSecondary)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

#Preview("Aurora pieces") {
    ZStack {
        AuroraBackground()
        VStack(spacing: 16) {
            HStack(spacing: 18) {
                AuroraRing(progress: 4.0 / 7).frame(width: 76, height: 76)
                VStack(alignment: .leading) {
                    Text("4 of 7 done").scaledFont(size: 28, weight: .bold).foregroundStyle(.white)
                    Text("Next up: Gym").foregroundStyle(Aurora.textSecondary)
                }
                Spacer()
            }
            .padding(20)
            .glass(radius: Aurora.radiusHero)
            HStack(spacing: 14) {
                AuroraIconTile(systemName: "pills.fill")
                Text("Creatine").scaledFont(size: 17, weight: .semibold).foregroundStyle(.white)
                Spacer()
                AuroraTick(isOn: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .glass()
        }
        .padding(20)
    }
}

/// Glass segmented control (Protocol / My Stack / Stock, 7 / 30 days). The selected pill is
/// frosted white, never mint: choosing a view is not an action.
struct AuroraSegmented<T: Hashable>: View {
    let options: [(label: String, value: T)]
    @Binding var selection: T
    /// Quiet variant for a second switcher under a primary one: frosted pill, no outer track.
    var subtle: Bool = false
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let isOn = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .scaledFont(size: 15, weight: .semibold)
                        .foregroundStyle(isOn ? Aurora.text : Aurora.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: subtle ? 36 : 40)
                        .background {
                            if isOn {
                                Capsule().fill(Color.white.opacity(subtle ? 0.16 : 0.2))
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(subtle ? 0 : 4)
        .modifier(SegmentTrack(show: !subtle))
        .sensoryFeedback(.selection, trigger: selection)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: selection)
    }
}

/// 44pt round glass header button (bell, profile) with an optional red dot.
struct AuroraHeaderIcon: View {
    let systemName: String
    let label: String
    var showsDot: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Aurora.text)
                .glassCircle()
                .overlay(alignment: .topTrailing) {
                    if showsDot {
                        Circle().fill(Aurora.danger).frame(width: 9, height: 9).offset(x: -6, y: 6)
                    }
                }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(showsDot ? "\(label), new items" : label)
    }
}

/// The one header every tab uses: optional small line, big title, glass buttons on the right.
struct AuroraTabHeader<Trailing: View>: View {
    var eyebrow: String? = nil
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                if let eyebrow {
                    Text(eyebrow)
                        .scaledFont(size: 13, weight: .semibold)
                        .tracking(0.4)
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(1)
                }
                Text(title)
                    .scaledFont(size: 34, weight: .bold)
                    .tracking(-0.5)
                    .foregroundStyle(Aurora.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) { trailing() }
        }
        .padding(.horizontal, 20)
    }
}

/// Quiet text tabs for a second level under a frosted switch ("Feed · People · Requests").
/// The chosen one is white with a thin underline; nothing here is mint.
struct AuroraTextTabs<T: Hashable>: View {
    let options: [(label: String, value: T)]
    @Binding var selection: T
    /// Small red count beside a tab, for things waiting on you.
    var badges: [T: Int] = [:]
    @Namespace private var line

    var body: some View {
        HStack(spacing: 22) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                let isOn = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: 6) {
                        Text(option.label)
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(isOn ? Aurora.text : Aurora.textSecondary)
                        if let count = badges[option.value], count > 0 {
                            Text("\(count)")
                                .scaledFont(size: 11, weight: .bold)
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                                .background(Capsule().fill(Aurora.danger))
                        }
                    }
                    .frame(minHeight: Aurora.tapTarget)
                    .overlay(alignment: .bottom) {
                        if isOn {
                            Capsule().fill(Aurora.text).frame(height: 2)
                                .padding(.bottom, 6)
                                .matchedGeometryEffect(id: "line", in: line)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .sensoryFeedback(.selection, trigger: selection)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: selection)
    }
}

/// 44pt round glass "+" for a tab header. Glass, not mint: the one mint + on screen is Quick Log.
struct AuroraAddLabel: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Aurora.text)
            .glassCircle()
    }
}

/// Glass placeholder card shown while a list loads, instead of a bare spinner.
struct AuroraSkeletonCard: View {
    var height: CGFloat = 84
    @State private var dim = false

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: Aurora.radiusTile, style: .continuous)
                .fill(Color.white.opacity(0.10)).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Color.white.opacity(0.12)).frame(width: 150, height: 12)
                Capsule().fill(Color.white.opacity(0.08)).frame(width: 90, height: 10)
            }
            Spacer()
        }
        .padding(16)
        .frame(height: height)
        .glass()
        // The pulse is scoped to opacity only. A plain .animation(value:) here also animated the card's
        // first layout, so loading cards slid in from the corner.
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { content in
            content.opacity(dim ? 0.55 : 1)
        }
        .onAppear { dim = true }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Lets the Aurora backdrop behind a NavigationStack show through. On iOS 17, which cannot
    /// clear the navigation container, the screen draws its own backdrop instead.
    @ViewBuilder
    func auroraNavigationBackground() -> some View {
        if #available(iOS 18.0, *) {
            containerBackground(.clear, for: .navigation)
        } else {
            background(AuroraBackground())
        }
    }
}

private struct SegmentTrack: ViewModifier {
    let show: Bool
    func body(content: Content) -> some View {
        if show { content.glass(radius: 24) } else { content }
    }
}

extension View {
    /// Keeps a page built but hidden. Switching pages is then a cross-fade with no rebuild,
    /// no refetch and no lost scroll position.
    func auroraPage(isActive: Bool) -> some View {
        opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }
}

/// Tappable glass row card: icon tile, title, optional subtitle and accent detail, chevron.
/// Used for Profile entries, dashboards and any "open this" card.
struct AuroraNavRow: View {
    let icon: String
    var iconColor: Color = Aurora.text
    let title: String
    var subtitle: String? = nil
    var detail: String? = nil
    var badge: Int = 0
    var locked: Bool = false
    var loading: Bool = false

    var body: some View {
        HStack(spacing: 14) {
            AuroraIconTile(systemName: icon, color: iconColor)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .scaledFont(size: 11, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                            .background(Capsule().fill(Aurora.danger))
                            .overlay(Capsule().stroke(Aurora.base, lineWidth: 2))
                            .offset(x: 6, y: -6)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .scaledFont(size: 17, weight: .semibold)
                        .foregroundStyle(Aurora.text)
                        .lineLimit(1)
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Aurora.textTertiary)
                    }
                }
                if let subtitle {
                    Text(subtitle)
                        .scaledFont(size: 13)
                        .foregroundStyle(Aurora.textSecondary)
                        .lineLimit(1)
                }
                if let detail {
                    Text(detail)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(iconColor)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if loading {
                ProgressView().tint(Aurora.textSecondary)
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Aurora.textTertiary)
            }
        }
        .padding(14)
        .glass()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}


/// Text input on glass: faint fill, hairline edge, 44pt tall. Replaces systemGray6 boxes and
/// `.roundedBorder`, which render black in dark mode.
struct AuroraFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(minHeight: Aurora.tapTarget)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Aurora.glassStroke, lineWidth: 1))
            .tint(Aurora.accent)
    }
}

extension View {
    func auroraField() -> some View { modifier(AuroraFieldStyle()) }
}
