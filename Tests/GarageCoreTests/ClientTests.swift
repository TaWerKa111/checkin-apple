import Foundation
import Testing
import GarageCore

struct ClientTests {
    @Test func russianSampleAndRepeatedImport() throws {
        let id = UUID()
        let source = "﻿Дата;Категория;Сумма_руб;Литры;Пробег_км;Комментарий;Полный_бак;Пропуск_заправки\r\n03.03.2026;Парковка;250,50;;;Парковка у вокзала;;\r\n08.03.2026;Топливо;2840;40,25;84720;АИ-95;да;нет\r\n15.03.2026;Мойка;750;;;Мойка кузова;;\r\n"
        let csv = Data(source.utf8)
        let first = try ExpenseCSV(file: csv, carID: id, existing: [])
        #expect(first.rows.count == 3)
        #expect(first.rows.first?.kopecks == 25050)
        let fuel = try #require(first.rows.first { $0.kind == .fuel })
        #expect(fuel.fullTank && !fuel.missedFill)
        #expect(fuel.milliliters == 40250)
        #expect(fuel.odometer == 84720)
        let repeated = try ExpenseCSV(file: csv, carID: id, existing: first.rows)
        #expect(repeated.rows.isEmpty && repeated.skipped == 3)
    }

    @Test func preservesMultiplicityAndComments() throws {
        let id = UUID()
        let header = "date,category,amount_rub,comment,checkin_comment_v1\n"
        let line = "2026-05,parking,23.15,\"text: =hi,\"\"gate\"\"\nlevel 1\",escaped\n"
        let file = Data((header + line + line).utf8)
        let first = try ExpenseCSV(file: file, carID: id, existing: [])
        #expect(first.rows.count == 2)
        #expect(first.rows.first?.note == "=hi,\"gate\"\nlevel 1")
        let partial = try ExpenseCSV(file: file, carID: id, existing: Array(first.rows.prefix(1)))
        #expect(partial.rows.count == 1 && partial.skipped == 1)
        #expect(throws: GarageError.self) {
            try ExpenseCSV(file: Data((header + line + "not,valid").utf8), carID: id, existing: [])
        }
    }

    @Test func analyticsRespectCarAndFillBoundaries() throws {
        let car = Car(name: "BMW")
        let other = Car(name: "Other")
        func fuel(_ km: Int, _ liters: Int, full: Bool = true, missed: Bool = false) -> Entry {
            Entry(carID: car.id, date: Date(timeIntervalSince1970: Double(km)), kind: .fuel,
                  category: "Fuel", kopecks: 10000, odometer: km, milliliters: liters * 1000,
                  fullTank: full, missedFill: missed)
        }
        let rows = [fuel(100, 40), fuel(200, 10, full: false), fuel(500, 22),
                    fuel(600, 31, missed: true), Entry(carID: other.id, kopecks: 999999, odometer: 5000)]
        let report = Report(car: car, entries: rows.reversed())
        #expect(report.total == 40000)
        #expect(report.litersPer100KM == 8)
        #expect(report.costPerKM == 0.8)
        #expect(report.currentKM == 600)
        #expect(Report(car: car, entries: [fuel(100, 50)]).litersPer100KM == nil)
    }

    @Test func backupRestoresAndRejectsOtherKeys() throws {
        var car = Car(name: "Local")
        car.photo = Data([7,9,4])
        let entry = Entry(carID: car.id, category: "Parking", kopecks: 700, receipt: Data([1,2,3]))
        let data = GarageData(cars: [car], entries: [entry])
        let first = try Backup.create(data)
        let second = try Backup.create(data)
        #expect(try Backup.open(first.data, key: first.key) == data)
        #expect(throws: (any Error).self) { try Backup.open(first.data, key: second.key) }
        #expect(throws: (any Error).self) { try Backup.open(first.data.dropLast(), key: first.key) }
    }

    @Test func moneyUsesFixedPrecision() {
        #expect(scaled(" 12,05", digits: 2) == 1205)
        #expect(scaled("-0.50", digits: 2) == -50)
        #expect(scaled("1.001", digits: 2) == nil)
        #expect(scaled("12 rubles", digits: 2) == nil)
    }
}
