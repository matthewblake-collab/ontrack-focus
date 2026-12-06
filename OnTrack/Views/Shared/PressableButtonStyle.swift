import SwiftUI

/// Plain-looking button that answers the finger: a slight shrink and dim while pressed.
/// Drop-in replacement for `.buttonStyle(.plain)` (no tint is applied to the label).
/// Reduce Motion keeps the dim but skips the shrink.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        PressableBody(configuration: configuration, scale: scale)
    }

    private struct PressableBody: View {
        let configuration: ButtonStyleConfiguration
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            return configuration.label
                .contentShape(Rectangle())
                .scaleEffect(pressed && !reduceMotion ? scale : 1)
                .opacity(pressed ? 0.85 : 1)
                // Strong ease-out, 160ms: instant on press, quick settle on release.
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.16), value: pressed)
        }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}
