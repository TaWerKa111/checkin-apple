import Foundation

public struct QuickCaptureFields: Equatable, Sendable {
    public var kind: Kind?
    public var date: Date?
    public var kopecks: Int64?
    public var milliliters: Int?
    public var fuelGrade: String?
    public var pricePerLitreKopecks: Int64?
    public var odometer: Int?
    public var isEmpty: Bool { self == Self() }

    public init(kind: Kind? = nil, date: Date? = nil, kopecks: Int64? = nil,
                milliliters: Int? = nil, fuelGrade: String? = nil,
                pricePerLitreKopecks: Int64? = nil, odometer: Int? = nil) {
        self.kind = kind
        self.date = date
        self.kopecks = kopecks
        self.milliliters = milliliters
        self.fuelGrade = fuelGrade
        self.pricePerLitreKopecks = pricePerLitreKopecks
        self.odometer = odometer
    }
}

public enum QuickCaptureParser {
    public static let fuelGrades = ["АИ-92", "АИ-95", "АИ-98", "АИ-100", "ДТ"]

    private static let number = #"(?:[0-9]{1,3}(?:[ \u00a0\u202f\u2009][0-9]{3})+|[0-9]+)(?:[.,][0-9]+)?"#
    private static let value = "(" + number + ")"
    private static let litres = #"(?:литр[а-яё]*|[лl](?![\p{L}]))"#
    private static let priceLabel = #"(?:цена(?:[ \t]+(?:за|\/)[ \t]*(?:1[ \t]*)?(?:л(?:итр)?\.?|ед(?:иницу)?\.?))?|₽/л|руб\.?/л)"#
    private static let delimiter = #"[ \t:=–—]*"#

