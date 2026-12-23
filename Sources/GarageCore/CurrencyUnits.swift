import Foundation

public enum LedgerCurrency: String, Codable, CaseIterable, Identifiable, Sendable {
    case rub = "RUB"
    case usd = "USD"
    case eur = "EUR"
    case gbp = "GBP"
    case chf = "CHF"
    case jpy = "JPY"
    case cny = "CNY"
    case krw = "KRW"
    case `try` = "TRY"
    case aed = "AED"
    case kzt = "KZT"
    case byn = "BYN"
    case uah = "UAH"
    case pln = "PLN"
    case czk = "CZK"
    case sek = "SEK"
    case nok = "NOK"
    case cad = "CAD"
    case aud = "AUD"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .rub: "₽"
        case .usd: "$"
        case .eur: "€"
        case .gbp: "£"
        case .chf: "CHF"
        case .jpy: "¥"
        case .cny: "¥"
        case .krw: "₩"
        case .try: "₺"
        case .aed: "AED"
        case .kzt: "₸"
        case .byn: "Br"
        case .uah: "₴"
        case .pln: "zł"
        case .czk: "Kč"
        case .sek: "kr"
        case .nok: "kr"
        case .cad: "CA$"
        case .aud: "A$"
        }
    }

    public var minorDigits: Int {
        switch self {
        case .jpy, .krw: 0
        default: 2
        }
    }

    public var csvAmountColumn: String {
        "amount_" + rawValue.lowercased()
    }

    /// Formats an amount stored in canonical hundredths (`Entry.kopecks` = 1/100 of a major unit).
    public func format(minor: Int64, locale: Locale = Locale(identifier: "ru_RU")) -> String {
        let value = Decimal(minor) / 100
        let formatted = value.formatted(.number.locale(locale).precision(.fractionLength(0...minorDigits)))
        switch self {
        case .usd, .gbp, .cad, .aud, .jpy, .cny, .krw:
            return "\(symbol)\(formatted)"
        default:
            return "\(formatted) \(symbol)"
        }
    }
}

public struct EntryFX: Codable, Equatable, Hashable, Sendable {
    public var originalCurrency: LedgerCurrency
    public var originalMinor: Int64
    public var rate: Double

    public init(originalCurrency: LedgerCurrency, originalMinor: Int64, rate: Double) {
        self.originalCurrency = originalCurrency
        self.originalMinor = originalMinor
        self.rate = rate
    }

    /// Converts `originalMinor` (canonical hundredths) into target canonical hundredths.
    public func convertedMinor(to target: LedgerCurrency) -> Int64? {
        guard rate.isFinite, rate > 0 else { return nil }
        let majorOriginal = Double(originalMinor) / 100.0
        let majorTarget = majorOriginal * rate
        let minorTarget = (majorTarget * 100.0).rounded()
        guard minorTarget.isFinite, abs(minorTarget) <= 9_000_000_000_000 else { return nil }
        return Int64(minorTarget)
    }

    public var isValid: Bool {
        rate.isFinite && rate > 0 && rate <= 1_000_000 && abs(originalMinor) <= 9_000_000_000_000
    }
}

public enum DistanceUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case km, miles
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .km: "км"
        case .miles: "mi"
        }
    }

    public static let kmPerMile = 1.609344

    public func fromKM(_ km: Double) -> Double {
        switch self {
        case .km: km
        case .miles: km / Self.kmPerMile
        }
    }

    public func toKM(_ value: Double) -> Double {
        switch self {
        case .km: value
        case .miles: value * Self.kmPerMile
        }
    }
}

public enum VolumeUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case liters, usGallons, imperialGallons
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .liters: "л"
        case .usGallons: "gal (US)"
        case .imperialGallons: "gal (UK)"
        }
    }

    public static let litersPerUSGallon = 3.785411784
    public static let litersPerImperialGallon = 4.54609

    public func fromLiters(_ liters: Double) -> Double {
        switch self {
        case .liters: liters
        case .usGallons: liters / Self.litersPerUSGallon
        case .imperialGallons: liters / Self.litersPerImperialGallon
        }
    }

    public func toLiters(_ value: Double) -> Double {
        switch self {
        case .liters: value
        case .usGallons: value * Self.litersPerUSGallon
        case .imperialGallons: value * Self.litersPerImperialGallon
        }
    }
}

public enum EconomyUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case lPer100KM, kmPerL, mpgUS, mpgUK
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .lPer100KM: "л/100 км"
        case .kmPerL: "км/л"
        case .mpgUS: "mpg (US)"
        case .mpgUK: "mpg (UK)"
        }
    }

    public func convert(litersPer100KM l100: Double) -> Double? {
        guard l100.isFinite, l100 > 0 else { return nil }
        switch self {
        case .lPer100KM:
            return l100
        case .kmPerL:
            return 100.0 / l100
        case .mpgUS:
            return (100.0 / DistanceUnit.kmPerMile) / (l100 / VolumeUnit.litersPerUSGallon)
        case .mpgUK:
            return (100.0 / DistanceUnit.kmPerMile) / (l100 / VolumeUnit.litersPerImperialGallon)
        }
    }
}

public struct UnitPreferences: Codable, Equatable, Sendable {
    public var distance: DistanceUnit
    public var volume: VolumeUnit
    public var economy: EconomyUnit

    public static let metric = UnitPreferences(distance: .km, volume: .liters, economy: .lPer100KM)
    public static let usImperial = UnitPreferences(distance: .miles, volume: .usGallons, economy: .mpgUS)
    public static let ukImperial = UnitPreferences(distance: .miles, volume: .imperialGallons, economy: .mpgUK)

    public init(distance: DistanceUnit = .km, volume: VolumeUnit = .liters, economy: EconomyUnit = .lPer100KM) {
        self.distance = distance
        self.volume = volume
        self.economy = economy
    }

    public func formatDistance(km: Int) -> String {
        let value = Int(distance.fromKM(Double(km)).rounded())
        return "\(value.formatted()) \(distance.label)"
    }

    public func formatVolume(milliliters: Int) -> String {
        let value = volume.fromLiters(Double(milliliters) / 1000.0)
        return "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(volume.label)"
    }

    public func formatEconomy(litersPer100KM: Double) -> String? {
        guard let value = economy.convert(litersPer100KM: litersPer100KM) else { return nil }
        return "\(value.formatted(.number.precision(.fractionLength(1)))) \(economy.label)"
    }

    public func formatCostPerDistance(majorPerKM: Double, currency: LedgerCurrency) -> String {
        let perUnit = distance == .km ? majorPerKM : majorPerKM * DistanceUnit.kmPerMile
        let formatted = perUnit.formatted(.number.precision(.fractionLength(2)))
        return "\(formatted) \(currency.symbol)/\(distance.label)"
    }
}
