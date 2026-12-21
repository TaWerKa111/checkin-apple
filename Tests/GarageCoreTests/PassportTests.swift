import Foundation
import GarageCore
import Testing

struct PassportTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    @Test func olderCarsDecodeAndPassportRoundTrips() throws {
        let legacy = Data(#"{"id":"00000000-0000-0000-0000-000000000001","name":"Legacy","initialKM":4200}"#.utf8)
        var car = try JSONDecoder().decode(Car.self, from: legacy)
        #expect(car.passport == nil)
        var passport = VehiclePassport()
        passport.specifications.vin = "WBAJA51000B123456"
        passport.specifications.rearTireSize = "245/45 R18"
        passport.specifications.frontPressureBar = 2.3
        var purchase = PassportRecord(kind: .purchase, title: "Покупка", day: day(1))
        purchase.odometer = 4300
        purchase.notes = "Первая поездка домой"
        passport.records = [purchase]
        try passport.validate()
        car.passport = passport
        let encoded = try JSONEncoder().encode(car)
        #expect(try JSONDecoder().decode(Car.self, from: encoded) == car)
    }

    @Test func rejectsInvalidSpecificationsAndRecords() throws {
        var passport = VehiclePassport()
        passport.specifications.vin = "OBAJA51000B123456"
        #expect(throws: GarageError.self) { try passport.validate() }
        passport.specifications.vin = nil
        passport.specifications.frontPressureBar = .infinity
        #expect(throws: GarageError.self) { try passport.validate() }
        passport.specifications.frontPressureBar = nil

        var record = PassportRecord(kind: .part, title: "Фильтр")
        passport.records = [record]
        #expect(throws: GarageError.self) { try passport.validate() }
        record.value = "AB-123"
        passport.records = [record, record]
        #expect(throws: GarageError.self) { try passport.validate() }
        record = PassportRecord(kind: .warranty, title: "Гарантия", day: day(5))
        record.endDay = day(4)
        passport.records = [record]
        #expect(throws: GarageError.self) { try passport.validate() }
        passport.records = [PassportRecord(kind: .trip, title: "Поездка")]
        #expect(throws: GarageError.self) { try passport.validate() }
    }

    @Test func boundsPhotosIndividuallyAndInTotal() throws {
        var passport = VehiclePassport()
        var record = PassportRecord(kind: .event, title: "Событие", day: day(1))
        record.photo = Data(repeating: 0, count: VehiclePassport.maximumPhotoBytes + 1)
        passport.records = [record]
        #expect(throws: GarageError.self) { try passport.validate() }

        let photo = Data(repeating: 0, count: VehiclePassport.maximumPhotoBytes)
        let count = VehiclePassport.maximumTotalPhotoBytes / photo.count
        passport.records = (0..<count).map { index in
            var item = PassportRecord(kind: .event, title: "Событие \(index)", day: day(1))
            item.photo = photo
            return item
        }
        try passport.validate()
        record.photo = Data([1])
        passport.records.append(record)
        #expect(throws: GarageError.self) { try passport.validate() }
    }

    @Test func biographyOrdersEventsAndUsesObservedMilestonesForThisCar() {
        var car = Car(name: "Автомобиль", initialKM: 9400)
        var passport = VehiclePassport()
        var purchase = PassportRecord(kind: .purchase, title: "Покупка", day: day(1))
        purchase.odometer = 9500
        let trip = PassportRecord(kind: .trip, title: "Поездка", day: day(3))
        passport.records = [trip, purchase]
        car.passport = passport

        let service = Entry(carID: car.id, date: date(2), kind: .service, odometer: 10_500)
        let lower = Entry(carID: car.id, date: date(4), kind: .mileage, odometer: 10_000)
        let high = Entry(carID: car.id, date: date(5), kind: .mileage, odometer: 32_600)
        let foreign = Entry(carID: UUID(), date: date(6), kind: .service, odometer: 987_654)
        let biography = VehicleBiography(car: car, entries: [high, foreign, lower, service], timeZone: utc)
        #expect(biography.currentKM == 32_600)
        #expect(biography.moments.map(\.source) == [
            .mileage(high.id, milestone: 30_000),
            .record(trip.id, .trip),
            .mileage(service.id, milestone: 10_000),
            .service(service.id),
            .record(purchase.id, .purchase)
        ])
        #expect(biography.moments.first?.odometer == 32_600)
    }

    private func day(_ day: Int) -> MaintenanceDay { MaintenanceDay(date(day), timeZone: utc) }

    private func date(_ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2025, month: 2, day: day))!
    }
}
