import SwiftUI

/// The launch: the mascot says hello and the name settles in, its dot arriving last.
struct SplashView: View {
    /// How long the animation takes to finish; the launch screen waits a little longer before leaving.
    static let duration: TimeInterval = 1.2
    /// Debug builds only: FINANCAS_SPLASH_AT=1.2 holds the splash, for screenshots.
    static let frozenTime: TimeInterval? = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FINANCAS_SPLASH_AT"].flatMap(TimeInterval.init)
        #else
        nil
        #endif
    }()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Concierge.nameKey) private var userName = ""
    @State private var shown = false
    @State private var dotShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Ichiro(pose: .greeting)
                .frame(width: 120, height: 120)
                .padding(.bottom, 20)
                .opacity(visible ? 1 : 0)
                .offset(y: visible || reduceMotion ? 0 : 14)
            Text(Concierge.greeting(name: Concierge.displayName(stored: userName)).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                .font(AppFont.eyebrow)
                .foregroundStyle(AppBrand.inkMuted)
                .opacity(visible ? 1 : 0)
            Text("finanças\(Text(".").foregroundColor(dotVisible ? AppBrand.accentInk : .clear))")
                .font(AppFont.serif(64, relativeTo: .largeTitle))
                .tracking(-1)
                .foregroundStyle(AppBrand.ink)
                .padding(.vertical, 6)
                .opacity(visible ? 1 : 0)
            Text("um mês de cada vez.")
                .font(AppFont.sans(19, relativeTo: .title3))
                .foregroundStyle(AppBrand.inkSecondary)
                .opacity(visible ? 1 : 0)
            Text("seus dados ficam neste dispositivo")
                .font(AppFont.caption)
                .foregroundStyle(AppBrand.inkMuted)
                .padding(.top, 28)
                .opacity(visible ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.bottom, 56)
        .background { BrandBackground() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Finanças")
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) { shown = true }
            withAnimation(.easeOut(duration: 0.3).delay(0.7)) { dotShown = true }
        }
    }

    private var visible: Bool { shown || reduceMotion || Self.frozenTime != nil }
    private var dotVisible: Bool { dotShown || reduceMotion || Self.frozenTime != nil }
}
