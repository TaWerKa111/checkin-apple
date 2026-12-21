import Foundation
import GarageCore
import Testing

struct InsightsTests {
    private let car = Car(name: "Test", initialKM: 1_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    @Test func forecastUsesConsecutiveCompletedMonthsForOneCar() throws {
        let rows = [
            expense(2025, 9, amount: 100_000),
            expense(2025, 10, amount: 200_000),
            expense(2025, 11, amount: 600_000),
            expense(2025, 12, amount: 10_000_000),
            expense(2025, 12, day: 20, amount: 10_000_000),
            Entry(carID: UUID(), date: date(2025, 11), kopecks: 999_999)
        ]
        let report = insights(rows, now: date(2025, 12, 10))
        let forecast = try #require(report.forecast)
        #expect(forecast.month == date(2026, 1))
        #expect(forecast.expectedRubles == 3_000)
        #expect(forecast.observedRange == 1_000...6_000)
        #expect(report.ownership.total == 10_900_000)
        #expect(insights(Array(rows.dropFirst()), now: date(2025, 12, 10)).forecast == nil)
    }

    @Test func onlySpendingBracketedByReadingsProducesCostPerKilometer() {
        let start = Entry(carID: car.id, date: date(2025, 1), kind: .mileage, odometer: 2_000)
        let end = Entry(carID: car.id, date: date(2025, 3), kind: .mileage, odometer: 2_500)
        let covered = expense(2025, 2, amount: 150_000)
        let early = expense(2024, 12, amount: 200_000)
        let now = date(2025, 4)
        #expect(insights([covered], now: now).ownership.distance == nil)
        #expect(insights([start, covered, end], now: now).ownership.rublesPerKM == 3)
        #expect(insights([early, start, covered, end], now: now).ownership.rublesPerKM == nil)
        var reset = end
        reset.date = date(2025, 3, 20)
        reset.odometer = 20
        #expect(insights([start, covered, end, reset], now: now).ownership.distance == nil)
    }

    @Test func fullTankMeasurementsIncludePartialsAndBreakOnMissedFill() throws {
        let rows = [
            fuel(1, km: 1_000, liters: 45, full: true),
            fuel(2, km: nil, liters: 10, full: false),
            fuel(3, km: 1_500, liters: 30, full: true),
            fuel(4, km: 1_750, liters: 20, full: true, missed: true),
            fuel(5, km: 2_000, liters: 20, full: true),
            fuel(6, km: 2_100, liters: nil, full: false),
            fuel(7, km: 2_250, liters: 20, full: true),
            fuel(8, km: 2_500, liters: 20, full: true)
        ]
        let report = insights(rows.reversed(), now: date(2025, 2))
        #expect(report.fuelIntervals.map(\.distance) == [500, 250, 250])
        #expect(report.fuelIntervals.map(\.consumption) == [8, 8, 8])
        #expect(report.tripConsumption == 8)
        #expect(report.tripPrice == 50)
        #expect(report.latestFuelAnomaly == nil)
        #expect(insights(rows, now: date(2025, 7)).tripPrice == nil)
    }

    @Test func ambiguousSameDateFillsCannotCloseOrOpenAnInterval() {
        let rows = [
            fuel(1, km: 1_000, liters: 40, full: true),
            fuel(2, km: nil, liters: 5, full: false),
            fuel(2, km: 1_500, liters: 35, full: true),
            fuel(3, km: 2_000, liters: 40, full: true),
            fuel(4, km: 2_500, liters: 40, full: true)
        ]
        #expect(insights(rows, now: date(2025, 2)).fuelIntervals.map(\.id) == [rows[4].id])
    }

    @Test func fuelAnomalyNeedsBaselineAndMeaningfulDistanceAndDeviation() throws {
        let base = [
            fuel(1, km: 1_000, liters: 40, full: true),
            fuel(3, km: 1_500, liters: 39, full: true),
            fuel(5, km: 2_000, liters: 40, full: true),
            fuel(7, km: 2_500, liters: 41, full: true)
        ]
        let spike = fuel(9, km: 3_000, liters: 55, full: true)
        let anomaly = try #require(insights(base + [spike], now: date(2025, 2)).latestFuelAnomaly)
        #expect(anomaly.baseline == 8)
        #expect(anomaly.interval.id == spike.id)
        #expect(insights(Array(base.dropFirst()) + [spike], now: date(2025, 2)).latestFuelAnomaly == nil)
        let short = fuel(9, km: 2_520, liters: 10, full: true)
        let routine = fuel(9, km: 3_000, liters: 42, full: true)
        #expect(insights(base + [short], now: date(2025, 2)).latestFuelAnomaly == nil)
        #expect(insights(base + [routine], now: date(2025, 2)).latestFuelAnomaly == nil)
    }

    @Test func wintersCloseInMarchAndReplayOmitsUnloggedMonths() throws {
        let rows = [
            expense(2023, 12, amount: 100), expense(2024, 1, amount: 100), expense(2024, 2, amount: 100),
            expense(2024, 12, amount: 200), expense(2025, 1, amount: 200), expense(2025, 2, amount: 200)
        ]
        #expect(insights(rows, now: date(2025, 2, 28)).winterComparison == nil)
        let report = insights(rows, now: date(2025, 3))
        let winter = try #require(report.winterComparison)
        #expect(winter.recent.start == date(2024, 12))
        #expect(winter.recentTotal == 600)
        #expect(winter.previousTotal == 300)
        #expect(winter.recentConsumption == nil)
        #expect(report.monthComparison?.recentTotal == 200)
        #expect(report.years == [2025, 2024, 2023])
        #expect(report.replay(year: 2024)?.months.map(\.id) == [date(2024, 1), date(2024, 2), date(2024, 12)])
        #expect(report.replay(year: 2024)?.summary.total == 400)
        #expect(report.replay(year: 2020) == nil)
    }

    @Test func calculatorsRejectInvalidAssumptions() {
        #expect(CarInsights.tripCost(distance: 500, consumption: 8, price: 60) == 2_400)
        #expect(CarInsights.tripCost(distance: -1, consumption: 8, price: 60) == nil)
        #expect(CarInsights.tripCost(distance: 500, consumption: .infinity, price: 60) == nil)
        #expect(CarInsights.annualDepreciation(value: 2_000_000, percent: 10) == 200_000)
        #expect(CarInsights.annualDepreciation(value: 2_000_000, percent: 0) == 0)
        #expect(CarInsights.annualDepreciation(value: 2_000_000, percent: 101) == nil)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int = 1) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func insights(_ rows: [Entry], now: Date) -> CarInsights {
        CarInsights(car: car, entries: rows, now: now, calendar: calendar)
    }

    private func expense(_ year: Int, _ month: Int, day: Int = 1, amount: Int64) -> Entry {
        Entry(carID: car.id, date: date(year, month, day), kopecks: amount)
    }

    private func fuel(_ day: Int, km: Int?, liters: Int?, full: Bool, missed: Bool = false) -> Entry {
        Entry(carID: car.id, date: date(2025, 1, day), kind: .fuel,
              kopecks: Int64((liters ?? 0) * 5_000), odometer: km, milliliters: liters.map { $0 * 1000 },
              fullTank: full, missedFill: missed)
    }
}
