import Foundation

// MARK: - Parking Tracker & Russian SMS Helper

public enum ParkingCity: String, Codable, CaseIterable, Identifiable, Sendable {
    case moscow, spb, kazan, other
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .moscow: "Москва (7757)"
        case .spb: "Санкт-Петербург (3065)"
        case .kazan: "Казань (3116)"
        case .other: "Другой город"
        }
    }

    public var smsNumber: String? {
        switch self {
        case .moscow: "7757"
        case .spb: "3065"
        case .kazan: "3116"
        case .other: nil
        }
    }

    public func paySMS(zone: String, plate: String, hours: Int) -> String? {
        let z = zone.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = plate.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let h = max(1, hours)
        guard !z.isEmpty, !p.isEmpty else { return nil }
        switch self {
        case .moscow: return "\(z)*\(p)*\(h)"
        case .spb: return "\(z)*\(p)*\(h)*B"
        case .kazan: return "Р16*\(z)*\(p)*\(h)"
        case .other: return nil
        }
    }

    public func extendSMS(hours: Int = 1) -> String? {
        let h = max(1, hours)
        switch self {
        case .moscow: return "Х\(h)"
        case .spb: return "X*\(h)*0"
        case .kazan: return "Р16*Х*\(h)"
        case .other: return nil
        }
    }

    public var stopSMS: String? {
        switch self {
        case .moscow: "С"
        case .spb: "S"
        case .kazan: "Р16*С"
        case .other: nil
        }
    }
}

public struct ParkingSession: Codable, Equatable, Sendable {
    public var carID: UUID
    public var startedAt: Date
    public var city: ParkingCity
    public var zone: String
    public var plate: String
    public var spotNote: String
    public var plannedMinutes: Int
    public var hourlyRateMinor: Int64

    public init(carID: UUID, startedAt: Date = .now, city: ParkingCity = .moscow, zone: String = "",
                plate: String = "", spotNote: String = "", plannedMinutes: Int = 60, hourlyRateMinor: Int64 = 0) {
        self.carID = carID
        self.startedAt = startedAt
        self.city = city
        self.zone = zone
        self.plate = plate
        self.spotNote = spotNote
        self.plannedMinutes = max(0, plannedMinutes)
        self.hourlyRateMinor = max(0, hourlyRateMinor)
    }

    public var endsAt: Date {
        startedAt.addingTimeInterval(TimeInterval(plannedMinutes * 60))
    }

    public func remainingSeconds(at now: Date = .now) -> TimeInterval {
        endsAt.timeIntervalSince(now)
    }

    public func estimatedCostMinor(at now: Date = .now) -> Int64 {
        guard hourlyRateMinor > 0 else { return 0 }
        let elapsedHours = max(0, now.timeIntervalSince(startedAt) / 3600.0)
        return Int64((elapsedHours * Double(hourlyRateMinor)).rounded())
    }

    public func makeExpenseEntry(amountMinor: Int64, at now: Date = .now) -> Entry {
        let details = [
            city != .other ? city.label : nil,
            zone.isEmpty ? nil : "зона \(zone)",
            spotNote.isEmpty ? nil : spotNote
        ].compactMap { $0 }.joined(separator: " · ")
        return Entry(carID: carID, date: now, kind: .expense, category: "parking",
                     kopecks: amountMinor, note: details)
    }
}

// MARK: - Trip Split Calculator

public struct TripSplit: Equatable, Sendable {
    public struct ExpenseItem: Identifiable, Equatable, Sendable {
        public let id: UUID
        public var title: String
        public var paidBy: String
        public var amountMinor: Int64
        public var participants: [String]

        public init(id: UUID = UUID(), title: String, paidBy: String, amountMinor: Int64, participants: [String]) {
            self.id = id
            self.title = title
            self.paidBy = paidBy
            self.amountMinor = amountMinor
            self.participants = participants
        }
    }

    public struct Transfer: Equatable, Identifiable, Sendable {
        public let from: String
        public let to: String
        public let amountMinor: Int64
        public var id: String { "\(from)->\(to):\(amountMinor)" }
    }

    public let totalMinor: Int64
    public let balances: [String: Int64]
    public let transfers: [Transfer]

