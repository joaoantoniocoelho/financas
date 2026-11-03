import XCTest
@testable import Financas

final class CategoryChartTests: XCTestCase {
    private var nextID: Int64 = 0

    private func expense(_ category: String, _ amount: Double, _ status: ExpenseStatus = .paid) -> Expense {
        nextID += 1
        return Expense(id: nextID, monthID: 1, recurringID: nil, date: nil, description: category, category: category, amount: amount, paymentMethod: .pix, status: status, competenceYear: nil, competenceMonth: nil, notes: "", isRecurring: false)
    }

    func testCountsOnlyWhatWasSpentAndSortsByAmount() {
        let slices = CategoryChart.slices(from: [expense("Carro", 100), expense("Moradia", 300, .invoice), expense("Lazer", 50, .prepaid), expense("Saúde", 999, .pending)])
        XCTAssertEqual(slices.map(\.id), ["Moradia", "Carro", "Lazer"])
        XCTAssertEqual(slices[0].share, 300.0 / 450.0, accuracy: 0.0001)
    }

    func testNothingSpentHasNoSlices() {
        XCTAssertTrue(CategoryChart.slices(from: [expense("Moradia", 100, .pending)]).isEmpty)
    }

    func testACategoryKeepsItsColorWhateverItsRank() {
        let first = CategoryChart.slices(from: [expense("Moradia", 300), expense("Mercado", 100)])
        let second = CategoryChart.slices(from: [expense("Moradia", 100), expense("Mercado", 300)])
        XCTAssertEqual(first.first { $0.id == "Mercado" }?.colorSlot, second.first { $0.id == "Mercado" }?.colorSlot)
    }

    func testCategoriesSharingAPreferredColorDontCollide() {
        let slices = CategoryChart.slices(from: [expense("Moradia", 300), expense("SaaS / Projetos", 100)])
        XCTAssertNotEqual(slices[0].colorSlot, slices[1].colorSlot)
    }

    func testTheSmallestCategoriesFoldIntoANeutralSlice() {
        let names = ExpenseCategories.all.filter { $0 != "Outros" }
        let expenses = names.enumerated().map { expense($0.element, Double(100 - $0.offset)) } + [expense("Outros", 500)]
        let slices = CategoryChart.slices(from: expenses)
        XCTAssertEqual(slices.count, CategoryChart.maxColored + 1)
        XCTAssertEqual(slices.last?.id, CategoryChart.foldedID)
        XCTAssertNil(slices.last?.colorSlot)
        XCTAssertEqual(Set(slices.dropLast().compactMap(\.colorSlot)).count, CategoryChart.maxColored)
        XCTAssertEqual(slices.reduce(0) { $0 + $1.total }, expenses.reduce(0) { $0 + $1.amount }, accuracy: 0.0001)
    }
}
