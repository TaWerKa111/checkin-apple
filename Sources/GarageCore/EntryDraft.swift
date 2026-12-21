import Foundation

public struct EntryDraft: Sendable, Equatable {
    public var entry: Entry
    public var amount: String
    public var volume: String
    public var mileage: String
    public var nextService: String

    public init(entry: Entry, service: String? = nil) {
        self.entry = entry
        if let service { self.entry.category = service }
        let blankAmount = entry.kopecks == 0 && entry.category.isEmpty
        amount = blankAmount ? "" : Self.format(Decimal(entry.kopecks) / 100, digits: 2)
        volume = entry.milliliters.map {
            Self.format(Decimal($0) / 1_000, digits: $0.isMultiple(of: 10) ? 2 : 3)
        } ?? ""
        mileage = entry.odometer.map { Self.format(Decimal($0), digits: 0) } ?? ""
        nextService = entry.dueKM.map { Self.format(Decimal($0), digits: 0) } ?? ""
    }

    /// Changes the grouping of valid input while preserving its sign and decimal digits.
    /// Invalid input stays visible so that changing focus never repairs it silently.
    public static func numericFieldText(_ text: String, digits: Int, grouped: Bool) -> String {
        guard parse(text, digits: digits) != nil else { return text }
        let ungrouped = text.trimmingCharacters(in: .whitespaces).filter { !grouping.contains($0) }
        guard grouped else { return ungrouped }

        let sign = ungrouped.first == "-" ? "-" : ""
        let magnitude = ungrouped.dropFirst(sign.count)
        let integer = magnitude.prefix { $0 != "," && $0 != "." }
        let fraction = magnitude.dropFirst(integer.count)
        var output = sign
        for (index, digit) in integer.enumerated() {
            if index > 0 && (integer.count - index).isMultiple(of: 3) { output.append(" ") }
            output.append(digit)
        }
        return output + fraction
    }

    public var pricePerLitre: String? {
        guard let kopecks = Self.parse(amount, digits: 2),
              let milliliters = Self.parse(volume, digits: 3), milliliters > 0 else { return nil }
        return Self.format(Decimal(kopecks) * 10 / Decimal(milliliters), digits: 2) + " ₽"
    }

    public func committed(defaultCategory: String) throws -> Entry {
        var result = entry
        let amountText = amount.trimmingCharacters(in: .whitespaces)
        guard let kopecks = entry.kind == .mileage ? 0 :
              Self.parse(amountText.isEmpty && entry.kind == .service ? "0" : amountText, digits: 2),
              (-9_000_000_000_000...9_000_000_000_000).contains(kopecks) else {
            throw GarageError("Проверьте сумму.")
        }
        result.kopecks = kopecks
        result.odometer = try Self.parseMileage(mileage, required: entry.kind == .mileage)
        result.dueKM = entry.kind == .service ? try Self.parseMileage(nextService, required: false) : nil

        if entry.kind == .fuel {
            guard let milliliters = Self.parse(volume, digits: 3), (1...10_000_000).contains(milliliters) else {
                throw GarageError("Укажите объём заправки в литрах.")
            }
            result.milliliters = Int(milliliters)
        } else {
            result.milliliters = nil
            result.fullTank = false
            result.missedFill = false
            result.fuelGrade = nil
        }

        result.category = entry.category.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.category.isEmpty { result.category = defaultCategory }
        return result
    }

    private static func parseMileage(_ text: String, required: Bool) throws -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty && !required { return nil }
        guard !trimmed.contains("."), !trimmed.contains(","),
              let value = parse(trimmed, digits: 0), (0...9_999_999).contains(value) else {
            throw GarageError("Проверьте пробег.")
        }
        return Int(value)
    }

    private static func parse(_ text: String, digits: Int) -> Int64? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
        guard let whole = parts.first, parts.count <= 2 else { return nil }
        let negative = whole.first == "-"
        let groups = (negative ? whole.dropFirst() : whole).split(omittingEmptySubsequences: false) {
            grouping.contains($0)
        }
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(asciiDigit) }),
              groups.count == 1 || (groups[0].count <= 3 && groups.dropFirst().allSatisfy { $0.count == 3 }),
              parts.count == 1 || parts[1].allSatisfy(asciiDigit) else { return nil }
        let fraction = parts.count == 2 ? "." + parts[1] : ""
        return scaled((negative ? "-" : "") + groups.joined() + fraction, digits: digits)
    }

    private static let grouping: Set<Character> = [" ", "\u{00a0}", "\u{202f}", "\u{2009}"]

    private static func asciiDigit(_ character: Character) -> Bool {
        ("0"..."9").contains(character)
    }

    private static func format(_ value: Decimal, digits: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(digits)))
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
    }
}