    public init(items: [ExpenseItem]) {
        var net = [String: Int64]()
        var total: Int64 = 0
        for item in items where item.amountMinor > 0 && !item.participants.isEmpty {
            let unique = Array(NSOrderedSet(array: item.participants)) as? [String] ?? item.participants
            let count = Int64(unique.count)
            total += item.amountMinor
            net[item.paidBy, default: 0] += item.amountMinor
            let baseShare = item.amountMinor / count
            var remainder = item.amountMinor % count
            for person in unique {
                let extra: Int64 = remainder > 0 ? 1 : 0
                if remainder > 0 { remainder -= 1 }
                net[person, default: 0] -= (baseShare + extra)
            }
        }
        self.totalMinor = total
        self.balances = net

        var debtors = net.filter { $0.value < 0 }.map { ($0.key, -$0.value) }.sorted { $0.0 < $1.0 }
        var creditors = net.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
        var settlements = [Transfer]()
        var i = 0
        var j = 0
        while i < debtors.count && j < creditors.count {
            let amount = min(debtors[i].1, creditors[j].1)
            if amount > 0 {
                settlements.append(Transfer(from: debtors[i].0, to: creditors[j].0, amountMinor: amount))
            }
            debtors[i].1 -= amount
            creditors[j].1 -= amount
            if debtors[i].1 == 0 { i += 1 }
            if creditors[j].1 == 0 { j += 1 }
        }
        self.transfers = settlements
    }
}

// MARK: - Russian Transport Tax Calculator

public enum TransportTaxRegion: String, CaseIterable, Identifiable, Sendable {
    case moscow, spb, moscowOblast, tatarstan, krasnodar, sverdlovsk
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .moscow: "Москва"
        case .spb: "Санкт-Петербург"
        case .moscowOblast: "Московская область"
        case .tatarstan: "Татарстан"
        case .krasnodar: "Краснодарский край"
        case .sverdlovsk: "Свердловская область"
        }
    }

    public func ratePerHP(horsepower: Int) -> Int {
        switch self {
        case .moscow:
            switch horsepower {
            case ...100: return 13
            case 101...125: return 28
            case 126...150: return 35
            case 151...175: return 45
            case 176...200: return 50
            case 201...225: return 65
            case 226...250: return 75
            default: return 150
            }
        case .spb:
            switch horsepower {
            case ...100: return 24
            case 101...150: return 35
            case 151...200: return 50
            case 201...250: return 75
            default: return 150
            }
        case .moscowOblast:
            switch horsepower {
            case ...100: return 10
            case 101...150: return 34
            case 151...200: return 49
            case 201...250: return 75
            default: return 150
            }
        case .tatarstan:
            switch horsepower {
            case ...100: return 10
            case 101...150: return 35
            case 151...200: return 50
            case 201...250: return 75
            default: return 150
            }
        case .krasnodar:
            switch horsepower {
            case ...100: return 12
            case 101...150: return 25
            case 151...200: return 50
            case 201...250: return 75
            default: return 150
            }
        case .sverdlovsk:
            switch horsepower {
            case ...100: return 0
            case 101...150: return 14
            case 151...200: return 33
            case 201...250: return 50
            default: return 100
            }
        }
    }
}

public struct TransportTaxResult: Equatable, Sendable {
    public let ratePerHP: Int
    public let annualRubles: Int
    public let proratedRubles: Int

    public static func calculate(horsepower: Int, region: TransportTaxRegion,
                                 monthsOwned: Int = 12, luxuryMultiplier: Double = 1.0) -> TransportTaxResult {
        let hp = max(0, horsepower)
        let months = min(12, max(1, monthsOwned))
        let rate = region.ratePerHP(horsepower: hp)
        let annual = Int((Double(hp * rate) * luxuryMultiplier).rounded())
        let prorated = Int((Double(annual) * Double(months) / 12.0).rounded())
        return TransportTaxResult(ratePerHP: rate, annualRubles: annual, proratedRubles: prorated)
    }
}

// MARK: - Vehicle Health Score, Oil Engine Hours & Repair vs Sell

public struct VehicleHealthScore: Equatable, Sendable {
    public enum IssueSeverity: String, CaseIterable, Sendable {
        case high, medium, low
        public var deduction: Int {
            switch self {
            case .high: 35
            case .medium: 15
            case .low: 5
            }
        }
    }

