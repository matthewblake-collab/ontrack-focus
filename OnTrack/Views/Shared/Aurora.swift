import SwiftUI

/// Aurora: the app-wide glass design system (dark). One place for colour, radius and the
/// glass surface, so every screen reads as one product. Values come from the approved
/// "OnTrack Focus: glass rebuild mockups" canvas (6 Dec 2026).
enum Aurora {
    // MARK: Colour
    static let accent = Color(red: 0x3D / 255, green: 0xF2 / 255, blue: 0xA6 / 255)      // #3DF2A6
    static let accentInk = Color(red: 0x04 / 255, green: 0x23 / 255, blue: 0x1A / 255)   // #04231A, text on accent
    static let base = Color(red: 0x06 / 255, green: 0x12 / 255, blue: 0x1A / 255)        // #06121A
    static let glowGreen = Color(red: 0x1F / 255, green: 0x8A / 255, blue: 0x70 / 255)   // #1F8A70
    static let glowBlue = Color(red: 0x2B / 255, green: 0x4C / 255, blue: 0x9B / 255)    // #2B4C9B
    static let glowDeep = Color(red: 0x0E / 255, green: 0x6B / 255, blue: 0x5C / 255)    // #0E6B5C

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

    // MARK: Type
    static func eyebrow() -> Font { .system(size: 13, weight: .semibold) }
    static func title() -> Font { .system(size: 34, weight: .bold) }
}

/// The full-screen Aurora backdrop: deep navy with three soft colour glows.
struct AuroraBackground: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Aurora.base
                RadialGradient(colors: [Aurora.glowGreen, .clear], center: UnitPoint(x: 0.12, y: 0.08),
                               startRadius: 0, endRadius: max(w, h) * 0.46)
                RadialGradient(colors: [Aurora.glowBlue, .clear], center: UnitPoint(x: 0.95, y: 0.38),
                               startRadius: 0, endRadius: max(w, h) * 0.50)
                RadialGradient(colors: [Aurora.glowDeep, .clear], center: UnitPoint(x: 0.35, y: 0.98),
                               startRadius: 0, endRadius: max(w, h) * 0.52)
            }
            .frame(width: w, height: h)
            .drawingGroup() // flatten the gradients once; keeps scrolling smooth
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Frosted glass surface: faint white fill, hairline edge, a lit top edge and a soft drop.
struct GlassSurface: ViewModifier {
    var radius: CGFloat = Aurora.radiusCard
    var tint: Color? = nil
    var lifted: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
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

/// Icon in a soft mint tile, leading every list row.
struct AuroraIconTile: View {
    let systemName: String
    var color: Color = Aurora.accent

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: Aurora.radiusTile, style: .continuous).fill(color.opacity(0.14)))
            .accessibilityHidden(true)
    }
}

/// The 44pt round tick. Empty ring when open, solid mint with a dark check when done.
struct AuroraTick: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(isOn ? 0 : 0.55), lineWidth: 2)
            Circle()
                .fill(Aurora.accent)
                .scaleEffect(isOn ? 1 : 0.6)
                .opacity(isOn ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(Aurora.accentInk)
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
                .font(Aurora.eyebrow())
                .tracking(0.4)
                .foregroundStyle(Aurora.textSecondary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 13, weight: .semibold))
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
                    Text("4 of 7 done").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                    Text("Next up: Gym").foregroundStyle(Aurora.textSecondary)
                }
                Spacer()
            }
            .padding(20)
            .glass(radius: Aurora.radiusHero)
            HStack(spacing: 14) {
                AuroraIconTile(systemName: "pills.fill")
                Text("Creatine").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                AuroraTick(isOn: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .glass()
        }
        .padding(20)
    }
}

/// Mint pill segmented control (Protocol / My Stack / Stock, 7 / 30 days).
struct AuroraSegmented<T: Hashable>: View {
    let options: [(label: String, value: T)]
    @Binding var selection: T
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isOn ? Aurora.accentInk : Aurora.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            if isOn {
                                Capsule().fill(Aurora.accent).matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(4)
        .glass(radius: 24)
        .sensoryFeedback(.selection, trigger: selection)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: selection)
    }
}
