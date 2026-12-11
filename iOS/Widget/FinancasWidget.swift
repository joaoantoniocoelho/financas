import SwiftUI
import WidgetKit

/// The home screen's way into the agent. It shows no amounts on purpose: the line opens the
/// conversation and each shortcut opens the app straight into its form, through `financas://` links.
@main
struct FinancasWidgetBundle: WidgetBundle {
    var body: some Widget { AgentWidget() }
}

struct AgentWidget: Widget {
    var body: some WidgetConfiguration {
        // The kind is kept from when the widget only had shortcuts, so the ones already placed keep working.
        StaticConfiguration(kind: "FinancasShortcuts", provider: Provider()) { _ in
            AgentWidgetView()
                // Always dark, whatever the system's appearance.
                .environment(\.colorScheme, .dark)
        }
        .configurationDisplayName("tostão")
        .description("fale com o tostão ou registre uma saída ou entrada.")
        .supportedFamilies([.systemSmall, .systemMedium])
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
    static let onAccent = Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)
    static let ink = Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255)
    static let inkSecondary = Color(red: 199 / 255, green: 199 / 255, blue: 204 / 255)

    static func sans(_ size: CGFloat) -> Font { .custom("FinancasSans-Medium", size: size) }
    static func link(_ route: String) -> URL { URL(string: "financas://\(route)")! }
}

private struct AgentWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemSmall { small } else { medium }
        }
        .containerBackground(for: .widget) { WidgetBackground() }
    }

    /// The small size takes a single destination, so the whole of it opens the conversation.
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            Tostao().frame(width: 48, height: 48)
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 6) {
                Text("fale com o tostão")
                    .font(.custom("FinancasFraunces-Display", size: 20))
                    .foregroundStyle(Brand.ink)
                    .lineSpacing(-2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                sendMark
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(Brand.link("new/chat"))
    }

    /// The conversation first; recording by hand stays one tap away below it.
    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Tostao().frame(width: 30, height: 30)
                Text("tostão\(Text(".").foregroundColor(Brand.accent))")
                    .font(.custom("FinancasFraunces-Display", size: 20))
                    .foregroundStyle(Brand.ink)
            }
            Spacer(minLength: 8)
            Link(destination: Brand.link("new/chat")) {
                HStack(spacing: 8) {
                    Text("escreva para o tostão…").font(Brand.sans(14)).foregroundStyle(Brand.inkSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    sendMark
                }
                .padding(.leading, 16).padding(.trailing, 6)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(.white.opacity(0.10), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                shortcut("saída", "arrow.up", "new/outflow")
                shortcut("entrada", "arrow.down", "new/income")
                shortcut("resumo", "square.grid.2x2", "open/summary")
            }
            .frame(height: 34)
        }
    }

    private var sendMark: some View {
        Image(systemName: "arrow.up")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Brand.onAccent)
            .frame(width: 28, height: 28)
            .background(Brand.accent, in: Circle())
            .widgetAccentable()
    }

    private func shortcut(_ title: String, _ symbol: String, _ route: String) -> some View {
        Link(destination: Brand.link(route)) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                Text(title).font(Brand.sans(13)).lineLimit(1)
            }
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white.opacity(0.08), in: Capsule())
        }
    }
}

/// The agent as he looks in the app. He keeps his colors when the home screen tints its widgets.
private struct Tostao: View {
    var body: some View {
        if let image = UIImage(named: "tostao") {
            if #available(iOS 18.0, *) {
                Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFit()
            } else {
                Image(uiImage: image).resizable().scaledToFit()
            }
        }
    }
}

/// A deep, clear black lit by the agent's orange from the corner he sits in.
private struct WidgetBackground: View {
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                RadialGradient(colors: [Brand.accent.opacity(0.42), Brand.accent.opacity(0.10), .clear], center: UnitPoint(x: 0.0, y: 0.0), startRadius: 0, endRadius: geometry.size.width * 0.75)
            }
        }
    }
}
