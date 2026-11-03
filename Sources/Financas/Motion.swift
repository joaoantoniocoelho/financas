import SwiftUI

/// A money amount that fades in softly when it appears and cross-fades to new values.
/// Style it like any `Text` (font, weight, monospaced digits) from the outside.
struct AnimatedMoney: View {
    let value: Double
    var hidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        Text(AppFormat.money(value, hidden: hidden))
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: value)
            .opacity(visible || reduceMotion ? 1 : 0)
            .blur(radius: visible || reduceMotion ? 0 : 4)
            .onAppear {
                guard !visible else { return }
                withAnimation(.easeOut(duration: 0.45).delay(0.1)) { visible = true }
            }
    }
}

/// Cards rise and fade in one after another when a screen first appears.
private struct Entrance: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 18)
            .scaleEffect(visible || reduceMotion ? 1 : 0.98, anchor: .top)
            .onAppear {
                guard !visible else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.82).delay(reduceMotion ? 0 : Double(order) * 0.06)) {
                    visible = true
                }
            }
    }
}

extension View {
    func entrance(_ order: Int) -> some View { modifier(Entrance(order: order)) }
}

/// Rows and cards shrink slightly while pressed.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
