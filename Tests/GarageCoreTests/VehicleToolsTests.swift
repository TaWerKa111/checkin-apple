import Foundation
import Testing
@testable import GarageCore

@Suite("Vehicle Tools, Parking, Trip Split, Tax, Health & VIN")
struct VehicleToolsTests {
    @Test func generatesParkingSMSAndExpenseEntry() {
        #expect(ParkingCity.moscow.paySMS(zone: "1004", plate: "А123АА777", hours: 2) == "1004*А123АА777*2")
        #expect(ParkingCity.spb.paySMS(zone: "1518", plate: "А123АА78", hours: 1) == "1518*А123АА78*1*B")
        #expect(ParkingCity.kazan.paySMS(zone: "439", plate: "А000АА116", hours: 4) == "Р16*439*А000АА116*4")

        let carID = UUID()
        let start = Date(timeIntervalSince1970: 1_773_000_000)
        let session = ParkingSession(carID: carID, startedAt: start, city: .moscow, zone: "1004",
                                     plate: "А123АА777", spotNote: "P2", plannedMinutes: 120, hourlyRateMinor: 45_000)
        let cost = session.estimatedCostMinor(at: start.addingTimeInterval(3600))
        #expect(cost == 45_000)
        let entry = session.makeExpenseEntry(amountMinor: cost, at: start.addingTimeInterval(3600))
        #expect(entry.category == "parking")
        #expect(entry.kopecks == 45_000)
    }

    @Test func splitsTripExpensesMinimally() {
        let split = TripSplit(items: [
            .init(title: "Бензин", paidBy: "Глеб", amountMinor: 600_000, participants: ["Глеб", "Анна", "Иван"]),
            .init(title: "М11", paidBy: "Анна", amountMinor: 300_000, participants: ["Глеб", "Анна", "Иван"])
        ])
        #expect(split.totalMinor == 900_000)
        #expect(split.balances["Глеб"] == 300_000)
        #expect(split.balances["Анна"] == 0)
        #expect(split.balances["Иван"] == -300_000)
        #expect(split.transfers == [.init(from: "Иван", to: "Глеб", amountMinor: 300_000)])
    }

    @Test func calculatesRussianTransportTaxAndOilHoursAndRepairVsSell() {
        let moscow249 = TransportTaxResult.calculate(horsepower: 249, region: .moscow)
        #expect(moscow249.ratePerHP == 75)
        #expect(moscow249.annualRubles == 18_675)

        let halfYear = TransportTaxResult.calculate(horsepower: 200, region: .spb, monthsOwned: 6)
        #expect(halfYear.annualRubles == 10_000)
        #expect(halfYear.proratedRubles == 5_000)

        let oil = OilEngineHours.estimate(kmSinceOil: 7500, averageSpeedKMH: 25)
        #expect(oil.estimatedHours == 300)
        #expect(oil.overdue == true)

        let rvs = RepairVsSell.compare(currentMarketValue: 3_000_000, upcomingRepairCost: 250_000,
                                       currentAnnualUpkeep: 200_000, replacementPrice: 5_000_000,
                                       replacementAnnualUpkeep: 150_000)
        #expect(rvs.favorKeeping == true)
        #expect(rvs.keepTwoYearCost == 650_000)
        #expect(rvs.replaceTwoYearCost == 2_300_000)
    }

    @Test func evaluatesVehicleHealthScoreWithDeductionsAndPreviews() {
        let car = Car(name: "BMW G30", initialKM: 50_000)
        let oldOil = Entry(carID: car.id, date: Date(timeIntervalSince1970: 1_700_000_000),
                           kind: .service, category: "Масло ДВС", kopecks: 120_000, odometer: 30_000, dueKM: 38_000)
        let overdueOil = Entry(carID: car.id, date: Date(timeIntervalSince1970: 1_750_000_000),
                               kind: .service, category: "Масло ДВС", kopecks: 150_000, odometer: 40_000, dueKM: 49_000)
        let health = VehicleHealthScore.evaluate(car: car, entries: [oldOil, overdueOil],
                                                 openIssues: [("Течь патрубка", .medium)])
        #expect(health.score == 65) // 100 - 20 (latest overdue only) - 15 (medium)
        #expect(health.factors.count == 2)
        #expect(health.factors[0].scoreIfResolved == 85)
    }

    @Test func decodesBMWVINAndParsesRussianSTSText() throws {
        let info = try #require(VINInfo.decode("WBAJC51000B000001"))
        #expect(info.manufacturer == "BMW AG")
        #expect(info.country == "Германия")
        #expect(info.bmwHint?.chassis.contains("G30") == true)

        let sts = STSParsedData.parse(ocrText: """
        СВИДЕТЕЛЬСТВО О РЕГИСТРАЦИИ ТС
        99 12 345678
        А777АА777
        VIN WBAJC51000B000001
        Год выпуска 2021
        Мощность двигателя 249 л.с.
        Цвет: Черный сапфир
        """)
        #expect(sts.vin == "WBAJC51000B000001")
        #expect(sts.plate == "А777АА777")
        #expect(sts.year == 2021)
        #expect(sts.horsepower == 249)
        #expect(sts.stsNumber == "9912345678")
        #expect(sts.color == "Черный сапфир")
    }

    @Test func validatesCustomProServerOriginAndOriginBoundScope() throws {
        let custom = try ProAPI.validatedOrigin("https://garage.example.com/")
        #expect(custom.absoluteString == "https://garage.example.com")
        let local = try ProAPI.validatedOrigin("http://localhost:8080")
        #expect(local.absoluteString == "http://localhost:8080")
        #expect(throws: Error.self) {
            _ = try ProAPI.validatedOrigin("http://insecure.example.com")
        }

        let carA = Car(name: "Car A")
        let carB = Car(name: "Car B")
        let scopeA = ProScope(localCar: carA.id, account: 1, remoteCar: 42, origin: "https://drivein.dadg.ru")
        let scopeB = ProScope(localCar: carB.id, account: 1, remoteCar: 42, origin: "https://garage.example.com")
        #expect(scopeA != scopeB)
        var data = GarageData(cars: [carA, carB], entries: [])
        try data.bind(ProJournal(scope: scopeA))
        try data.bind(ProJournal(scope: scopeB))
        try data.validate()
    }
}
