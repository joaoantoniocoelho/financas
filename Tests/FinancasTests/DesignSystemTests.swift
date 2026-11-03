import XCTest
@testable import Financas

final class DesignSystemTests: XCTestCase {
    func testDisplayLowercasesStoredLabels() {
        XCTAssertEqual("Pendente".display, "pendente")
        XCTAssertEqual("Na fatura".display, "na fatura")
        XCTAssertEqual("Alimentação fora".display, "alimentação fora")
        XCTAssertEqual("Setembro 2026".display, "setembro 2026")
    }

    func testDisplayKeepsAcronymsAndBrandedWords() {
        XCTAssertEqual("Débito/PIX".display, "débito/PIX")
        XCTAssertEqual("SaaS / Projetos".display, "SaaS / projetos")
        XCTAssertEqual("PLR".display, "PLR")
    }

    /// These texts are how rows are read back from the database. The new look must not change them.
    func testStoredValuesKeepTheirOriginalText() {
        XCTAssertEqual(ExpenseStatus.allCases.map(\.rawValue), ["Pendente", "Na fatura", "Pago", "Pago antecipado"])
        XCTAssertEqual(IncomeStatus.allCases.map(\.rawValue), ["A receber", "Recebido"])
        XCTAssertEqual(PaymentMethod.allCases.map(\.rawValue), ["Cartão", "Débito/PIX", "Débito automático", "Dinheiro"])
        XCTAssertEqual(InvestmentMovementKind.allCases.map(\.rawValue), ["Aporte", "Resgate"])
        XCTAssertEqual(InvestmentAssetType.fund.rawValue, "Fundo de investimento")
    }

    func testProgressCellsFillUpToTheValue() {
        XCTAssertEqual(ProgressCells.fill(value: 0, total: 6), [0, 0, 0, 0, 0, 0])
        XCTAssertEqual(ProgressCells.fill(value: 2.5, total: 4), [1, 1, 0.5, 0])
        XCTAssertEqual(ProgressCells.fill(value: 9, total: 3), [1, 1, 1])
        XCTAssertEqual(ProgressCells.fill(value: 1, total: 0), [])
    }

    func testExpenseStatusMapsToItsMark() {
        XCTAssertEqual(ExpenseStatus.paid.progress, .done)
        XCTAssertEqual(ExpenseStatus.prepaid.progress, .done)
        XCTAssertEqual(ExpenseStatus.invoice.progress, .partial)
        XCTAssertEqual(ExpenseStatus.pending.progress, .open)
    }

    func testAssistantStaysHiddenWhileThereIsNoLocalAI() {
        XCTAssertFalse(Features.assistant)
    }

    func testBundledFontsAndArtExist() {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for font in ["FinancasFraunces-Display", "FinancasFraunces-Mark", "FinancasSans-Regular", "FinancasSans-Medium", "FinancasSans-SemiBold"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/Financas/Fonts/\(font).ttf").path), font)
        }
        for pose in ["idle", "greeting", "thinking", "talking", "sleeping"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/Financas/Art/ichiro-\(pose).png").path), pose)
        }
    }
}
