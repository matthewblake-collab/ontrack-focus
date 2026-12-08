import SwiftUI

// MARK: - Text that follows the phone's text size

/// A fixed point size that still grows and shrinks with the phone's Text Size setting.
/// At the default setting it is exactly `size`, so the standard look does not change.
private struct ScaledSystemFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: Self.style(for: size))
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }

    /// Scale like the system text style nearest this size: big titles grow gently, small print grows more.
    private static func style(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case 34...: return .largeTitle
        case 28..<34: return .title
        case 22..<28: return .title2
        case 20..<22: return .title3
        case 17..<20: return .body
        case 16..<17: return .callout
        case 15..<16: return .subheadline
        case 13..<15: return .footnote
        case 12..<13: return .caption
        default: return .caption2
        }
    }
}

extension View {
    /// Use for text instead of `.font(.system(size:))`, which ignores the phone's Text Size setting.
    /// Icons in fixed-size discs keep `.font(.system(size:))` so they do not outgrow their frame.
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledSystemFont(size: size, weight: weight, design: design))
    }

    /// Pull down to reload. `spinnerTop` is how far below the top of the scroll area the spinner sits
    /// (Home passes more, because its scroll area runs under the status bar).
    func auroraRefreshable(spinnerTop: CGFloat = 12, _ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(AuroraRefreshable(spinnerTop: spinnerTop, action: action))
    }

    /// Runs `action` when the phone gets its connection back, so a screen that loaded empty fills itself in.
    func onReconnect(_ action: @escaping @MainActor () async -> Void) -> some View {
        onChange(of: NetworkMonitor.shared.isOnline) { wasOnline, isOnline in
            guard !wasOnline, isOnline else { return }
            Task { @MainActor in await action() }
        }
    }
}

/// Pull to refresh with its own spinner. The tab screens hide the navigation bar, and the system
/// spinner lives in that bar, so on these screens it never shows. This one sits in the gap the pull opens.
private struct AuroraRefreshable: ViewModifier {
    let spinnerTop: CGFloat
    let action: @MainActor () async -> Void
    @State private var isRefreshing = false

    func body(content: Content) -> some View {
        content
            .refreshable {
                isRefreshing = true
                // Its own task: a redraw part way through a pull would otherwise cancel the request
                // and leave the list as it was.
                await Task { @MainActor in await action() }.value
                isRefreshing = false
            }
            .overlay(alignment: .top) {
                if isRefreshing {
                    ProgressView()
                        .tint(Aurora.text)
                        .padding(.top, spinnerTop)
                        .transition(.opacity)
                        .accessibilityLabel("Refreshing")
                }
            }
            .animation(Aurora.ease, value: isRefreshing)
    }
}

// MARK: - Loading placeholders

/// A short stack of loading cards for a page that has nothing to show yet.
struct AuroraSkeletonList: View {
    var count: Int = 3
    var height: CGFloat = 84

    var body: some View {
        VStack(spacing: 10) {
            ForEach(0..<count, id: \.self) { _ in AuroraSkeletonCard(height: height) }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

// MARK: - No connection

/// Floats above the tab bar while the phone has no connection.
struct AuroraOfflineBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Aurora.warn)
            Text("No connection")
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(Aurora.text)
            Text("Showing what last loaded")
                .scaledFont(size: 13)
                .foregroundStyle(Aurora.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 16)
        .frame(minHeight: 38)
        .background(Capsule().fill(Aurora.base.opacity(0.92)))
        .glass(radius: 19)
        .shadow(color: Color.black.opacity(0.35), radius: 10, y: 4)
        .accessibilityElement(children: .combine)
        .onAppear {
            AccessibilityNotification.Announcement("No connection. Showing what last loaded.").post()
        }
    }
}

// MARK: - List row label

/// A `List` row label with a quiet icon. A plain `Label` in a List paints its icon
/// in the app tint (mint), and mint is a signal, not a surface.
struct AuroraRowLabel: View {
    let title: String
    let systemImage: String
    var destructive = false

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(destructive ? Color.red : Aurora.textSecondary)
        }
    }
}