    public struct Factor: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let deduction: Int
        public let scoreIfResolved: Int
    }

    public let score: Int?
    public let factors: [Factor]

    public static func evaluate(car: Car, entries: [Entry],
                                openIssues: [(title: String, severity: IssueSeverity)] = [],
                                now: Date = .now) -> VehicleHealthScore {
        let report = Report(car: car, entries: entries)
        let carEntries = entries.filter { $0.carID == car.id }.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return ($0.odometer ?? 0) < ($1.odometer ?? 0)
        }
        var latestByCategory = [String: Entry]()
        for item in carEntries where item.kind == .service {
            latestByCategory[item.category.lowercased()] = item
        }
        let scheduled = latestByCategory.values.filter { $0.dueKM != nil || $0.dueDate != nil }
        guard !scheduled.isEmpty || !openIssues.isEmpty else {
            return VehicleHealthScore(score: nil, factors: [])
        }
        var rawDeductions = [(id: String, title: String, deduction: Int)]()
        for item in scheduled {
            var overdue = false
            var dueSoon = false
            if let dueKM = item.dueKM {
                let remaining = dueKM - report.currentKM
                if remaining <= 0 { overdue = true }
                else if remaining <= 1000 { dueSoon = true }
            }
            if let dueDate = item.dueDate?.date() {
                let days = Calendar.current.dateComponents([.day], from: now, to: dueDate).day ?? 0
                if days < 0 { overdue = true }
                else if days <= 30 { dueSoon = true }
            }
            if overdue {
                rawDeductions.append(("svc-\(item.id)", "\(item.category) (просрочено)", 20))
            } else if dueSoon {
                rawDeductions.append(("svc-\(item.id)", "\(item.category) (скоро ТО)", 5))
            }
        }
        for (idx, issue) in openIssues.enumerated() {
            rawDeductions.append(("issue-\(idx)", issue.title, issue.severity.deduction))
        }
        let totalDeduction = rawDeductions.reduce(0) { $0 + $1.deduction }
        let currentScore = max(0, 100 - totalDeduction)
        let factors = rawDeductions.map { item in
            Factor(id: item.id, title: item.title, deduction: item.deduction,
                   scoreIfResolved: max(0, 100 - (totalDeduction - item.deduction)))
        }
        return VehicleHealthScore(score: currentScore, factors: factors)
    }
}

public struct OilEngineHours: Equatable, Sendable {
    public let kmSinceOil: Int
    public let estimatedHours: Double
    public let recommendedLimitHours: Double
    public let progress: Double
    public var overdue: Bool { estimatedHours >= recommendedLimitHours }

    public static func estimate(kmSinceOil: Int, averageSpeedKMH: Double, limitHours: Double = 250) -> OilEngineHours {
        let km = max(0, kmSinceOil)
        let speed = max(5, averageSpeedKMH)
        let hours = Double(km) / speed
        return OilEngineHours(kmSinceOil: km, estimatedHours: hours, recommendedLimitHours: limitHours,
                              progress: min(1.5, hours / max(1, limitHours)))
    }
}

public struct RepairVsSell: Equatable, Sendable {
    public let keepTwoYearCost: Int64
    public let replaceTwoYearCost: Int64
    public let netDifference: Int64
    public let favorKeeping: Bool

    public static func compare(currentMarketValue: Int64, upcomingRepairCost: Int64,
                               currentAnnualUpkeep: Int64, replacementPrice: Int64,
                               replacementAnnualUpkeep: Int64, transactionFees: Int64 = 0) -> RepairVsSell {
        let keep = upcomingRepairCost + currentAnnualUpkeep * 2
        let switchGap = max(0, replacementPrice - currentMarketValue) + transactionFees
        let replace = switchGap + replacementAnnualUpkeep * 2
        return RepairVsSell(keepTwoYearCost: keep, replaceTwoYearCost: replace,
                            netDifference: replace - keep, favorKeeping: keep <= replace)
    }
}

// MARK: - VIN Decoder, BMW Reference & Russian STS OCR Parser

public struct VINInfo: Equatable, Sendable {
    public let vin: String
    public let manufacturer: String
    public let country: String
    public let modelYear: Int?
    public let checkDigitValid: Bool
    public let bmwHint: BMWReference?