    public static func receipt(_ text: String, calendar: Calendar = .current) -> QuickCaptureFields {
        let text = text.lowercased()
        var fields = QuickCaptureFields()
        fields.date = date(in: text, calendar: calendar)
        let total = #"(?m)^[ \t]*(?:всего[ \t]+к[ \t]+оплате|к[ \t]+оплате|итого|итог|total)(?![\p{L}])"#
        fields.kopecks = money(match(total + delimiter + #"(?:₽|руб\.?)?[ \t]*(?:\n[ \t]*)?"# + value, in: text, group: 1))
        fields.fuelGrade = grade(in: text)
        fields.milliliters = volume(match(#"(?m)^[ \t]*(?:объ[её]м|кол-во|количество)(?:[ \t]*[,(/]?[ \t]*"# + litres + #"\)?)?"# + delimiter + value, in: text, group: 1)
            ?? match(#"(?<![\d.,/])"# + value + #"[ \t]*"# + litres, in: text, group: 1))
        let explicitRate = #"(?m)^[ \t]*(?:цена[ \t]*(?:за|/)[ \t]*(?:1[ \t]*)?"# + litres + #"|₽/л|руб\.?/л)\.?"#
        fields.pricePerLitreKopecks = money(match(explicitRate + delimiter + value, in: text, group: 1))
        if fields.fuelGrade != nil || fields.milliliters != nil || fields.pricePerLitreKopecks != nil {
            fields.kind = .fuel
            fields.pricePerLitreKopecks = fields.pricePerLitreKopecks
                ?? money(match(#"(?m)^[ \t]*"# + priceLabel + delimiter + value, in: text, group: 1))
            let row = #"(?m)^[ \t]*"# + value + #"[ \t]*(?:"# + litres + #")?[ \t]*[xх×*][ \t]*"# + value
            fields.milliliters = fields.milliliters ?? volume(match(row, in: text, group: 1))
            fields.pricePerLitreKopecks = fields.pricePerLitreKopecks ?? money(match(row, in: text, group: 2))
        }
        return fields
    }

    public static func text(_ input: String, now: Date = .now, calendar: Calendar = .current) -> QuickCaptureFields {
        let text = input.lowercased()
        var fields = QuickCaptureFields()
        fields.date = date(in: text, calendar: calendar)
        if fields.date == nil {
            if match(#"\bпозавчера\b"#, in: text) != nil {
                fields.date = calendar.date(byAdding: .day, value: -2, to: now)
            } else if match(#"\bвчера\b"#, in: text) != nil {
                fields.date = calendar.date(byAdding: .day, value: -1, to: now)
            } else if match(#"\bсегодня\b"#, in: text) != nil {
                fields.date = now
            }
        }
        fields.kopecks = money(match(#"\b(?:на|сумма)"# + delimiter + value + #"(?![0-9]|[.,][0-9]|[ \u00a0\u202f\u2009][0-9]|[ \t]*(?:км|л(?:итр[а-яё]*)?)\b)"#, in: text, group: 1)
            ?? match(#"(?<![\d.,/])"# + value + #"[ \t]*(?:₽|руб(?:\.|\b))"#, in: text, group: 1))
        let mileage = match(#"\b(?:пробег|одометр)"# + delimiter + value, in: text, group: 1)
            ?? match(#"(?<![\d.,/])"# + value + #"[ \t]*км\b"#, in: text, group: 1)
        fields.odometer = mileage.flatMap { numberValue($0, digits: 0, range: 0...9_999_999).map(Int.init) }
        fields.milliliters = volume(match(#"(?<![\d.,/])"# + value + #"[ \t]*"# + litres, in: text, group: 1))
        fields.fuelGrade = grade(in: text, allowSuffix: true)
        let isFuel = fields.fuelGrade != nil || fields.milliliters != nil || match(#"\b(?:заправ\p{L}*|бензин\p{L}*|дизел\p{L}*)"#, in: text) != nil
        if isFuel {
            fields.kind = .fuel
            fields.pricePerLitreKopecks = money(match(#"\b"# + priceLabel + delimiter + value, in: text, group: 1))
        } else if fields.kopecks == nil && fields.odometer != nil {
            fields.kind = .mileage
        }
        return fields
    }

    private static func grade(in text: String, allowSuffix: Bool = false) -> String? {
        let grade = #"(?:92|95|98|100)"#
        let prefixed = #"\b(?:[аa][иiu]|бензин|g-drive|gdrive)[ \t\-‑–]*"# + "(" + grade + ")" + #"(?!\d)"#
        if let number = match(prefixed, in: text, group: 1)
            ?? (allowSuffix ? match(#"\b("# + grade + #")[-‑–](?:й|м|ый|ого)\b"#, in: text, group: 1) : nil) {
            return "АИ-" + number
        }
        if match(#"\b(?:дт|дизел[ьяею]?|diesel)(?!\p{L})"#, in: text) != nil { return "ДТ" }
        return nil
    }

    private static func date(in text: String, calendar: Calendar) -> Date? {
        let pattern = #"\b([0-9]{1,2})[./-]([0-9]{1,2})[./-]([0-9]{4}|[0-9]{2})\b(?:[ \t]+([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?)?"#
        guard let day = match(pattern, in: text, group: 1).flatMap(Int.init),
              let month = match(pattern, in: text, group: 2).flatMap(Int.init),
              let yearText = match(pattern, in: text, group: 3),
              let shortYear = Int(yearText) else { return nil }
        let year = yearText.count == 2 ? shortYear + 2000 : shortYear
        let hour = match(pattern, in: text, group: 4).flatMap(Int.init) ?? 0
        let minute = match(pattern, in: text, group: 5).flatMap(Int.init) ?? 0
        let second = match(pattern, in: text, group: 6).flatMap(Int.init) ?? 0
        guard (1900...2199).contains(year), (0...23).contains(hour),
              (0...59).contains(minute), (0...59).contains(second),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)),
              calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month else { return nil }
        return date
    }

    private static func match(_ pattern: String, in text: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let result = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(result.range(at: group), in: text) else { return nil }
        return String(text[range])
    }

    private static func money(_ text: String?) -> Int64? {
        text.flatMap { numberValue($0, digits: 2, range: 1...9_000_000_000_000) }
    }

    private static func volume(_ text: String?) -> Int? {
        text.flatMap { numberValue($0, digits: 3, range: 1...10_000_000) }.map(Int.init)
    }

    private static func numberValue(_ text: String, digits: Int, range: ClosedRange<Int64>) -> Int64? {
        let compact = text.filter { !$0.isWhitespace }
        guard let value = scaled(compact, digits: digits), range.contains(value) else { return nil }
        return value
    }
}
