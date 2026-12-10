import XCTest
@testable import Financas

final class FinancasTests: XCTestCase {
    @MainActor

    func testNextSalaryUsesNearestPendingFixedIncome() throws {
        let database=try makeDatabase()
        let monthID=try database.createMonth(year:2026,month:9)
        try database.saveIncome(Income(id:0,monthID:monthID,date:nil,description:"Salário dia 15",category:"Salário",amount:5200,expectedDay:15,status:.pending,isFixed:true))
        try database.saveIncome(Income(id:0,monthID:monthID,date:nil,description:"Salário dia 30",category:"Salário",amount:3700,expectedDay:30,status:.pending,isFixed:true))
        let store=AppStore(database:database)
        let salary=try XCTUnwrap(store.nextSalary(referenceDate:date(2026,9,6)))
        XCTAssertEqual(salary.days,9)
        XCTAssertEqual(salary.amount,5200,accuracy:0.001)
    }

    @MainActor

    func testTotalInvestedIncludesGoalsButMonthlyContributionsDoNot() throws {
        let database=try makeDatabase()
        try database.saveInvestmentFund(InvestmentFund(id:0,name:"Viagem",assetType:.goal,openingBalance:0,currentBalance:8453,isEmergencyReserve:false))
        let monthID=try database.createMonth(year:2026,month:9,initialBalance:1000)
        let travelID=try XCTUnwrap(database.investmentFunds().first(where:{$0.name == "Viagem"})?.id)
        try database.saveInvestmentMovement(InvestmentMovement(id:0,monthID:monthID,fundID:travelID,date:date(2026,9,7),kind:.contribution,amount:100,notes:""))
        let store=AppStore(database:database)
        XCTAssertEqual(store.investmentFunds.count,3)
        XCTAssertEqual(store.totalInvested,10822.01+8553,accuracy:0.001)
        XCTAssertEqual(store.totals.investmentsActual,0,accuracy:0.001)
        XCTAssertEqual(store.investmentFunds.first(where:{$0.name == "Viagem"})?.countsAsInvestment,false)
    }

    @MainActor

    func testEmergencyReserveSumsEveryMarkedFund() throws {
        let database=try makeDatabase()
        try database.saveRecurring(RecurringExpense(id:0,description:"Aluguel",category:"Moradia",amount:1000,dueDay:5,paymentMethod:.pix,notes:"",active:true))
        try database.saveInvestmentFund(InvestmentFund(id:0,name:"Tesouro Selic",assetType:.fixedIncome,openingBalance:0,currentBalance:1467.42,isEmergencyReserve:true))
        let store=AppStore(database:database)
        XCTAssertEqual(store.emergencyReserveFunds.count,2)
        XCTAssertEqual(store.emergencyReserveBalance,10000,accuracy:0.001)
        XCTAssertEqual(store.emergencyReserveMonths,10,accuracy:0.001)
    }

    @MainActor

    func testEuroBalanceStaysApartFromReais() throws {
        let database=try makeDatabase()
        try database.saveInvestmentFund(InvestmentFund(id:0,name:"Conta em euro",assetType:.currency,openingBalance:0,currentBalance:1500,isEmergencyReserve:true,currency:.euro))
        let store=AppStore(database:database)
        let euro=try XCTUnwrap(store.investmentFunds.first(where:{$0.name == "Conta em euro"}))
        XCTAssertEqual(euro.foreignCurrency,.euro)
        XCTAssertEqual(euro.currentBalance,1500,accuracy:0.001)
        XCTAssertFalse(euro.isEmergencyReserve)
        XCTAssertEqual(store.totalInvested,10822.01,accuracy:0.001)
        XCTAssertEqual(store.emergencyReserveBalance,8532.58,accuracy:0.001)
        XCTAssertEqual(store.foreignHoldings.count,1)
        XCTAssertEqual(store.foreignHoldings.first?.total ?? 0,1500,accuracy:0.001)
        XCTAssertFalse(store.realFunds.contains(where:{$0.id == euro.id}))

        let monthID=try database.createMonth(year:2026,month:10)
        XCTAssertThrowsError(try database.saveInvestmentMovement(InvestmentMovement(id:0,monthID:monthID,fundID:euro.id,date:.now,kind:.contribution,amount:100,notes:"")))
    }

    @MainActor

    func testMonthWithoutPlanUsesMonthlyInvestmentGoal() throws {
        let database=try makeDatabase()
        try database.createMonth(year:2026,month:10)
        let store=AppStore(database:database)
        XCTAssertEqual(store.totals.investmentsPlanned,3000,accuracy:0.001)
        store.saveMonthlyInvestmentGoal(3500)
        XCTAssertEqual(try database.monthlyInvestmentGoal(),3500,accuracy:0.001)
        XCTAssertEqual(store.totals.investmentsPlanned,3500,accuracy:0.001)
    }

    func testHiddenMoneyDoesNotRevealAmount() {
        XCTAssertEqual(AppFormat.money(1999.5, hidden: true), "R$ ••••")
        XCTAssertNotEqual(AppFormat.money(1999.5, hidden: false), "R$ ••••")
    }

    private func makeDatabase(today: Date = FinancasTests.testToday) throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try Database(url: directory.appendingPathComponent("test.sqlite"), today: today)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day))!
    }

    private static let testToday = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 2))!
}
