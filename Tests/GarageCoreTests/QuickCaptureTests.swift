import Foundation
import Testing
@testable import GarageCore

struct QuickCaptureTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 10_800)!
        return calendar
    }

    @Test func naturalRussianText() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10)))
        let fields = QuickCaptureParser.text("Вчера заправился на 3 500, 95-й, пробег 124 500", now: now, calendar: calendar)
        #expect(fields.kind == .fuel)
        #expect(fields.kopecks == 350_000)
        #expect(fields.fuelGrade == "АИ-95")
        #expect(fields.odometer == 124_500)
        #expect(fields.date == calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10)))
        #expect(fields.milliliters == nil)
    }

    @Test func receiptFieldsUseTotalBeforePaymentAndTax() throws {
        let fields = QuickCaptureParser.receipt("""
        АЗС № 66
        09.12.2026 21:08
        АИ-95
        Количество, л 47,125
        Цена за литр: 61,20
        ИТОГО 2 884,05
        НДС 480,68
        НАЛИЧНЫМИ 3 000,00
        """, calendar: calendar)
        #expect(fields.date == calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 21, minute: 8)))
        #expect(fields.kind == .fuel)
        #expect(fields.milliliters == 47_125)
        #expect(fields.fuelGrade == "АИ-95")
        #expect(fields.kopecks == 288_405)
        #expect(fields.pricePerLitreKopecks == 6_120)
        #expect(fields.odometer == nil)
    }

    @Test func receiptArithmeticRowAndMissingVolume() throws {
        let fields = QuickCaptureParser.receipt("ДТ\n40,000 × 62,50\nК ОПЛАТЕ\n2500,00")
        #expect(fields.milliliters == 40_000)
        #expect(fields.pricePerLitreKopecks == 6_250)
        #expect(fields.kopecks == 250_000)
        let partial = QuickCaptureParser.receipt("ДТ\nЦена: 62,50\nИТОГ 2500,00")
        var draft = EntryDraft(entry: Entry(carID: UUID(), odometer: 101))
        draft.applyCapture(partial)
        let entry = try draft.committed(defaultCategory: "Fuel")
        #expect(entry.milliliters == 40_000)
        #expect(entry.odometer == 101)
        #expect(entry.kopecks == 250_000)
    }

    @Test func ambiguousReceiptFieldsRemainEmpty() {
        let fields = QuickCaptureParser.receipt("31.02.2026\nФН 9283002123\nНДС 170,25\nСДАЧА 350")
        #expect(fields.isEmpty)
    }

    @Test func mileageAndFuelVolumeDoNotBecomeAmounts() {
        let mileage = QuickCaptureParser.text("Пробег 124 500 км")
        #expect(mileage.kind == .mileage)
        #expect(mileage.odometer == 124_500)
        #expect(mileage.kopecks == nil)
        let fuel = QuickCaptureParser.text("заправился на 42 литра")
        #expect(fuel.milliliters == 42_000)
        #expect(fuel.kopecks == nil)
    }

    @Test func repeatUsesLatestFillForThisCarAndFreshTripFields() throws {
        let car = UUID()
        let now = Date()
        var last = Entry(carID: car, date: now.addingTimeInterval(-120), kind: .fuel, category: "Fuel",
                         kopecks: 350_000, odometer: 123, milliliters: 55_125, note: "Old",
                         fullTank: true, missedFill: true, dueKM: 142, receipt: Data([1]))
        last.fuelGrade = "АИ-95"
        let old = Entry(carID: car, date: now.addingTimeInterval(-200), kind: .fuel)
        let other = Entry(carID: UUID(), date: now, kind: .fuel)
        let service = Entry(carID: car, date: now, kind: .service)
        let original = Entry(carID: car, odometer: 125, receipt: Data([2]))
        var draft = EntryDraft(entry: original)
        draft.repeatFill(try #require(EntryDraft.lastFill(for: car, in: [old, other, service, last])), now: now)
        let repeated = try draft.committed(defaultCategory: "Fuel")
        #expect(repeated.id == original.id)
        #expect(repeated.date == now)
        #expect(repeated.milliliters == 55_125)
        #expect(repeated.kopecks == 350_000)
        #expect(repeated.fuelGrade == "АИ-95")
        #expect(repeated.fullTank)
        #expect(!repeated.missedFill)
        #expect(repeated.odometer == nil)
        #expect(repeated.receipt == nil)
        #expect(repeated.note.isEmpty)
        #expect(repeated.dueKM == nil)
    }
}
