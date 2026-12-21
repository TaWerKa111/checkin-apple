import Foundation
import GarageCore
import Testing

struct FinanceTests {
    private let car = Car(name: "Машина")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func day(_ month: Int, _ day: Int = 1, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test func selectedRangeAndComparisonUseOnlyRecordedCarExpenses() {
        let rows = [
            Entry(carID: car.id, date: day(2), kind: .fuel, kopecks: 10_000),
            Entry(carID: car.id, date: day(3), kind: .fuel, kopecks: 15_000),
            Entry(carID: car.id, date: day(3, 12), kind: .fuel, kopecks: -2_000),
            Entry(carID: car.id, date: day(3, 20), kind: .service, kopecks: 36_000),
            Entry(carID: car.id, date: day(3, 20), kind: .mileage, kopecks: 99_000),
            Entry(carID: car.id, date: day(4), kopecks: 5_000),
            Entry(carID: car.id, date: day(5), kopecks: 100_000),
            Entry(carID: UUID(), date: day(3, 20), kopecks: 99_000)
        ]
        let finance = Finance(car: car, entries: rows, now: day(4, 11), calendar: calendar)
        #expect(finance.currentMonthRubles == 50)
        #expect(finance.change?.difference == 390)
        #expect(finance.change?.byKind[.fuel] == 30)
        #expect(finance.change?.byKind[.service] == 360)
        #expect(finance.spending.count == 5)
        let march = DateInterval(start: day(3), end: day(4))
        #expect(finance.months(in: march).map(\.rubles) == [490])
        #expect(finance.expenses(in: march).count == 3)
        let answer = FinanceIntent.spendingChange.answer(from: finance, purchaseDate: nil)
        #expect(answer.contains("390"))
        #expect(answer.contains("сервис"))
    }

    @Test func reserveKeepsCivilDatesAndUnknownCosts() {
        var due = Entry(carID: car.id, date: day(2), kind: .service, category: "Масло", kopecks: 120_000)
        due.dueDate = MaintenanceDay(day(6, 4), timeZone: calendar.timeZone)
        var unpriced = Entry(carID: car.id, date: day(2), kind: .service, category: "Фильтр")
        unpriced.dueDate = MaintenanceDay(day(6, 5), timeZone: calendar.timeZone)
        let undated = Entry(carID: car.id, date: day(2), kind: .service, category: "Ремень", dueKM: 80_000)
        var overdue = Entry(carID: car.id, date: day(2), kind: .service, category: "Тормоза")
        overdue.dueDate = MaintenanceDay(day(4), timeZone: calendar.timeZone)
        overdue.estimatedKopecks = 35_000
        let finance = Finance(car: car, entries: [undated, due, unpriced, overdue], now: day(5, 4), calendar: calendar)
        #expect(finance.reserveThrough == day(8, 2))
        #expect(finance.reserves.map(\.dueDate) == [day(4), day(6, 4), day(6, 5)])
        #expect(finance.reserves.first?.isOverdue == true)
        #expect(finance.reserves.last?.rubles == nil)
        #expect(finance.knownReserveRubles == 1_550)
        #expect(finance.undatedReserves.map(\.id) == [undated.id])
        let answer = FinanceIntent.summerService.answer(from: finance, purchaseDate: nil)
        #expect(answer.contains("Масло"))
        #expect(answer.contains("Фильтр, без оценки"))
        #expect(!answer.contains("Тормоза"))
    }

    @Test func summerAnswerDistinguishesMileageEstimatesFromDocumentDates() {
        var oil = Entry(carID: car.id, date: day(5, 20), kind: .service, category: "Масло",
                        odometer: 12_000, dueKM: 14_000)
        oil.estimatedKopecks = 500_000
        var insurance = Entry(carID: car.id, date: day(5, 20), kind: .service, category: "Страховка")
        insurance.maintenanceType = .insurance
        insurance.dueDate = MaintenanceDay(day(6, 9), timeZone: calendar.timeZone)
        let reading = Entry(carID: car.id, date: day(5, 10), kind: .mileage, odometer: 11_000)
        let finance = Finance(car: car, entries: [reading, oil, insurance], now: day(5, 20), calendar: calendar)
        #expect(finance.reserves.first(where: { $0.id == oil.id })?.dueDate == day(6, 9))
        let answer = FinanceIntent.summerService.answer(from: finance, purchaseDate: nil)
        #expect(answer.contains("Масло"))
        #expect(answer.contains("прогноз по пробегу"))
        #expect(!answer.contains("Страховка"))
    }

    @Test func replanningUsesNetPriceAndMonthlySavings() {
        let value = Finance.Replacement(price: 1_000_000, sale: 880_000, currentMonthly: 19_000, replacementMonthly: 9_000)
        #expect(value.upfront == 120_000)
        #expect(value.paybackMonths == 12)
        #expect(value.differenceAfterYear == 0)
        let costlier = Finance.Replacement(price: 900_000, sale: 880_000, currentMonthly: 19_000, replacementMonthly: 22_000)
        #expect(costlier.paybackMonths == nil)
        #expect(costlier.differenceAfterYear == 56_000)
    }

    @Test func russianQuestionsUseEvidenceAndExplainMissingData() {
        #expect(FinanceIntent(question: "Сколько потратил с момента покупки?") == .ownership)
        #expect(FinanceIntent(question: "Когда последний раз меняли свечи?") == .lastPlugs)
        #expect(FinanceIntent(question: "Какое обслуживание предстоит летом?") == .summerService)
        #expect(FinanceIntent(question: "Почему выросли расходы?") == .spendingChange)
        #expect(FinanceIntent(question: "Какая рыночная цена?") == .unsupported)
        let first = Entry(carID: car.id, date: day(2), kopecks: 12_300)
        let plugs = Entry(carID: car.id, date: day(3), kind: .service, category: "Свечи зажигания",
                          kopecks: 45_600, odometer: 60_000)
        let foreign = Entry(carID: UUID(), date: day(4), kind: .service, category: "Свечи накаливания")
        let finance = Finance(car: car, entries: [first, plugs, foreign], now: day(5), calendar: calendar)
        #expect(FinanceIntent.ownership.answer(from: finance, purchaseDate: nil).contains("Укажите дату покупки"))
        #expect(FinanceIntent.ownership.answer(from: finance, purchaseDate: day(3)).contains("456"))
        #expect(FinanceIntent.lastPlugs.answer(from: finance, purchaseDate: nil).contains("Свечи зажигания"))
        #expect(!FinanceIntent.lastPlugs.answer(from: finance, purchaseDate: nil).contains("накаливания"))
        #expect(FinanceIntent.summerService.answer(from: finance, purchaseDate: nil).contains("нет предстоящих работ"))
    }
}
