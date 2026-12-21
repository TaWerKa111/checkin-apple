import Foundation
import GarageCore
import Testing

struct EntryDraftTests {
    @Test func formatsAndRoundTripsFuelEntry() throws {
        var entry = Entry(carID: UUID(), kind: .fuel, category: "Fuel", kopecks: 287_840,
                          odometer: 84_312, milliliters: 40_000, note: "Чек", fullTank: true,
                          missedFill: true, receipt: Data([1, 2, 3]))
        entry.fuelGrade = "АИ-95"
        let draft = EntryDraft(entry: entry)
        #expect(draft.amount == "2 878,40")
        #expect(draft.volume == "40,00")
        #expect(draft.mileage == "84 312")
        #expect(draft.pricePerLitre == "71,96 ₽")
        #expect(try draft.committed(defaultCategory: "Fuel") == entry)

        entry.milliliters = 40_005
        let precise = EntryDraft(entry: entry)
        #expect(precise.volume == "40,005")
        #expect(try precise.committed(defaultCategory: "Fuel") == entry)
    }

    @Test func parsesGroupedEditsAndRejectsMalformedValues() throws {
        var draft = EntryDraft(entry: Entry(carID: UUID(), kind: .fuel))
        #expect(throws: GarageError.self) { try draft.committed(defaultCategory: "Fuel") }
        draft.amount = "-2\u{00a0}878.4"
        draft.volume = "40,125"
        draft.mileage = "84\u{202f}312"
        let saved = try draft.committed(defaultCategory: "Fuel")
        #expect(saved.kopecks == -287_840)
        #expect(saved.milliliters == 40_125)
        #expect(saved.odometer == 84_312)
        draft.volume = "4 0,00"
        #expect(draft.pricePerLitre == nil)
        #expect(throws: GarageError.self) { try draft.committed(defaultCategory: "Fuel") }
        draft.volume = "40,00"
        draft.amount = "1,001"
        #expect(throws: GarageError.self) { try draft.committed(defaultCategory: "Fuel") }
        draft.amount = "0"
        draft.mileage = ""
        #expect(try draft.committed(defaultCategory: "Fuel").kopecks == 0)
    }

    @Test func changesNumberGroupingWithoutRepairingInvalidInput() {
        #expect(EntryDraft.numericFieldText("84 312", digits: 0, grouped: false) == "84312")
        #expect(EntryDraft.numericFieldText("8431", digits: 0, grouped: true) == "8 431")
        #expect(EntryDraft.numericFieldText("-2\u{202f}878.40", digits: 2, grouped: false) == "-2878.40")
        #expect(EntryDraft.numericFieldText("-2878.40", digits: 2, grouped: true) == "-2 878.40")
        #expect(EntryDraft.numericFieldText("4 0,00", digits: 3, grouped: false) == "4 0,00")
        #expect(EntryDraft.numericFieldText("8431,2", digits: 0, grouped: true) == "8431,2")
        #expect(EntryDraft.numericFieldText("", digits: 2, grouped: false) == "")
    }

    @Test func appliesKindSpecificFieldsAndServicePrefill() throws {
        var fuel = Entry(carID: UUID(), kind: .fuel, category: "Fuel", milliliters: 13_000,
                         fullTank: true, missedFill: true)
        fuel.fuelGrade = "ДТ"
        var draft = EntryDraft(entry: fuel, service: "  Масло ")
        draft.entry.kind = .service
        draft.nextService = "90 000"
        let service = try draft.committed(defaultCategory: "Service")
        #expect(service.category == "Масло")
        #expect(service.kopecks == 0)
        #expect(service.dueKM == 90_000)
        #expect(service.milliliters == nil)
        #expect(service.fuelGrade == nil)
        #expect(!service.fullTank && !service.missedFill)

        draft.entry.kind = .mileage
        draft.entry.category = ""
        #expect(throws: GarageError.self) { try draft.committed(defaultCategory: "Mileage") }
        draft.mileage = "85 001"
        let mileage = try draft.committed(defaultCategory: "Mileage")
        #expect(mileage.category == "Mileage")
        #expect(mileage.odometer == 85_001)
        #expect(mileage.dueKM == nil)

        draft.entry.kind = .expense
        draft.amount = "950"
        #expect(try draft.committed(defaultCategory: "Expense").kopecks == 95_000)
    }
}
