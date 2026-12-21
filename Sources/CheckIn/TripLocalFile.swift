import Foundation

struct TripLocalFile<Value: Codable> {
    let name: String
    var backgroundDelivery = false

    private var url: URL {
        URL.applicationSupportDirectory.appending(path: "tech.dadg.CheckIn").appending(path: "Trips").appending(path: name)
    }

    func read() throws -> Value? {
        do { return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    func write(_ value: Value) throws {
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        let data = try JSONEncoder().encode(value)
        #if os(iOS) || os(watchOS)
        let protection: Data.WritingOptions = backgroundDelivery
            ? .completeFileProtectionUntilFirstUserAuthentication : .completeFileProtection
        try data.write(to: url, options: [.atomic, protection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}
