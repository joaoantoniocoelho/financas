#if os(macOS)
import AppKit
import SwiftUI

private enum MenuBarLayout {
    static let width: CGFloat = 380
    static let padding: CGFloat = 12
    static let sectionSpacing: CGFloat = 8

    static let markSize: CGFloat = 30
    static let titleSize: CGFloat = 20
    static let headerSpacing: CGFloat = 8
    static let titleStackSpacing: CGFloat = 0

    static let monthStepperHeight: CGFloat = 24
    static let monthStepperChevronSize: CGFloat = 12

    static let balancePaddingH: CGFloat = 12
    static let balancePaddingV: CGFloat = 8
    static let balanceSpacing: CGFloat = 2
    static let balanceCorner: CGFloat = 14

    static let infoRowSpacing: CGFloat = 8
    static let actionSpacing: CGFloat = 8
    static let actionMinHeight: CGFloat = 28
    static let actionCorner: CGFloat = 10

    static let footerIconSize: CGFloat = 18
    static let clickTarget: CGFloat = 24
}

struct MenuBarView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("hideAmounts") private var hideAmounts = false
    @AppStorage(Concierge.nameKey) private var userName = ""
    @State private var editingExpense: Expense?
    @State private var editingIncome: Income?

    let openMainWindow: () -> Void

    var body: some View {
        overview
            .environment(\.hideAmounts, hideAmounts)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: MenuBarLayout.sectionSpacing) {
            header

            if let month = store.selectedMonth {
                monthPicker
                balanceCard(month)
                totals

                if let salary = store.nextSalary() {
                    nextSalary(salary)
                }

                Divider()
                quickActions(month)
            } else {
                VStack(spacing: 6) {
                    Ichiro(pose: .sleeping).frame(width: 72, height: 72)
                    Text.titled("vamos começar", mark: "?").font(AppFont.serif(22)).foregroundStyle(AppBrand.ink)
                    Text("crie o primeiro mês e eu organizo o resto.").font(AppFont.caption).foregroundStyle(AppBrand.inkSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)

                Button("criar primeiro mês") {
                    store.createNextMonth()
                }
                .brandAction(.primary, fullWidth: true)
            }

            Divider()
            footer
        }
        .padding(MenuBarLayout.padding)
        .frame(width: MenuBarLayout.width)
        .fixedSize(horizontal: false, vertical: true)
        .background { BrandBackground() }
        .overlay(alignment: .bottom) { NoticeToast() }
        .environment(\.hideAmounts, hideAmounts)
        .sheet(item: $editingExpense) { ExpenseEditor(item: $0) }
        .sheet(item: $editingIncome) { IncomeEditor(item: $0) }
        .alert(
            "não consegui concluir isso.",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )
        ) {
            Button("ok") { store.errorMessage = nil }.pointerCursor()
        } message: {
            Text(store.errorMessage ?? "erro desconhecido")
        }
    }

    private var header: some View {
        HStack(spacing: MenuBarLayout.headerSpacing) {
            BrandMark().frame(width: MenuBarLayout.markSize, height: MenuBarLayout.markSize)
            VStack(alignment: .leading, spacing: MenuBarLayout.titleStackSpacing) {
                Text.titled("finanças").font(AppFont.serif(MenuBarLayout.titleSize)).foregroundStyle(AppBrand.ink)
                Text(Concierge.greeting(name: Concierge.displayName(stored: userName))).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
            }
            Spacer(minLength: 8)
            Button {
                hideAmounts.toggle()
            } label: {
                Image(systemName: hideAmounts ? "eye.slash" : "eye")
                    .foregroundStyle(AppBrand.ink)
                    .frame(minWidth: MenuBarLayout.clickTarget, minHeight: MenuBarLayout.clickTarget)
            }
            .buttonStyle(.plain).pointerCursor()
            .help(hideAmounts ? "mostrar valores" : "ocultar valores")
        }
    }

    private var monthPicker: some View {
        HStack(spacing: 10) {
            monthStepButton(offset: -1, symbol: "chevron.left", help: "mês anterior")
            Text(monthStepperLabel)
                .font(AppFont.sans(14, .medium))
                .foregroundStyle(AppBrand.inkSecondary)
                .frame(maxWidth: .infinity)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityLabel("mês")
                .accessibilityValue(store.selectedMonth?.displayTitle ?? "")
            monthStepButton(offset: 1, symbol: "chevron.right", help: "próximo mês")
        }
        .frame(minHeight: MenuBarLayout.monthStepperHeight)
    }

    private var monthStepperLabel: String {
        store.selectedMonth?.displayTitle ?? ""
    }

    private func monthStepButton(offset: Int, symbol: String, help: String) -> some View {
        let enabled = adjacentMonthID(offset) != nil
        return Button {
            guard let id = adjacentMonthID(offset) else { return }
            store.select(id)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: MenuBarLayout.monthStepperChevronSize, weight: .semibold))
                .foregroundStyle(enabled ? AppBrand.ink : AppBrand.inkMuted)
                .frame(width: MenuBarLayout.clickTarget, height: MenuBarLayout.clickTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerCursor()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(help)
    }

    private func adjacentMonthID(_ offset: Int) -> Int64? {
        guard let id = store.selectedMonthID,
              let index = store.months.firstIndex(where: { $0.id == id }) else { return nil }
        let next = index + offset
        guard store.months.indices.contains(next) else { return nil }
        return store.months[next].id
    }

    private func balanceCard(_ month: BudgetMonth) -> some View {
        VStack(alignment: .leading, spacing: MenuBarLayout.balanceSpacing) {
            Text("saldo atual").font(AppFont.eyebrow).foregroundStyle(AppBrand.inkMuted)
            Text(AppFormat.money(month.currentBalance, hidden: hideAmounts))
                .font(AppFont.serif(34))
                .foregroundStyle(AppBrand.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, MenuBarLayout.balancePaddingH)
        .padding(.vertical, MenuBarLayout.balancePaddingV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile(cornerRadius: MenuBarLayout.balanceCorner)
    }

    private var totals: some View {
        MenuBarInfoRow(
            icon: "clock",
            title: "pendentes",
            detail: "a pagar \(AppFormat.money(store.totals.pending, hidden: hideAmounts)) · na fatura \(AppFormat.money(store.totals.invoice, hidden: hideAmounts))",
            amount: store.totals.pending + store.totals.invoice,
            hidden: hideAmounts
        )
    }

    private func nextSalary(_ salary: NextSalary) -> some View {
        MenuBarInfoRow(
            icon: "calendar.badge.clock",
            title: "próxima entrada fixa",
            detail: salary.days == 0 ? "hoje" : "em \(salary.days) \(salary.days == 1 ? "dia" : "dias")",
            amount: salary.amount,
            hidden: hideAmounts
        )
    }

    private func quickActions(_ month: BudgetMonth) -> some View {
        HStack(spacing: MenuBarLayout.actionSpacing) {
            Button("nova saída") {
                editingExpense = Expense(
                    id: 0, monthID: month.id, recurringID: nil, date: .now,
                    description: "", category: "Outros", amount: 0,
                    paymentMethod: .pix, status: .pending,
                    competenceYear: nil, competenceMonth: nil, notes: "", isRecurring: false
                )
            }
            .brandAction(fullWidth: true)

            Button("nova entrada") {
                editingIncome = Income(
                    id: 0, monthID: month.id, date: .now, description: "",
                    category: "Outros", amount: 0, expectedDay: nil,
                    status: .pending, isFixed: false
                )
            }
            .brandAction(fullWidth: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(action: openMainWindow) {
                Label {
                    Text("abrir finanças")
                } icon: {
                    BrandMark()
                        .frame(width: MenuBarLayout.footerIconSize, height: MenuBarLayout.footerIconSize)
                        .clipShape(RoundedRectangle(cornerRadius: MenuBarLayout.footerIconSize * 0.28, style: .continuous))
                }
            }
            .buttonStyle(.plain).pointerCursor()
            .font(AppFont.sans(14))
            .foregroundStyle(AppBrand.ink)
            .frame(minHeight: MenuBarLayout.clickTarget)
            Spacer(minLength: 8)
            Menu {
                Button("novo mês", systemImage: "plus") {
                    store.createNextMonth()
                }
                Divider()
                Button("encerrar finanças", systemImage: "power") {
                    NSApplication.shared.terminate(nil)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: MenuBarLayout.clickTarget, height: MenuBarLayout.clickTarget)
            }
            .menuStyle(.borderlessButton)
            .controlSize(.small)
            .fixedSize()
        }
    }
}

private struct MenuBarInfoRow: View {
    let icon: String
    let title: String
    let detail: String
    let amount: Double
    let hidden: Bool

    var body: some View {
        HStack(spacing: MenuBarLayout.infoRowSpacing) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(AppBrand.inkSecondary)
                .frame(width: MenuBarLayout.clickTarget, height: MenuBarLayout.clickTarget)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(AppFont.caption).foregroundStyle(AppBrand.inkMuted)
                Text(detail)
                    .font(AppFont.sans(13, .medium))
                    .foregroundStyle(AppBrand.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 8)
            Text(AppFormat.money(amount, hidden: hidden))
                .font(AppFont.sans(14, .semibold))
                .foregroundStyle(AppBrand.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
#endif