    public struct BMWReference: Equatable, Sendable {
        public let chassis: String
        public let generation: String
        public let commonEngines: String
        public let serviceNotes: String
    }

    public static func decode(_ raw: String) -> VINInfo? {
        let vin = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let alphabet = Set("0123456789ABCDEFGHJKLMNPRSTUVWXYZ")
        guard vin.count == 17, vin.allSatisfy({ alphabet.contains($0) }) else { return nil }
        let chars = Array(vin)
        let wmi = String(chars[0..<3])
        let manufacturer = wmiMap[wmi] ?? wmiPrefixMap[String(chars[0..<2])] ?? "Неизвестный производитель (\(wmi))"
        let country = countryFromFirstChar(chars[0])
        let modelYear = yearMap[chars[9]]
        let checkDigitValid = verifyCheckDigit(chars)
        let bmwHint = isBMW(wmi) ? lookupBMW(vds: String(chars[3..<8])) : nil
        return VINInfo(vin: vin, manufacturer: manufacturer, country: country,
                       modelYear: modelYear, checkDigitValid: checkDigitValid, bmwHint: bmwHint)
    }

    private static func isBMW(_ wmi: String) -> Bool {
        ["WBA", "WBS", "WBY", "4US", "5UX", "5YM", "WBX", "X4X"].contains(wmi)
    }

    private static func lookupBMW(vds: String) -> BMWReference {
        if vds.hasPrefix("JC") || vds.hasPrefix("JD") || vds.hasPrefix("JA") || vds.hasPrefix("JB") {
            return BMWReference(chassis: "G30 / G31 (5 Series)", generation: "2017–2023",
                                commonEngines: "B47, B48, B57, B58, N63",
                                serviceNotes: "Проверяйте отзывную кампанию по EGR на дизелях B47/B57 и теплообменник B48/B58.")
        }
        if vds.hasPrefix("5R") || vds.hasPrefix("5U") || vds.hasPrefix("5V") {
            return BMWReference(chassis: "G20 / G21 (3 Series)", generation: "2019–н.в.",
                                commonEngines: "B47, B48, B58",
                                serviceNotes: "Замена масла в АКПП ZF 8HP каждые 60–80 тыс. км; контроль патрубка ОЖ на B48.")
        }
        if vds.hasPrefix("3A") || vds.hasPrefix("3B") || vds.hasPrefix("8E") || vds.hasPrefix("8A") {
            return BMWReference(chassis: "F30 / F31 (3 Series)", generation: "2012–2019",
                                commonEngines: "N20, N47, B47, B48, N55",
                                serviceNotes: "На N20/N47 контролируйте цепь ГРМ к 100–120 тыс. км; на N55 — клапанная крышка и прокладка стакана.")
        }
        if vds.hasPrefix("XG") || vds.hasPrefix("XH") || vds.hasPrefix("5A") || vds.hasPrefix("5B") {
            return BMWReference(chassis: "F10 / F11 (5 Series)", generation: "2010–2017",
                                commonEngines: "N20, N47, N52, N55, N57",
                                serviceNotes: "Контроль цепи ГРМ на N20/N47/N57 и демпфера крутильных колебаний.")
        }
        if vds.hasPrefix("CR") || vds.hasPrefix("CV") || vds.hasPrefix("TA") || vds.hasPrefix("TY") {
            return BMWReference(chassis: "G05 / G01 (X5 / X3)", generation: "2018–н.в.",
                                commonEngines: "B47, B48, B57, B58",
                                serviceNotes: "Обслуживание раздаточной коробки xDrive и редукторов каждые 60 тыс. км.")
        }
        return BMWReference(chassis: "BMW (VDS \(vds))", generation: "Справочник BMW",
                            commonEngines: "См. маркировку двигателя в СТС/ПТС",
                            serviceNotes: "Рекомендуемый интервал масла — 250 моточасов или 7 500–10 000 км; АКПП ZF — 60–80 тыс. км.")
    }

