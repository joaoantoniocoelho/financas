import SwiftUI
import WidgetKit

/// Home screen shortcuts. It shows no amounts on purpose: each button opens the app
/// straight into the matching form through a `financas://new/…` link.
@main
struct FinancasWidgetBundle: WidgetBundle {
    var body: some Widget { ShortcutsWidget() }
}

struct ShortcutsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FinancasShortcuts", provider: Provider()) { _ in
            ShortcutsView()
                // Always dark, whatever the system's appearance.
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("atalhos")
        .description("abra o resumo ou registre uma saída ou entrada.")
        .supportedFamilies([.systemMedium])
    }
}

private struct Entry: TimelineEntry { let date: Date }

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

/// The dark values of the design system's tokens. The widget is a separate target and never turns light.
private enum Brand {
    static let canvas = Color(red: 11 / 255, green: 11 / 255, blue: 13 / 255)
    static let accent = Color(red: 252 / 255, green: 160 / 255, blue: 82 / 255)
    static let ink = Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255)
}

private struct ShortcutsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("finanças\(Text(".").foregroundColor(Brand.accent))")
                .font(.custom("FinancasFraunces-Display", size: 20))
                .foregroundStyle(Brand.ink)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                shortcut("resumo", "square.grid.2x2", "open/summary")
                shortcut("saída", "arrow.up", "new/outflow")
                shortcut("entrada", "arrow.down", "new/income")
            }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    private func shortcut(_ title: String, _ symbol: String, _ route: String) -> some View {
        Link(destination: URL(string: "financas://\(route)")!) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 19))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 50, height: 50)
                    .background(.white.opacity(0.12), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    .widgetAccentable()
                Text(title)
                    .font(.custom("FinancasSans-Medium", size: 12))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// The canvas with the warm light, as in the app.
private struct WidgetBackground: View {
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Brand.canvas
                RadialGradient(colors: [Brand.accent.opacity(0.16), .clear], center: UnitPoint(x: 0.92, y: -0.06), startRadius: 0, endRadius: geometry.size.width * 0.8)
            }
        }
    }
}
