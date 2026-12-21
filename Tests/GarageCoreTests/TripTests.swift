import Foundation
import Testing
@testable import GarageCore

@Test func tripCostsUseOnlyThisCarAndActiveDates() {
    let carID = UUID()
    let start = Date(timeIntervalSince1970: 1_000)
    let end = start.addingTimeInterval(60)
    var trip = TripState()
    trip.started[carID] = start
    let entries = [
        Entry(carID: carID, date: start, kind: .fuel, kopecks: 4_000),
        Entry(carID: carID, date: end, kind: .expense, kopecks: -101),
        Entry(carID: carID, date: end, kind: .mileage, kopecks: 999),
        Entry(carID: UUID(), date: end, kind: .fuel, kopecks: 300),
        Entry(carID: carID, date: start.addingTimeInterval(-1), kopecks: 200),
        Entry(carID: carID, date: end.addingTimeInterval(1), kopecks: 100)
    ]
    #expect(trip.costs(carID: carID, entries: entries, through: end) == Decimal(3899) / 100)
    trip.started[carID] = nil
    #expect(trip.costs(carID: carID, entries: entries, through: end) == 0)
}

@Test func tripVisitsUseOnlyExistingFuelAndServiceEntriesOfTheCar() throws {
    let carID = UUID()
    let visit = Entry(carID: carID, kind: .service)
    let other = Entry(carID: UUID(), kind: .fuel)
    let expense = Entry(carID: carID, kind: .expense)
    var trip = TripState()
    let place = try #require(TripPlace(name: "Сервис", latitude: 55.75, longitude: 37.61))
    for entry in [visit, other, expense] { trip.places[entry.id] = place }
    #expect(trip.visits(carID: carID, entries: [visit, other, expense]) == [visit])
    #expect(trip.visits(carID: carID, entries: [other, expense]).isEmpty)
    #expect(TripPlace(name: "Ошибка", latitude: .infinity, longitude: 0) == nil)
}

@Test func tripWatchDraftValidatesNumericsAndKeepsIdentityOnApproval() throws {
    let draft = try #require(TripWatchDraft(kind: .fuel, odometer: "350", amount: "42,30", liters: "1.005"))
    let carID = UUID()
    let entry = try draft.entry(carID: carID)
    #expect(entry.id == draft.id)
    #expect(entry.carID == carID)
    #expect(entry.kind == .fuel)
    #expect(entry.kopecks == 4230)
    #expect(entry.milliliters == 1005)
    #expect(entry.odometer == 350)
    #expect(TripWatchDraft(kind: .mileage, odometer: "") == nil)
    #expect(TripWatchDraft(kind: .fuel, odometer: "", amount: "5", liters: "1.2345") == nil)
    #expect(TripWatchDraft(kind: .fuel, odometer: "x", amount: "5", liters: "1") == nil)
}

@Test func tripWatchQueueDeduplicatesBeforeAndAfterResolutionAndRestart() throws {
    let draft = try #require(TripWatchDraft(kind: .mileage, odometer: "25"))
    var queue = TripWatchQueue()
    #expect(!queue.canAcknowledge(draft))
    queue.receive(draft)
    queue.receive(draft)
    #expect(queue.pending == [draft])
    #expect(queue.canAcknowledge(draft))
    queue.resolve(draft.id)
    let bytes = try JSONEncoder().encode(queue)
    var reloaded = try JSONDecoder().decode(TripWatchQueue.self, from: bytes)
    reloaded.receive(draft)
    #expect(reloaded.pending.isEmpty)
    #expect(reloaded.canAcknowledge(draft))
}
