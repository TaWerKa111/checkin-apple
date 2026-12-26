import Foundation
import Testing
@testable import GarageCore

struct ProAPITests {
    @Test func isolatedCookieUsesExistingAPIAndDecodesJournalFixtures() async throws {
        let api = try makeAPI()
        let account = try await api.account()
        #expect(account.user?.id == 7)
        #expect(account.access?.pro == true)
        let cars = try await api.cars()
        #expect(cars.count == 1)
        #expect(cars.first?.accessRole == "editor")
        let created = try await api.addCar(name: "New car")
        #expect(created.owner && created.id == 20)
        let records = try await api.records(car: 19)
        #expect(Set(records.map(\.key)) == ["expenses/31", "service-logs/32", "odometer/34", "odometer/35"])
        #expect(records.first { $0.key == "expenses/31" }?.record.ml == 42_500)
        let family = try await api.family()
        #expect(family.remaining == 2)
        #expect(family.members.first?.carId == 19)
        try await api.redeem("fam_fixture")
    }

    @Test func refundsReduceSpending() async throws {
        let api = try makeAPI()
        let records = try await api.records(car: 21)
        let car = Car(name: "Test")
        let entries = records.compactMap { $0.record.entry(localCar: car.id, id: UUID()) }
        #expect(entries.map(\.kopecks) == [10000, -4000])
        #expect(entries.reduce(0) { $0 + $1.kopecks } == 6000)
    }

    @Test func signedOutClientCannotReuseTheSession() async throws {
        let api = try makeAPI()
        try await api.logout()
        await #expect(throws: ProAPI.Failure.self) { try await api.account() }
    }

    @Test func cancelledSessionCannotStartAnotherRequest() async throws {
        let api = try makeAPI()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await api.account()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func everyRetryUsesTheSameRecordIdempotencyKey() async throws {
        let api = try makeAPI()
        let id = try #require(UUID(uuidString: "C4129D20-EC33-44B0-B489-B97832FF73AD"))
        let record = ProRecord(route: .expense, day: "2026-12-04", category: "fuel", title: "fuel",
                               amount: 410000, ml: 42500)
        let upload = ProUpload(localID: id, record: record)
        let first = try await api.create(car: 19, upload: upload)
        let retry = try await api.create(car: 19, upload: upload)
        #expect(first == retry && first.id == 31)
    }

    private func makeAPI() throws -> ProAPI {
        let cookie = try #require(HTTPCookie(properties: [
            .name: ProAPI.cookieName, .value: "fixture-session", .domain: "drivein.dadg.ru",
            .path: "/", .secure: "TRUE"
        ]))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        return try ProAPI(cookie: cookie, configuration: configuration)
    }
}

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "drivein.dadg.ru", url.scheme == "https",
              request.value(forHTTPHeaderField: "Cookie") == "__Host-checkin_session=fixture-session" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let expense = #"""
            {"id":31,"date":"2026-12-04","category":"fuel","amountKopecks":410000,"odometerKm":null,
             "liters":42.5,"isFullTank":true,"missedPrevious":false,"comment":"","attachmentCount":1,"updatedAt":"v1"}
            """#
        let json: String
        var status = 200
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/v1/me"):
            json = #"{"user":{"id":7,"displayName":"Fixture"},"access":{"tier":"club","role":"club_member"}}"#
        case ("GET", "/api/v1/cars"):
            json = #"{"cars":[{"id":19,"name":"Fixture car","accessRole":"editor","writesAllowed":true,"archivedAt":null}]}"#
        case ("GET", "/api/v1/cars/21/history"):
            json = #"""
                {"year":"2026","availableYears":["2026"],"serviceLogs":[],"readings":[],"expenses":[
                {"id":1,"date":"2026-12-04","category":"wash","amountKopecks":10000,"isFullTank":false,
                 "missedPrevious":false,"comment":"","attachmentCount":0,"updatedAt":"v1"},
                {"id":2,"date":"2026-12-05","category":"wash","amountKopecks":4000,"isRefund":true,"isFullTank":false,
                 "missedPrevious":false,"comment":"","attachmentCount":0,"updatedAt":"v1"}]}
                """#
        case ("POST", "/api/v1/cars"):
            json = #"{"car":{"id":20,"name":"New car","accessRole":"owner","writesAllowed":true}}"#
        case ("GET", "/api/v1/cars/19/history") where url.query == "year=2018":
            json = #"""
                {"year":"2018","availableYears":["2026","2018"],"expenses":[],"serviceLogs":[],
                 "readings":[{"id":35,"odometerKm":500,"recordedDate":"2018-12-06","source":"manual","createdAt":"v1"}]}
                """#
        case ("GET", "/api/v1/cars/19/history") where url.query == nil:
            json = #"""
                {"year":"2026","availableYears":["2026","2018"],"expenses":[\#(expense)],
                 "serviceLogs":[{"id":32,"kind":"service","title":"Oil change","doneDate":"2026-12-04",
                 "odometerKm":1000,"amountKopecks":null,"comment":"","expenseId":null,"attachmentCount":0,"updatedAt":"v1"}],
                 "readings":[{"id":33,"odometerKm":1000,"recordedDate":"2026-12-04","source":"service","createdAt":"v1"},
                 {"id":34,"odometerKm":1200,"recordedDate":"2026-12-06","source":"manual","createdAt":"v1"}]}
                """#
        case ("POST", "/api/v1/cars/19/expenses") where request.value(forHTTPHeaderField: "Idempotency-Key") ==
            "apple-v1-c4129d20-ec33-44b0-b489-b97832ff73ad":
            json = expense
        case ("GET", "/api/v1/family"):
            json = #"{"remaining":2,"members":[{"carId":19,"userId":23,"displayName":"Editor"}],"invites":[]}"#
        case ("POST", "/api/v1/family/redeem"), ("POST", "/api/v1/auth/logout"):
            json = ""
            status = 204
        default:
            json = ""
            status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
