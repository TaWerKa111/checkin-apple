import Foundation
import GarageCore
import Testing

@Test func spotlightOnlyProjectsApprovedFieldsAndKinds() {
    var car = Car(name: "private name")
    var passport = VehiclePassport()
    passport.specifications.vin = "WBAJA51000B123456"
    var document = PassportRecord(kind: .document, title: "Страховка")
    document.value = "private number"
    document.notes = "private text"
    passport.records = [document, PassportRecord(kind: .owner, title: "private owner")]
    car.passport = passport
    let entry = Entry(carID: car.id, category: "Парковка", note: "private note", receipt: Data([1]))
    let items = GarageSearch.items(GarageData(cars: [car], entries: [entry]))
    #expect(items.map(\.title) == ["Расход · Парковка", "Документ · Страховка"])
    #expect(items.map(\.id) == [GarageSearch.entryID(entry), GarageSearch.documentID(car: car, record: document)])
    #expect(!String(describing: items).contains("private"))
    #expect(GarageSearch.items(GarageData()).isEmpty)
}
