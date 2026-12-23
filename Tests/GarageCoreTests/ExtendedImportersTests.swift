import Foundation
import Testing
@testable import GarageCore

@Suite("Extended Importers & Owner Journal Transfer")
struct ExtendedImportersTests {
    @Test func importsFuelioMultiSectionCSVWithImperialUnits() throws {
        let fuelio = """
        "## Vehicle"
        "Name","Description"
        "BMW 330i","Sedan"
        "## Log"
        "Data","Odo (mi)","Fuel (US gallons)","Full","Price (optional)","l/100km (optional)","latitude (optional)","longitude (optional)","City (optional)","Notes (optional)","Missed"
        "2026-03-10","10000","10.0","1","45.50","","","","","Shell 93","0"
        "## CostCategories"
        "CostTypeID","Name"
        "1","Maintenance"
        "2","Car Wash"
        "## Costs"
        "CostTitle","Date","Odo","CostTypeID","Notes","Cost"
        "Oil change","2026-03-12","10100","1","5W-30","120.00"
        "Hand wash","2026-03-15","10200","2","","25.00"
        """
        let carID = UUID()
        let result = try FuelioImporter.importFile(
            Data(fuelio.utf8),
            carID: carID,
            existing: [],
            options: .init(dateOrder: .ymd, distanceUnit: .miles, volumeUnit: .usGallons, currency: .usd)
        )
        #expect(result.rows.count == 3)
        #expect(result.rows[0].kind == .fuel)
        #expect(result.rows[0].kopecks == 4550)
        #expect(result.rows[0].odometer == 16093)
        #expect(result.rows[0].milliliters == 37854)
        #expect(result.rows[1].kind == .service)
        #expect(result.rows[1].category == "service")
        #expect(result.rows[2].category == "wash")
    }

    @Test func importsLubeLoggerFuelAndServiceCSVs() throws {
        let fuelCSV = """
        Date,Odometer,FuelConsumed,Cost,IsFillToFull,MissedFuelUp,Notes
        2026-04-01,55000,45.2,3200.50,True,False,95-й бензин
        """
        let carID = UUID()
        let fuel = try LubeLoggerImporter.importFile(Data(fuelCSV.utf8), type: .fuel, carID: carID, existing: [])
        #expect(fuel.rows.count == 1)
        #expect(fuel.rows[0].kopecks == 320050)
        #expect(fuel.rows[0].milliliters == 45200)
        #expect(fuel.rows[0].fullTank == true)

        let serviceCSV = """
        Date,Odometer,Description,Notes,Cost
        2026-04-05,55300,Brake pads,Brembo front,14500
        """
        let svc = try LubeLoggerImporter.importFile(Data(serviceCSV.utf8), type: .service, carID: carID, existing: [])
        #expect(svc.rows.count == 1)
        #expect(svc.rows[0].kind == .service)
        #expect(svc.rows[0].kopecks == 1450000)
        #expect(svc.rows[0].note.contains("Brake pads"))
    }

    @Test func importsBankStatementAndFiltersAutoMCCAndSkipsRefunds() throws {
        let statement = """
        Дата операции;Сумма операции;Описание;Категория;MCC;Статус
        10.04.2026;-3500,00;АЗС ЛУКОЙЛ;Топливо;5541;OK
        10.04.2026;3500,00;АЗС ЛУКОЙЛ ВОЗВРАТ;Топливо;5541;OK
        11.04.2026;-850,00;Пятёрочка;Супермаркеты;5411;OK
        12.04.2026;-400,00;МОСПАРКИНГ;Транспорт;7523;OK
        """
        let carID = UUID()
        let result = try BankStatementImporter.importFile(Data(statement.utf8), carID: carID, existing: [], onlyAutoRelated: true)
        #expect(result.rows.count == 2)
        #expect(result.rows[0].category == "fuel")
        #expect(result.rows[0].kopecks == 350000)
        #expect(result.rows[1].category == "parking")
        #expect(result.rows[1].kopecks == 40000)
        #expect(result.warnings.contains { $0.contains("возвратов: 1") })
    }

    @Test func ownerJournalRoundTripsAndDetectsTampering() throws {
        let car = Car(name: "BMW G30", initialKM: 40000, currency: .eur)
        let entry = Entry(carID: car.id, date: Date(timeIntervalSince1970: 1_773_000_000),
                          kind: .fuel, category: "fuel", kopecks: 7500, odometer: 41200, milliliters: 48000,
                          note: "Shell V-Power", fullTank: true)
        let exported = try OwnerJournalTransfer.export(car: car, entries: [entry])

        let previewEmpty = try OwnerJournalTransfer.preview(exported, car: car, existing: [])
        #expect(previewEmpty.newEntries.count == 1)
        #expect(previewEmpty.exactDuplicates == 0)

        let previewDup = try OwnerJournalTransfer.preview(exported, car: car, existing: [entry])
        #expect(previewDup.newEntries.isEmpty)
        #expect(previewDup.exactDuplicates == 1)

        // Tamper payload -> checksum mismatch
        var tampered = String(decoding: exported, as: UTF8.self)
        tampered = tampered.replacingOccurrences(of: "Shell V-Power", with: "Shell Tampered")
        #expect(throws: Error.self) {
            _ = try OwnerJournalTransfer.preview(Data(tampered.utf8), car: car, existing: [])
        }

        // Verify exported JSON matches Check-in web format ("checkin-owner-expenses")
        let exportedText = String(decoding: exported, as: UTF8.self)
        #expect(exportedText.contains("\"format\":\"checkin-owner-expenses\""))
        #expect(exportedText.contains("\"amountKopecks\":7500"))
    }
}
