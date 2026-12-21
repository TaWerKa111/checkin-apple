import Foundation
import Testing
@testable import GarageCore

@MainActor
struct ConflictTests {
    @Test(arguments: [true, false])
    func concurrentDeleteNeedsExplicitDecision(useRemote: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let car = Car(name: "Local")
        let row = Entry(carID: car.id, category: "Parking", kopecks: 5000)
        let key = "entry:" + row.id.uuidString
        do {
            let store = try await GarageStore(directory: folder, cloud: false)
            try store.save(GarageData(cars: [car], entries: [row]))
            try store.transaction {
                try store.acceptIncoming(key: key, payload: nil, position: 0, revision: "deleted", fields: Data())
            }
        }
        let store = try await GarageStore(directory: folder, cloud: false)
        #expect(try store.load().entries == [row])
        let conflict = try #require(try store.conflicts().first)
        #expect(conflict.remote == nil)
        try store.resolve(conflict, useRemote: useRemote)
        #expect(try store.conflicts().isEmpty)
        #expect(try store.load().entries == (useRemote ? [] : [row]))
        #expect(try store.row(for: key)?.dirty == !useRemote)
    }
}
