import Foundation
import Testing
@testable import GarageCore

@Suite
struct MaintenanceTests {
    private let car = Car(name: "Test car", initialKM: 9900)
    private let calendar = Calendar(identifier: .gregorian).settingUTC

    @Test func forecastsTheEarlierLimitAndUsesLatestMatchingService() throws {
        let old = service("Oil", on: 1, km: 10_000, dueKM: 10_500, cost: 450_000)
        var renewed = service(" oil ", on: 11, km: 11_000, dueKM: 12_800)
        renewed.dueDate = deadline(31)
        var insurance = service("Insurance", on: 11)
        insurance.maintenanceType = .insurance
        insurance.dueDate = deadline(15)
        var foreign = service("Foreign", on: 11, km: 999_999, dueKM: 100)
        foreign.carID = UUID()

        let report = Maintenance(car: car, entries: [old, renewed, insurance, foreign], now: day(12), calendar: calendar)
        #expect(report.currentKM == 11_000)
        #expect(report.deadlines.map(\.id) == [insurance.id, renewed.id])
        let upcoming = try #require(report.deadlines.last)
        #expect(upcoming.forecastDate == day(29))
        #expect(upcoming.remainingKM == 1800)
        #expect(upcoming.estimatedKopecks == 450_000)
        #expect(report.forecastKopecks == 450_000)
        #expect(report.unpricedForecastCount == 1)
    }

    @Test func expiredMileageProjectionDoesNotSuppressFutureCalendarReminder() {
        let first = service("Oil", on: 1, km: 10_000)
        var next = service("Oil", on: 5, km: 10_400, dueKM: 10_500)
        next.dueDate = deadline(21)
        let schedule = Maintenance(car: car, entries: [first, next], now: day(12), calendar: calendar)
        #expect(schedule.deadlines.first?.forecastDate == day(21))
        #expect(schedule.reminders(after: day(12), calendar: calendar).count == 2)
    }

    @Test func tracksSeasonsComponentsAndRenewedDocuments() {
        var summer = service("Summer", on: 2, dueKM: 12_000)
        summer.maintenanceType = .summerTires
        var winter = service("Winter", on: 6)
        winter.maintenanceType = .winterTires
        var first = service("Battery", on: 2, dueKM: 12_000)
        first.maintenanceType = .replacement
        var second = service("Battery", on: 6, dueKM: 20_000)
        second.maintenanceType = .replacement
        var oldPolicy = service("Old insurer", on: 1)
        oldPolicy.maintenanceType = .insurance
        oldPolicy.dueDate = deadline(5)
        var newPolicy = service("New insurer", on: 6)
        newPolicy.maintenanceType = .insurance
        newPolicy.dueDate = deadline(25)
        var inspection = service("Inspection", on: 5)
        inspection.maintenanceType = .inspection
        inspection.dueDate = deadline(15)
        var registration = service("Registration", on: 4)
        registration.maintenanceType = .document
        registration.dueDate = deadline(20)

        let report = Maintenance(car: car, entries: [
            summer, winter, first, second, oldPolicy, newPolicy, inspection, registration
        ], now: day(7), calendar: calendar)
        #expect(report.fittedTires == winter)
        #expect(report.tireHistory == [winter, summer])
        #expect(report.replacements == [second, first])
        #expect(report.documents == [newPolicy, inspection, registration])
        #expect(report.deadlines.map(\.id) == [inspection.id, registration.id, newPolicy.id, second.id])
        #expect(report.deadlines.last?.forecastDate == nil)
    }

    @Test func schedulesFutureRemindersAndRetiresSupersededDeadlines() {
        var obsolete = service("Oil", on: 1)
        obsolete.dueDate = deadline(9)
        var latest = service("Oil", on: 3)
        latest.dueDate = deadline(20)
        var overdue = service("Brakes", on: 2, dueKM: 9500)
        overdue.dueDate = deadline(22)
        overdue.estimatedKopecks = 300_000
        let report = Maintenance(car: car, entries: [obsolete, latest, overdue], now: day(10), calendar: calendar)
        #expect(report.deadlines.first?.isOverdue == true)
        #expect(report.forecastKopecks == 300_000)
        let reminders = report.reminders(after: day(10), calendar: calendar)
        #expect(reminders.map(\.entryID) == [latest.id, latest.id])
        #expect(reminders.map(\.leadDays) == [7, 0])
        #expect(reminders.map(\.fireDate) == [day(13).addingTimeInterval(9 * 3600), day(20).addingTimeInterval(9 * 3600)])
    }

    @Test func legacyAndMaintenanceDataRoundTrip() throws {
        var legacy = try JSONDecoder().decode(Entry.self, from: Data("""
        {"id":"00000000-0000-0000-0000-000000000001","carID":"\(car.id)","date":0,
         "kind":"service","category":"Oil","kopecks":1000,"note":"","fullTank":false,"missedFill":false,"dueKM":14000}
        """.utf8))
        #expect(legacy.dueDate == nil)
        #expect(legacy.maintenanceType == nil)
        #expect(legacy.estimatedKopecks == nil)
        let oldReport = Maintenance(car: car, entries: [legacy], now: day(11), calendar: calendar)
        #expect(oldReport.deadlines.first?.remainingKM == 4100)

        legacy.maintenanceType = .replacement
        legacy.dueDate = deadline(21)
        legacy.estimatedKopecks = 240_100
        // CloudKit stores and imports the JSON-encoded Entry as an asset payload.
        let payload = try JSONEncoder().encode(legacy)
        #expect(try JSONDecoder().decode(Entry.self, from: payload) == legacy)
        let snapshot = GarageData(cars: [car], entries: [legacy])
        let sealed = try Backup.create(snapshot)
        #expect(try Backup.open(sealed.data, key: sealed.key) == snapshot)
    }

    @Test func calendarDeadlineKeepsItsLocalDayAcrossTimeZones() throws {
        let date = deadline(24)
        let otherZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let localDate = try #require(date.date(in: otherZone))
        #expect(MaintenanceDay(localDate, timeZone: otherZone) == date)
        #expect(localDate != day(24))
    }

    private func deadline(_ day: Int) -> MaintenanceDay {
        MaintenanceDay(self.day(day), timeZone: calendar.timeZone)
    }

    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: day))!
    }

    private func service(
        _ name: String, on date: Int, km: Int? = nil, dueKM: Int? = nil, cost: Int64 = 0
    ) -> Entry {
        Entry(carID: car.id, date: day(date), kind: .service, category: name, kopecks: cost,
              odometer: km, dueKM: dueKM)
    }
}

private extension Calendar {
    var settingUTC: Calendar {
        var calendar = self
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}