    private static func verifyCheckDigit(_ chars: [Character]) -> Bool {
        let weights = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2]
        let translit: [Character: Int] = [
            "A": 1, "B": 2, "C": 3, "D": 4, "E": 5, "F": 6, "G": 7, "H": 8,
            "J": 1, "K": 2, "L": 3, "M": 4, "N": 5, "P": 7, "R": 9,
            "S": 2, "T": 3, "U": 4, "V": 5, "W": 6, "X": 7, "Y": 8, "Z": 9
        ]
        var sum = 0
        for (i, ch) in chars.enumerated() {
            let val = ch.wholeNumberValue ?? translit[ch] ?? 0
            sum += val * weights[i]
        }
        let remainder = sum % 11
        let expected: Character = remainder == 10 ? "X" : Character("\(remainder)")
        return chars[8] == expected
    }

    private static func countryFromFirstChar(_ c: Character) -> String {
        switch c {
        case "W": "Германия"
        case "1", "4", "5": "США"
        case "2": "Канада"
        case "3": "Мексика"
        case "J": "Япония"
        case "K": "Южная Корея"
        case "L": "Китай"
        case "S": "Великобритания"
        case "V": "Франция / Испания"
        case "X": "Россия"
        case "Y": "Швеция / Бельгия"
        case "Z": "Италия"
        default: "Другая страна"
        }
    }

    private static let wmiMap: [String: String] = [
        "WBA": "BMW AG", "WBS": "BMW M GmbH", "WBY": "BMW i", "WBX": "BMW X",
        "4US": "BMW USA", "5UX": "BMW USA (SUV)", "5YM": "BMW M USA", "X4X": "BMW Автотор (Калининград)",
        "WDB": "Mercedes-Benz", "WDD": "Mercedes-Benz", "W1K": "Mercedes-Benz", "W1N": "Mercedes-Benz",
        "WAU": "Audi", "WUA": "Audi Sport", "WVW": "Volkswagen", "WP0": "Porsche", "WP1": "Porsche SUV",
        "JTD": "Toyota", "JTH": "Lexus", "YV1": "Volvo", "ZFF": "Ferrari", "SAL": "Land Rover"
    ]

    private static let wmiPrefixMap: [String: String] = [
        "WB": "BMW", "WD": "Mercedes-Benz", "WA": "Audi", "WV": "Volkswagen", "WP": "Porsche"
    ]

    private static let yearMap: [Character: Int] = [
        "A": 2010, "B": 2011, "C": 2012, "D": 2013, "E": 2014, "F": 2015, "G": 2016, "H": 2017,
        "J": 2018, "K": 2019, "L": 2020, "M": 2021, "N": 2022, "P": 2023, "R": 2024, "S": 2025,
        "T": 2026, "V": 2027, "W": 2028, "X": 2029, "Y": 2030
    ]
}

public struct STSParsedData: Equatable, Sendable {
    public var vin: String?
    public var plate: String?
    public var year: Int?
    public var horsepower: Int?
    public var stsNumber: String?
    public var color: String?

    public static func parse(ocrText: String) -> STSParsedData {
        var result = STSParsedData()
        let upper = ocrText.uppercased()

        if let vinRange = upper.range(of: #"\b[A-HJ-NPR-Z0-9]{17}\b"#, options: .regularExpression) {
            result.vin = String(upper[vinRange])
        }
        if let plateRange = upper.range(of: #"[АВЕКМНОРСТУХABEKMHOPCTYX]\d{3}[АВЕКМНОРСТУХABEKMHOPCTYX]{2}\d{2,3}"#, options: .regularExpression) {
            result.plate = String(upper[plateRange])
        }
        if let yearRange = upper.range(of: #"\b(19[89]\d|20[0-3]\d)\b"#, options: .regularExpression) {
            result.year = Int(upper[yearRange])
        }
        if let hpMatch = upper.range(of: #"(\d{2,4})\s*(Л\.?\s*С\.?|HP)"#, options: .regularExpression) {
            let digits = upper[hpMatch].prefix(while: \.isNumber)
            result.horsepower = Int(digits)
        }
        if let stsRange = upper.range(of: #"\b\d{2}\s?[A-ZА-Я0-9]{2}\s?\d{6}\b"#, options: .regularExpression) {
            result.stsNumber = String(upper[stsRange]).replacingOccurrences(of: " ", with: "")
        }
        for line in ocrText.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("цвет") {
                let cleaned = trimmed.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " :-—"))
                if !cleaned.isEmpty { result.color = cleaned }
            }
        }
        return result
    }
}
