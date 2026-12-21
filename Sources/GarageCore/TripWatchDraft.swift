import Foundation

public struct TripWatchDraft: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case fuel, mileage }

    public static let transferKey = "checkin.watch-draft.v1"
    public static let acknowledgementKey = "checkin.watch-draft-ack.v1"
    public let id: UUID
    public let date: Date
    public let kind: Kind
    public let odometer: Int?
    public let kopecks: Int64?
    public let milliliters: Int?

    public init?(kind: Kind, odometer: String, amount: String = "", liters: String = "", date: Date = .now) {
        id = UUID()
        self.date = date
        self.kind = kind
        let mileage = odometer.trimmingCharacters(in: .whitespaces)
        self.odometer = Self.parse(mileage, scale: 0).flatMap(Int.init(exactly:))
        guard mileage.isEmpty || self.odometer != nil else { return nil }
        kopecks = kind == .fuel ? Self.parse(amount, scale: 2) : nil
        milliliters = kind == .fuel ? Self.parse(liters, scale: 3).flatMap(Int.init(exactly:)) : nil
        guard isValid else { return nil }
    }

    public var isValid: Bool {
        guard date.timeIntervalSinceReferenceDate.isFinite,
              odometer.map({ (0...9_999_999).contains($0) }) ?? true else { return false }
        switch kind {
        case .fuel:
            return kopecks.map { (0...9_000_000_000_000).contains($0) } == true
                && milliliters.map { (1...10_000_000).contains($0) } == true
        case .mileage:
            return odometer != nil && kopecks == nil && milliliters == nil
        }
    }

    private static func parse(_ input: String, scale: Int) -> Int64? {
        let parts = input.trimmingCharacters(in: .whitespaces)
            .split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard let whole = parts.first, !whole.isEmpty, parts.count <= (scale == 0 ? 1 : 2),
              parts.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= scale else { return nil }
        return Int64(String(whole) + fraction + String(repeating: "0", count: scale - fraction.count))
    }
}

public struct TripWatchQueue: Codable, Equatable, Sendable {
    public private(set) var pending: [TripWatchDraft] = []
    private var reviewed: Set<UUID> = []

    public init() {}

    public mutating func receive(_ draft: TripWatchDraft) {
        guard draft.isValid, !canAcknowledge(draft) else { return }
        pending.append(draft)
    }

    public mutating func resolve(_ id: UUID) {
        guard pending.contains(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        reviewed.insert(id)
    }

    public func canAcknowledge(_ draft: TripWatchDraft) -> Bool {
        draft.isValid && (reviewed.contains(draft.id) || pending.contains { $0.id == draft.id })
    }
}
