import SwiftUI
import Charts

/// Spending split into the slices of the donut, and which color each one gets.
enum CategoryChart {
    /// The palette was validated for color blindness with seven colors. Past that, hues stop being
    /// distinguishable, so the smallest categories fold into one neutral slice.
    static let maxColored = 7
    static let foldedID = "outros"

    struct Slice: Identifiable {
        let id: String
        let name: String
        let total: Double
        let share: Double
        let items: [Expense]
        /// An index into `AppBrand.chart`, or nil for the neutral folded slice.
        let colorSlot: Int?
    }

    /// A category keeps its color from month to month, whatever its rank.
    private static let preferredSlot = [
        "Moradia": 0, "SaaS / Projetos": 0,
        "Saúde": 1, "Compras": 1,
        "Mercado": 2, "Lazer": 2,
        "Carro": 3, "Presentes": 3,
        "Assinaturas": 4, "Educação": 4,
        "Transporte/Uber": 5, "Viagens": 5,
        "Alimentação fora": 6, "Pets": 6,
    ]

    /// The same statuses as the rest of the summary: what was paid, prepaid or is on the card bill.
    static func slices(from expenses: [Expense]) -> [Slice] {
        let spent = expenses.filter { [.paid, .prepaid, .invoice].contains($0.status) }
        let total = spent.reduce(0) { $0 + $1.amount }
        guard total > 0 else { return [] }
        let sum = { (items: [Expense]) in items.reduce(0) { $0 + $1.amount } }
        let groups = Dictionary(grouping: spent, by: \.category)
            .sorted { sum($0.value) != sum($1.value) ? sum($0.value) > sum($1.value) : $0.key < $1.key }
        let named = groups.filter { $0.key != "Outros" }
        let colored = named.prefix(maxColored)
        let folded = named.dropFirst(maxColored).flatMap(\.value) + (groups.first { $0.key == "Outros" }?.value ?? [])

        var used = Set<Int>()
        var result: [Slice] = colored.map { group in
            // Two categories can share a preferred color; in a chart where both show, the second moves over.
            let preferred = preferredSlot[group.key] ?? 0
            let slot = used.contains(preferred) ? (0..<maxColored).first { !used.contains($0) } ?? preferred : preferred
            used.insert(slot)
            return Slice(id: group.key, name: group.key.display, total: sum(group.value), share: sum(group.value) / total,
                         items: group.value.sorted { $0.amount > $1.amount }, colorSlot: slot)
        }
        if !folded.isEmpty {
            result.append(Slice(id: foldedID, name: foldedID, total: sum(folded), share: sum(folded) / total,
                                items: folded.sorted { $0.amount > $1.amount }, colorSlot: nil))
        }
        return result
    }
}

/// Spending by category: the donut for the split at a glance, the list below for the exact values.
struct CategoryDonut: View {
    @Environment(\.hideAmounts) private var hideAmounts
    let expenses: [Expense]
    @State private var selectedID: String?

    private var slices: [CategoryChart.Slice] { CategoryChart.slices(from: expenses) }
    private var total: Double { slices.reduce(0) { $0 + $1.total } }

