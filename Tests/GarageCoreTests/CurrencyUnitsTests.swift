import Foundation
import Testing
@testable import GarageCore

@Suite("Currency & Regional Units")
struct CurrencyUnitsTests {
    @Test func supportsAll19CurrenciesAndFXRounding() {
        #expect(LedgerCurrency.allCases.count == 19)
        #expect(LedgerCurrency.jpy.minorDigits == 0)
        #expect(LedgerCurrency.usd.minorDigits == 2)
        let fx = EntryFX(originalCurrency: .eur, originalMinor: 2500, rate: 1.10)
        #expect(fx.convertedMinor(to: .usd) == 2750)
        let jpyFX = EntryFX(originalCurrency: .jpy, originalMinor: 100_000, rate: 0.0067)
        #expect(jpyFX.convertedMinor(to: .usd) == 670)
    }

    @Test func rejectsRUBColumnWhenCarLedgerIsForeignCurrency() {
        let rubCSV = """
        date,category,amount_rub,comment
        2026-03-08,fuel,3500,Wrong currency
        """
        #expect(throws: Error.self) {
            _ = try ExpenseCSV(file: Data(rubCSV.utf8), carID: UUID(), existing: [], currency: .usd)
        }
    }

    @Test func convertsMetricAndImperialUnitsAccurately() {
        #expect(abs(DistanceUnit.miles.toKM(100) - 160.9344) < 0.001)
        #expect(abs(VolumeUnit.usGallons.toLiters(10) - 37.8541) < 0.001)
        #expect(abs(VolumeUnit.imperialGallons.toLiters(10) - 45.4609) < 0.001)

        let mpgUS = EconomyUnit.mpgUS.convert(litersPer100KM: 10.0) ?? 0
        #expect(abs(mpgUS - 23.521458) < 0.01)
        let mpgUK = EconomyUnit.mpgUK.convert(litersPer100KM: 10.0) ?? 0
        #expect(abs(mpgUK - 28.248) < 0.01)
        let kmPerL = EconomyUnit.kmPerL.convert(litersPer100KM: 8.0) ?? 0
        #expect(abs(kmPerL - 12.5) < 0.001)
    }

    @Test func expenseCSVImportsForeignCurrencyAndFXColumns() throws {
        let csv = """
        date,category,amount_usd,original_currency,original_amount,exchange_rate,liters,odometer_km,is_full_tank,comment
        2026-03-08,fuel,27.50,EUR,25.00,1.10,40.5,52000,true,Autobahn fill
        """
        let carID = UUID()
        let parsed = try ExpenseCSV(file: Data(csv.utf8), carID: carID, existing: [], currency: .usd)
        #expect(parsed.rows.count == 1)
        #expect(parsed.rows[0].kopecks == 2750)
        #expect(parsed.rows[0].fx == EntryFX(originalCurrency: .eur, originalMinor: 2500, rate: 1.10))
        #expect(parsed.rows[0].milliliters == 40_500)
        #expect(parsed.rows[0].fullTank == true)
    }
}