    var body: some View {
        let slices = slices
        SectionTitle(title: "gastos por categoria.", caption: slices.isEmpty ? nil : "pagos, antecipados e na fatura")
        if slices.isEmpty {
            Text("quando você pagar algo, eu mostro aqui por categoria.")
                .font(AppFont.body).foregroundStyle(AppBrand.inkSecondary)
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .tile(cornerRadius: 24)
        } else {
            VStack(spacing: 12) {
                donut(slices)
                VStack(spacing: 0) {
                    ForEach(slices) { row($0) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 10)
            .tile()
        }
    }

    private func color(_ slice: CategoryChart.Slice) -> Color {
        slice.colorSlot.map { AppBrand.chart[$0] } ?? AppBrand.inkMuted
    }

    private func toggle(_ id: String) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { selectedID = selectedID == id ? nil : id }
    }

    private func donut(_ slices: [CategoryChart.Slice]) -> some View {
        let current = slices.first { $0.id == selectedID }
        return ZStack {
            Chart(slices) { slice in
                SectorMark(
                    angle: .value("valor", slice.total),
                    innerRadius: .ratio(0.68),
                    outerRadius: .ratio(slice.id == selectedID ? 1 : 0.94),
                    angularInset: 1.5
                )
                .cornerRadius(2)
                .foregroundStyle(color(slice))
                .opacity(selectedID == nil || slice.id == selectedID ? 1 : 0.35)
            }
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { event in
                            guard let angle = value(at: event.location, proxy: proxy, geometry: geometry) else { return }
                            var accumulated = 0.0
                            for slice in slices {
                                accumulated += slice.total
                                if angle <= accumulated { toggle(slice.id); return }
                            }
                        })
                }
            }
            VStack(spacing: 2) {
                Text(current?.name ?? "total").font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted).lineLimit(1)
                Text(AppFormat.money(current?.total ?? total, hidden: hideAmounts))
                    .font(AppFont.serif(22)).foregroundStyle(AppBrand.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(current.map { "\(percent($0))% do total" } ?? "\(slices.count) \(slices.count == 1 ? "categoria" : "categorias")")
                    .font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
            }
            .frame(maxWidth: 130)
            .allowsHitTesting(false)
        }
        .frame(width: 220, height: 220)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("gastos por categoria")
        .accessibilityValue(slices.map { "\($0.name), \(percent($0))%" }.joined(separator: "; "))
    }

    /// The tapped position as an amount along the ring, or nil outside it.
    private func value(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) -> Double? {
        guard let anchor = proxy.plotFrame else { return nil }
        let frame = geometry[anchor]
        let point = CGPoint(x: location.x - frame.minX, y: location.y - frame.minY)
        let distance = hypot(point.x - frame.width / 2, point.y - frame.height / 2)
        let radius = min(frame.width, frame.height) / 2
        guard distance >= radius * 0.5, distance <= radius * 1.1 else { return nil }
        return proxy.value(atAngle: proxy.angle(at: point))
    }

    private func percent(_ slice: CategoryChart.Slice) -> Int { Int((slice.share * 100).rounded()) }

    @ViewBuilder private func row(_ slice: CategoryChart.Slice) -> some View {
        let open = selectedID == slice.id
        Button { toggle(slice.id) } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color(slice)).frame(width: 10, height: 10)
                Text(slice.name).foregroundStyle(AppBrand.ink).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(AppFormat.money(slice.total, hidden: hideAmounts)) · \(percent(slice))%")
                    .monospacedDigit().foregroundStyle(open ? AppBrand.ink : AppBrand.inkSecondary).lineLimit(1)
            }
            .font(AppFont.sans(15, open ? .semibold : .regular))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .accessibilityHint(open ? "fecha os lançamentos" : "mostra os lançamentos")
        if open {
            VStack(spacing: 0) {
                ForEach(slice.items) { expense in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(expense.description).font(AppFont.sans(14, .medium)).foregroundStyle(AppBrand.ink).lineLimit(1)
                            Text(detail(expense, in: slice)).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted).lineLimit(1)
                        }
                        Spacer()
                        Text(AppFormat.money(expense.amount, hidden: hideAmounts)).font(AppFont.sans(14, .medium)).monospacedDigit().foregroundStyle(AppBrand.ink)
                    }
                    .frame(minHeight: 52)
                    if expense.id != slice.items.last?.id { Rectangle().fill(AppBrand.line).frame(height: 0.5) }
                }
            }
            .padding(.horizontal, 14)
            .tile(cornerRadius: 18, fill: AppBrand.well)
            .padding(.bottom, 8)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    /// The folded slice mixes categories, so each of its rows names its own.
    private func detail(_ expense: Expense, in slice: CategoryChart.Slice) -> String {
        let status = expense.status.rawValue.display
        return slice.colorSlot == nil ? "\(expense.category.display) · \(status)" : status
    }
}
