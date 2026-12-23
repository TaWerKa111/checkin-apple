import Compression
import CryptoKit
import Foundation

public enum MigrationDateOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case ymd, dmy, mdy
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .ymd: "ГГГГ-ММ-ДД"
        case .dmy: "ДД.ММ.ГГГГ"
        case .mdy: "ММ/ДД/ГГГГ"
        }
    }
}

public struct MigrationResult: Sendable {
    public let rows: [Entry]
    public let skipped: Int
    public let warnings: [String]
}

// MARK: - Shared CSV & Date Helpers

private enum ImporterCSV {
    static func split(_ text: String, separator: Character) throws -> [[String]] {
        var rows = [[String]]()
        var row = [String]()
        var field = ""
        var quoted = false
        var ended = false
        let invalid = GarageError("Некорректный формат CSV или превышен размер файла.")
        for c in text + "\n" {
            if quoted {
                if c == "\"" { quoted = false; ended = true } else { field.append(c) }
            } else if c == "\"" && (field.isEmpty || ended) {
                if ended { field.append(c) }
                quoted = true
                ended = false
            } else if c == separator || c.isNewline {
                row.append(field)
                guard row.count <= 128, rows.count <= 12_000 else { throw invalid }
                field = ""
                ended = false
                if c.isNewline {
                    if !(row.count == 1 && row[0].trimmingCharacters(in: .whitespaces).isEmpty) {
                        rows.append(row)
                    }
                    row = []
                }
            } else {
                guard !ended, c != "\"" else { throw invalid }
                field.append(c)
            }
        }
        guard !quoted else { throw invalid }
        return rows
    }

    static func parseDate(_ raw: String, order: MigrationDateOrder) -> Date? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0 == "T" })
            .first.map(String.init) ?? ""
        guard !token.isEmpty else { return nil }
        let formats: [String]
        switch order {
        case .ymd: formats = ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd"]
        case .dmy: formats = ["dd.MM.yyyy", "dd/MM/yyyy", "dd-MM-yyyy", "d.M.yyyy", "d/M/yyyy"]
        case .mdy: formats = ["MM/dd/yyyy", "M/d/yyyy", "MM-dd-yyyy", "M-d-yyyy"]
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.isLenient = false
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: token) { return date }
        }
        return nil
    }

    static func parseDouble(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    static func safeKM(_ raw: Double?, unit: DistanceUnit) -> Int? {
        guard let raw, raw.isFinite, raw > 0 else { return nil }
        let km = unit.toKM(raw).rounded()
        guard km.isFinite, km >= 0, km <= 9_999_999 else { return nil }
        return Int(exactly: km)
    }

    static func safeML(_ raw: Double?, unit: VolumeUnit) -> Int? {
        guard let raw, raw.isFinite, raw > 0 else { return nil }
        let ml = (unit.toLiters(raw) * 1000).rounded()
        guard ml.isFinite, ml >= 1, ml <= 10_000_000 else { return nil }
        return Int(exactly: ml)
    }

    static func parseBool(_ raw: String) -> Bool {
        ["1", "true", "yes", "да", "y"].contains(raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    static func dedup(_ candidates: [Entry], carID: UUID, existing: [Entry]) -> (added: [Entry], skipped: Int) {
        struct Sig: Hashable {
            let day: Date
            let category: String
            let amount: Int64
            let km: Int?
            let ml: Int?
            let note: String
            init(_ e: Entry) {
                day = Calendar.current.startOfDay(for: e.date)
                category = e.category.lowercased()
                amount = e.kopecks
                km = e.odometer
                ml = e.milliliters
                note = e.note
            }
        }
        var seen = Dictionary(grouping: existing.filter { $0.carID == carID }, by: Sig.init).mapValues(\.count)
        var added = [Entry]()
        for item in candidates {
            let sig = Sig(item)
            if seen[sig, default: 0] > 0 {
                seen[sig, default: 0] -= 1
            } else {
                added.append(item)
            }
        }
        return (added, candidates.count - added.count)
    }
}

// MARK: - Fuelio CSV Importer

public struct FuelioImporter: Sendable {
    public struct Options: Sendable {
        public var dateOrder: MigrationDateOrder
        public var distanceUnit: DistanceUnit
        public var volumeUnit: VolumeUnit
        public var currency: LedgerCurrency
        public var categoryMap: [String: String]

        public init(dateOrder: MigrationDateOrder = .ymd, distanceUnit: DistanceUnit = .km,
                    volumeUnit: VolumeUnit = .liters, currency: LedgerCurrency = .rub,
                    categoryMap: [String: String] = [:]) {
            self.dateOrder = dateOrder
            self.distanceUnit = distanceUnit
            self.volumeUnit = volumeUnit
            self.currency = currency
            self.categoryMap = categoryMap
        }
    }

    public static func importFile(_ data: Data, carID: UUID, existing: [Entry], options: Options = Options()) throws -> MigrationResult {
        guard data.count <= 5_242_880, var text = String(data: data, encoding: .utf8) else {
            throw GarageError("Выберите UTF-8 файл Fuelio размером до 5 МБ.")
        }
        if text.first == "\u{feff}" { text.removeFirst() }
        let rows = try ImporterCSV.split(text, separator: ",")
        var section = ""
        var header = [String]()
        var costCategories = [String: String]()
        var parsed = [Entry]()
        var warnings = [String]()

        for row in rows {
            let first = row.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if first.hasPrefix("## ") {
                section = String(first.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                header = []
                continue
            }
            if header.isEmpty {
                header = row.map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased()
                        .replacingOccurrences(of: " (optional)", with: "")
                }
                continue
            }
            func col(_ names: String...) -> String {
                guard let idx = header.firstIndex(where: names.contains), idx < row.count else { return "" }
                return row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            }

            switch section {
            case "costcategories":
                let id = col("costtypeid", "id")
                let name = col("name")
                if !id.isEmpty, !name.isEmpty { costCategories[id] = name }

            case "log":
                let dateText = col("data", "date")
                guard let date = ImporterCSV.parseDate(dateText, order: options.dateOrder) else { continue }
                let priceText = col("price", "cost", "total")
                guard let amount = scaled(priceText, digits: 2), amount > 0 else {
                    warnings.append("Пропущена заправка без итоговой суммы (\(dateText)).")
                    continue
                }
                let rawOdo = ImporterCSV.parseDouble(col("odo (km)", "odo (mi)", "odo", "odometer"))
                let km = ImporterCSV.safeKM(rawOdo, unit: options.distanceUnit)
                let rawVol = ImporterCSV.parseDouble(col("fuel (litres)", "fuel (us gallons)", "fuel (uk gallons)", "fuel", "volume"))
                let ml = ImporterCSV.safeML(rawVol, unit: options.volumeUnit)
                let full = ImporterCSV.parseBool(col("full"))
                let missed = ImporterCSV.parseBool(col("missed"))
                let note = col("notes", "note", "comment")
                parsed.append(Entry(carID: carID, date: date, kind: .fuel, category: "fuel", kopecks: amount,
                                    odometer: km, milliliters: ml, note: note, fullTank: full, missedFill: missed))

            case "costs":
                let dateText = col("date", "data")
                guard let date = ImporterCSV.parseDate(dateText, order: options.dateOrder) else { continue }
                let costText = col("cost", "price", "amount")
                guard let amount = scaled(costText, digits: 2), amount > 0 else { continue }
                let title = col("costtitle", "title")
                let catID = col("costtypeid")
                let rawCatName = costCategories[catID] ?? title
                let mapped = mapFuelioCategory(rawCatName, custom: options.categoryMap)
                let rawOdo = ImporterCSV.parseDouble(col("odo", "odometer"))
                let km = ImporterCSV.safeKM(rawOdo, unit: options.distanceUnit)
                let note = [title, col("notes", "note")].filter { !$0.isEmpty }.joined(separator: " — ")
                let kind: Kind = mapped == "service" ? .service : .expense
                parsed.append(Entry(carID: carID, date: date, kind: kind, category: mapped, kopecks: amount,
                                    odometer: km, note: note))
            default:
                continue
            }
        }

        guard !parsed.isEmpty else { throw GarageError("В файле Fuelio не найдено записей о расходах.") }
        let (added, skipped) = ImporterCSV.dedup(parsed, carID: carID, existing: existing)
        try GarageData(cars: [Car(id: carID, name: "Import", currency: options.currency)], entries: added).validate()
        return MigrationResult(rows: added, skipped: skipped, warnings: warnings)
    }

    private static func mapFuelioCategory(_ raw: String, custom: [String: String]) -> String {
        if let mapped = custom[raw] { return mapped }
        let low = raw.lowercased()
        if low.contains("service") || low.contains("maint") || low.contains("repair") || low.contains("то") || low.contains("ремонт") { return "service" }
        if low.contains("wash") || low.contains("мойк") { return "wash" }
        if low.contains("park") || low.contains("парк") { return "parking" }
        if low.contains("tire") || low.contains("tyre") || low.contains("шин") { return "tires" }
        if low.contains("insur") || low.contains("страх") || low.contains("осаго") || low.contains("каско") { return "insurance" }
        return "other"
    }
}

// MARK: - LubeLogger CSV Importer

public struct LubeLoggerImporter: Sendable {
    public enum RecordType: String, CaseIterable, Identifiable, Sendable {
        case fuel, service, repair, upgrade
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .fuel: "Заправки (Fuel)"
            case .service: "ТО (Service)"
            case .repair: "Ремонт (Repair)"
            case .upgrade: "Доработки (Upgrade)"
            }
        }
    }

    public static func importFile(_ data: Data, type: RecordType, carID: UUID, existing: [Entry],
                                  dateOrder: MigrationDateOrder = .ymd,
                                  distanceUnit: DistanceUnit = .km,
                                  volumeUnit: VolumeUnit = .liters,
                                  currency: LedgerCurrency = .rub) throws -> MigrationResult {
        guard data.count <= 5_242_880, var text = String(data: data, encoding: .utf8) else {
            throw GarageError("Выберите UTF-8 файл LubeLogger размером до 5 МБ.")
        }
        if text.first == "\u{feff}" { text.removeFirst() }
        let sep: Character = text.prefix(while: { !$0.isNewline }).contains(";") ? ";" : ","
        let rows = try ImporterCSV.split(text, separator: sep)
        guard let first = rows.first, rows.count > 1 else {
            throw GarageError("Файл LubeLogger пуст или не содержит заголовка.")
        }
        let header = first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var parsed = [Entry]()
        var warnings = [String]()

        for (index, row) in rows.dropFirst().enumerated() {
            func col(_ names: String...) -> String {
                guard let idx = header.firstIndex(where: names.contains), idx < row.count else { return "" }
                return row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let date = ImporterCSV.parseDate(col("date"), order: dateOrder) else {
                warnings.append("Строка \(index + 2): не удалось распознать дату.")
                continue
            }
            let costRaw = col("cost").replacingOccurrences(of: "$", with: "").replacingOccurrences(of: "€", with: "").replacingOccurrences(of: "₽", with: "")
            guard let amount = scaled(costRaw, digits: 2), amount > 0 else {
                warnings.append("Строка \(index + 2): некорректная сумма.")
                continue
            }
            let rawOdo = ImporterCSV.parseDouble(col("odometer"))
            let km = ImporterCSV.safeKM(rawOdo, unit: distanceUnit)
            let desc = col("description")
            let notes = col("notes")
            let combinedNote = [desc, notes].filter { !$0.isEmpty }.joined(separator: " — ")

            if type == .fuel {
                let rawVol = ImporterCSV.parseDouble(col("fuelconsumed", "fuel"))
                let ml = ImporterCSV.safeML(rawVol, unit: volumeUnit)
                let full = ImporterCSV.parseBool(col("isfilltofull"))
                let missed = ImporterCSV.parseBool(col("missedfuelup"))
                parsed.append(Entry(carID: carID, date: date, kind: .fuel, category: "fuel", kopecks: amount,
                                    odometer: km, milliliters: ml, note: combinedNote, fullTank: full, missedFill: missed))
            } else {
                let cat = type == .upgrade ? "other" : "service"
                let kind: Kind = type == .upgrade ? .expense : .service
                parsed.append(Entry(carID: carID, date: date, kind: kind, category: cat, kopecks: amount,
                                    odometer: km, note: combinedNote))
            }
        }

        guard !parsed.isEmpty else { throw GarageError("В файле LubeLogger не найдено подходящих записей.") }
        let (added, skipped) = ImporterCSV.dedup(parsed, carID: carID, existing: existing)
        try GarageData(cars: [Car(id: carID, name: "Import", currency: currency)], entries: added).validate()
        return MigrationResult(rows: added, skipped: skipped, warnings: warnings)
    }
}

// MARK: - Bank Statement Importer

public struct BankStatementImporter: Sendable {
    public static func importFile(_ data: Data, carID: UUID, existing: [Entry],
                                  currency: LedgerCurrency = .rub,
                                  onlyAutoRelated: Bool = true) throws -> MigrationResult {
        guard data.count <= 5_242_880, var text = String(data: data, encoding: .utf8) else {
            throw GarageError("Выберите UTF-8 выписку банка размером до 5 МБ.")
        }
        if text.first == "\u{feff}" { text.removeFirst() }
        let firstLine = text.prefix(while: { !$0.isNewline })
        let sep: Character = firstLine.contains(";") ? ";" : (firstLine.contains("\t") ? "\t" : ",")
        let rows = try ImporterCSV.split(text, separator: sep)
        guard let first = rows.first, rows.count > 1 else {
            throw GarageError("Выписка пуста.")
        }
        let header = first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var parsed = [Entry]()
        var warnings = [String]()
        var skippedCredits = 0

        let signedValues: [Int64] = rows.dropFirst().compactMap { row in
            guard let idx = header.firstIndex(where: { h in ["сумма операции", "сумма платежа", "сумма", "amount"].contains(where: { h.contains($0) }) }),
                  idx < row.count else { return nil }
            let raw = row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\u{00a0}", with: "")
                .replacingOccurrences(of: " ", with: "")
            return scaled(raw, digits: 2)
        }
        let usesNegativeForDebits = signedValues.contains(where: { $0 < 0 })

        for row in rows.dropFirst() {
            func col(_ names: String...) -> String {
                guard let idx = header.firstIndex(where: { h in names.contains(where: { h.contains($0) }) }),
                      idx < row.count else { return "" }
                return row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let dateText = col("дата операции", "дата платежа", "дата", "date")
            let date = ImporterCSV.parseDate(dateText, order: .dmy)
                ?? ImporterCSV.parseDate(dateText, order: .ymd)
                ?? ImporterCSV.parseDate(dateText, order: .mdy)
            guard let date else { continue }

            let rawAmt = col("сумма операции", "сумма платежа", "сумма", "amount")
                .replacingOccurrences(of: "\u{00a0}", with: "")
                .replacingOccurrences(of: " ", with: "")
            guard let signed = scaled(rawAmt, digits: 2), signed != 0 else { continue }
            let status = col("статус", "status").lowercased()
            if status.contains("failed") || status.contains("отклонен") || status.contains("отмен") { continue }

            let opType = col("тип операции", "тип", "type").lowercased()
            let isCreditRow = (usesNegativeForDebits && signed > 0) ||
                ["пополнение", "возврат", "зачисление", "credit", "refund", "income"].contains(where: opType.contains)
            if isCreditRow {
                skippedCredits += 1
                continue
            }

            let amount = abs(signed)
            let desc = col("описание", "description", "merchant", "получатель")
            let bankCat = col("категория", "category")
            let mcc = col("mcc")
            let classified = classify(description: desc, category: bankCat, mcc: mcc)
            if onlyAutoRelated && classified == nil { continue }

            let finalCat = classified ?? "other"
            let kind: Kind = finalCat == "fuel" ? .fuel : (finalCat == "service" ? .service : .expense)
            let note = [desc, mcc.isEmpty ? "" : "MCC \(mcc)"].filter { !$0.isEmpty }.joined(separator: " · ")
            parsed.append(Entry(carID: carID, date: date, kind: kind, category: finalCat, kopecks: amount, note: note))
        }

        if skippedCredits > 0 {
            warnings.append("Пропущено зачислений и возвратов: \(skippedCredits).")
        }
        if parsed.isEmpty {
            warnings.append(onlyAutoRelated ? "Не найдено автомобильных операций. Попробуйте отключить фильтр автокатегорий." : "Не найдено операций.")
        }
        let (added, skipped) = ImporterCSV.dedup(parsed, carID: carID, existing: existing)
        if !added.isEmpty {
            try GarageData(cars: [Car(id: carID, name: "Import", currency: currency)], entries: added).validate()
        }
        return MigrationResult(rows: added, skipped: skipped, warnings: warnings)
    }

    private static func classify(description: String, category: String, mcc: String) -> String? {
        let fuelMCC: Set<String> = ["5541", "5542", "5983"]
        let serviceMCC: Set<String> = ["5531", "5533", "7531", "7534", "7535", "7538"]
        let washMCC: Set<String> = ["7542"]
        let parkMCC: Set<String> = ["7523", "4784"]
        let tireMCC: Set<String> = ["5532"]

        if fuelMCC.contains(mcc) { return "fuel" }
        if tireMCC.contains(mcc) { return "tires" }
        if washMCC.contains(mcc) { return "wash" }
        if parkMCC.contains(mcc) { return "parking" }
        if serviceMCC.contains(mcc) { return "service" }

        let hay = (description + " " + category).lowercased()
        if ["азс", "лукойл", "газпромнефть", "роснефть", "татнефть", "тебойл", "shell", "bp ", "fuel", "petrol", "бензин", "топлив"].contains(where: hay.contains) { return "fuel" }
        if ["мойка", "автомойк", "carwash", "car wash"].contains(where: hay.contains) { return "wash" }
        if ["парковк", "моспаркинг", "parking", "платная дорога", "автодор", "зсд", "м11", "цкад"].contains(where: hay.contains) { return "parking" }
        if ["шиномонтаж", "шины", "резина", "tire", "tyre"].contains(where: hay.contains) { return "tires" }
        if ["осаго", "каско", "ингосстрах", "ресо", "альфастрахование"].contains(where: hay.contains) { return "insurance" }
        if ["автосервис", "сто ", "автозапчаст", "exist", "autodoc", "emex", "дилер", "bmw", "сервис авто"].contains(where: hay.contains) { return "service" }
        return nil
    }
}

// MARK: - Pure-Swift Excel (.xlsx) Importer

public struct XLSXImporter: Sendable {
    public static func importFile(_ data: Data, carID: UUID, existing: [Entry], currency: LedgerCurrency = .rub) throws -> ExpenseCSV {
        guard data.count <= 5_242_880 else {
            throw GarageError("Выберите файл Excel (.xlsx) размером до 5 МБ.")
        }
        let entries = try MinimalZipReader.extract(data, matching: { path in
            path == "xl/sharedStrings.xml" || path == "xl/worksheets/sheet1.xml"
        })
        guard let sheetXML = entries["xl/worksheets/sheet1.xml"] else {
            throw GarageError("Не найден первый лист в файле Excel (.xlsx).")
        }
        let sharedStrings = try entries["xl/sharedStrings.xml"].map(SharedStringsParser.parse) ?? []
        let rows = try WorksheetParser.parse(sheetXML, sharedStrings: sharedStrings)
        guard rows.count > 1 else {
            throw GarageError("Лист Excel пуст.")
        }
        let csvText = rows.map { row in
            row.map { cell -> String in
                if cell.contains(",") || cell.contains("\"") || cell.contains("\n") {
                    return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return cell
            }.joined(separator: ",")
        }.joined(separator: "\n")
        return try ExpenseCSV(file: Data(csvText.utf8), carID: carID, existing: existing, currency: currency)
    }

    private enum MinimalZipReader {
        static func extract(_ data: Data, matching predicate: (String) -> Bool) throws -> [String: Data] {
            let bytes = [UInt8](data)
            guard bytes.count >= 22 else { throw GarageError("Некорректный ZIP/XLSX архив.") }
            var eocdOffset = -1
            let minOffset = max(0, bytes.count - 65_557)
            for i in stride(from: bytes.count - 22, through: minOffset, by: -1) {
                if bytes[i] == 0x50, bytes[i + 1] == 0x4b, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                    eocdOffset = i
                    break
                }
            }
            guard eocdOffset >= 0 else { throw GarageError("Не найден заголовок XLSX-архива.") }
            let cdSize = Int(readU32(bytes, eocdOffset + 12))
            let cdOffset = Int(readU32(bytes, eocdOffset + 16))
            guard cdOffset >= 0, cdOffset + cdSize <= bytes.count else {
                throw GarageError("Повреждённый каталог XLSX.")
            }

            var result = [String: Data]()
            var cursor = cdOffset
            let cdEnd = cdOffset + cdSize
            while cursor + 46 <= cdEnd {
                guard bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4b,
                      bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02 else { break }
                let method = readU16(bytes, cursor + 10)
                let compSize = Int(readU32(bytes, cursor + 20))
                let uncompSize = Int(readU32(bytes, cursor + 24))
                let nameLen = Int(readU16(bytes, cursor + 28))
                let extraLen = Int(readU16(bytes, cursor + 30))
                let commentLen = Int(readU16(bytes, cursor + 32))
                let localHeaderOffset = Int(readU32(bytes, cursor + 42))
                guard cursor + 46 + nameLen <= cdEnd else { break }
                let name = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLen)], as: UTF8.self)
                cursor += 46 + nameLen + extraLen + commentLen
                guard predicate(name) else { continue }

                guard localHeaderOffset + 30 <= bytes.count,
                      bytes[localHeaderOffset] == 0x50, bytes[localHeaderOffset + 1] == 0x4b,
                      bytes[localHeaderOffset + 2] == 0x03, bytes[localHeaderOffset + 3] == 0x04 else {
                    throw GarageError("Повреждённая запись в XLSX: \(name)")
                }
                let localNameLen = Int(readU16(bytes, localHeaderOffset + 26))
                let localExtraLen = Int(readU16(bytes, localHeaderOffset + 28))
                let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
                guard payloadStart + compSize <= bytes.count, uncompSize <= 10_000_000 else {
                    throw GarageError("Слишком большой или повреждённый лист XLSX.")
                }
                let slice = Data(bytes[payloadStart..<(payloadStart + compSize)])
                if method == 0 {
                    result[name] = slice
                } else if method == 8 {
                    result[name] = try inflateRaw(slice, expectedSize: min(max(uncompSize, 1024), 10_000_000))
                } else {
                    throw GarageError("Неподдерживаемый метод сжатия XLSX (\(method)).")
                }
            }
            return result
        }

        private static func readU16(_ b: [UInt8], _ o: Int) -> UInt16 {
            UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
        }

        private static func readU32(_ b: [UInt8], _ o: Int) -> UInt32 {
            UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
        }

        private static func inflateRaw(_ data: Data, expectedSize: Int) throws -> Data {
            let maxBytes = 10_000_000
            var capacity = min(max(expectedSize + 64, 4096), maxBytes)
            while true {
                var out = [UInt8](repeating: 0, count: capacity)
                let written = data.withUnsafeBytes { src -> Int in
                    guard let base = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(&out, capacity, base, data.count, nil, COMPRESSION_ZLIB)
                }
                if written > 0 && written < capacity {
                    return Data(out.prefix(written))
                }
                if capacity >= maxBytes {
                    throw GarageError("Лист XLSX превышает лимит 10 МБ или повреждён.")
                }
                capacity = min(capacity * 2, maxBytes)
            }
        }
    }

    private final class SharedStringsParser: NSObject, XMLParserDelegate {
        private var strings = [String]()
        private var inSI = false
        private var inT = false
        private var current = ""

        static func parse(_ data: Data) throws -> [String] {
            let parser = SharedStringsParser()
            let xml = XMLParser(data: data)
            xml.delegate = parser
            guard xml.parse() else {
                throw GarageError("Повреждённая таблица строк XLSX.")
            }
            return parser.strings
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            if name == "si" { inSI = true; current = "" }
            else if name == "t" && inSI { inT = true }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inT { current += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
            if name == "t" { inT = false }
            else if name == "si" { inSI = false; strings.append(current) }
        }
    }

    private final class WorksheetParser: NSObject, XMLParserDelegate {
        private let sharedStrings: [String]
        private var rows = [[String]]()
        private var currentRow = [Int: String]()
        private var maxCol = -1
        private var cellRef = ""
        private var cellType = ""
        private var inValue = false
        private var inInlineText = false
        private var buffer = ""

        private var limitExceeded = false

        init(sharedStrings: [String]) { self.sharedStrings = sharedStrings }

        static func parse(_ data: Data, sharedStrings: [String]) throws -> [[String]] {
            let parser = WorksheetParser(sharedStrings: sharedStrings)
            let xml = XMLParser(data: data)
            xml.delegate = parser
            let ok = xml.parse()
            if parser.limitExceeded {
                throw GarageError("Лист XLSX превышает допустимые пределы (10 000 строк / 128 столбцов).")
            }
            guard ok else {
                throw GarageError("Повреждённый XML-лист XLSX.")
            }
            let width = parser.rows.map(\.count).max() ?? 0
            return parser.rows.map { row in
                row.count < width ? row + Array(repeating: "", count: width - row.count) : row
            }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "row":
                currentRow = [:]
                maxCol = -1
            case "c":
                cellRef = attributes["r"] ?? ""
                cellType = attributes["t"] ?? ""
                buffer = ""
            case "v":
                inValue = true
                buffer = ""
            case "t":
                if cellType == "inlineStr" { inInlineText = true; buffer = "" }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inValue || inInlineText { buffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
            switch name {
            case "v":
                inValue = false
            case "t":
                inInlineText = false
            case "c":
                let col = columnIndex(from: cellRef)
                guard col >= 0, col < 128 else {
                    if col >= 128 { limitExceeded = true; parser.abortParsing() }
                    return
                }
                let resolved: String
                if cellType == "s", let idx = Int(buffer), sharedStrings.indices.contains(idx) {
                    resolved = sharedStrings[idx]
                } else {
                    resolved = buffer
                }
                currentRow[col] = resolved
                maxCol = max(maxCol, col)
            case "row":
                if maxCol >= 0 {
                    if rows.count >= 10_001 {
                        limitExceeded = true
                        parser.abortParsing()
                        return
                    }
                    let line = (0...maxCol).map { currentRow[$0] ?? "" }
                    if line.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        rows.append(line)
                    }
                }
            default:
                break
            }
        }

        private func columnIndex(from ref: String) -> Int {
            var idx = 0
            var letters = 0
            for ch in ref.uppercased().utf8 {
                if ch >= 65 && ch <= 90 {
                    letters += 1
                    guard letters <= 3 else { return 128 }
                    idx = idx * 26 + Int(ch - 64)
                } else {
                    break
                }
            }
            return idx - 1
        }
    }
}

// MARK: - Owner Journal JSON Transfer (Check-in web-compatible v1 envelope)

public struct OwnerJournalTransfer: Sendable {
    public struct OmittedCounts: Codable, Equatable, Sendable {
        public let otherAuthors: Int
        public let refundRows: Int
        public let attachments: Int
        public let links: Int
        public let externalIds: Int
    }

    public struct ExchangeInfo: Codable, Equatable, Sendable {
        public let currency: LedgerCurrency
        public let amountMinor: Int64
        public let rateMicros: Int64
    }

    public struct LineItem: Codable, Equatable, Sendable {
        public let kind: String
        public let name: String
        public let quantity: Double
        public let unit: String?
        public let unitPriceKopecks: Int64?
        public let amountKopecks: Int64
    }

    public struct JournalEntry: Codable, Equatable, Sendable {
        public let date: String
        public let datePrecision: String
        public let category: String
        public let subcategory: String
        public let amountKopecks: Int64
        public let litersMl: Int?
        public let odometerKm: Int?
        public let tankStatus: String
        public let missedPrevious: Bool
        public let comment: String
        public let source: String
        public let lineItems: [LineItem]
        public let exchange: ExchangeInfo?
    }

    public struct Payload: Codable, Equatable, Sendable {
        public let format: String
        public let version: Int
        public let currency: LedgerCurrency
        public let omitted: OmittedCounts
        public let entries: [JournalEntry]
    }

    public struct Envelope: Decodable, Equatable, Sendable {
        public let payload: Payload
        public let sha256: String
    }

    public struct Preview: Sendable {
        public let currency: LedgerCurrency
        public let exactDuplicates: Int
        public let possibleMatches: [Entry]
        public let newEntries: [Entry]
    }

    public static func export(car: Car, entries: [Entry]) throws -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"

        let knownCategories: Set<String> = ["fuel", "service", "wash", "parking", "insurance", "tires", "other"]
        var attachmentCount = 0
        var refundCount = 0
        var journalRows = [JournalEntry]()

        for e in entries where e.carID == car.id && e.kind != .mileage {
            if e.kopecks <= 0 {
                refundCount += 1
                continue
            }
            if e.receipt != nil { attachmentCount += 1 }
            let rawCat = e.category.trimmingCharacters(in: .whitespacesAndNewlines)
            let cat: String
            let sub: String
            if e.kind == .fuel {
                cat = "fuel"
                sub = rawCat.lowercased() == "fuel" ? "" : rawCat
            } else if e.kind == .service {
                cat = "service"
                sub = rawCat.lowercased() == "service" ? "" : rawCat
            } else if knownCategories.contains(rawCat.lowercased()) {
                cat = rawCat.lowercased()
                sub = ""
            } else {
                cat = "other"
                sub = rawCat
            }
            let exchange = e.fx.map {
                ExchangeInfo(currency: $0.originalCurrency, amountMinor: $0.originalMinor,
                             rateMicros: Int64(($0.rate * 1_000_000).rounded()))
            }
            let isFuel = cat == "fuel"
            journalRows.append(JournalEntry(
                date: formatter.string(from: e.date),
                datePrecision: "day",
                category: cat,
                subcategory: sub,
                amountKopecks: e.kopecks,
                litersMl: isFuel ? e.milliliters : nil,
                odometerKm: e.odometer,
                tankStatus: !isFuel || e.fullTank ? "full" : "partial",
                missedPrevious: isFuel ? e.missedFill : false,
                comment: e.note,
                source: "manual",
                lineItems: [],
                exchange: exchange
            ))
            if journalRows.count == 10_000 { break }
        }

        let payload = Payload(
            format: "checkin-owner-expenses",
            version: 1,
            currency: car.effectiveCurrency,
            omitted: OmittedCounts(otherAuthors: 0, refundRows: refundCount, attachments: attachmentCount, links: 0, externalIds: 0),
            entries: journalRows
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let payloadBytes = try encoder.encode(payload)
        let digest = SHA256.hash(data: payloadBytes).map { String(format: "%02x", $0) }.joined()
        var out = Data("{\"payload\":".utf8)
        out.append(payloadBytes)
        out.append(Data(",\"sha256\":\"\(digest)\"}".utf8))
        return out
    }

    public static func preview(_ data: Data, car: Car, existing: [Entry]) throws -> Preview {
        guard data.count <= 8_388_608 else {
            throw GarageError("Файл журнала превышает лимит 8 МБ.")
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.payload.format == "checkin-owner-expenses", envelope.payload.version == 1 else {
            throw GarageError("Неподдерживаемая версия журнала Check-in.")
        }
        guard let rawPayload = extractRawPayloadBytes(from: data) else {
            throw GarageError("Не удалось извлечь блок payload из журнала.")
        }
        let digest = SHA256.hash(data: rawPayload).map { String(format: "%02x", $0) }.joined()
        guard digest == envelope.sha256.lowercased() else {
            throw GarageError("Контрольная сумма SHA-256 журнала не совпадает.")
        }
        guard envelope.payload.currency == car.effectiveCurrency else {
            throw GarageError("Валюта журнала (\(envelope.payload.currency.rawValue)) не совпадает с валютой машины (\(car.effectiveCurrency.rawValue)).")
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"

        let existingCar = existing.filter { $0.carID == car.id }
        var dayAmountCount = [String: Int]()
        for e in existingCar {
            let key = "\(formatter.string(from: e.date))|\(e.kopecks)"
            dayAmountCount[key, default: 0] += 1
        }

        var converted = [Entry]()
        for item in envelope.payload.entries {
            guard let date = formatter.date(from: item.date) else { continue }
            let kind: Kind = item.category == "fuel" ? .fuel : (item.category == "service" ? .service : .expense)
            let category = item.subcategory.isEmpty ? item.category : item.subcategory
            var e = Entry(carID: car.id, date: date, kind: kind, category: category,
                          kopecks: item.amountKopecks, odometer: item.odometerKm, milliliters: item.litersMl,
                          note: item.comment, fullTank: item.category == "fuel" && item.tankStatus == "full",
                          missedFill: item.missedPrevious)
            if let ex = item.exchange {
                e.fx = EntryFX(originalCurrency: ex.currency, originalMinor: ex.amountMinor,
                               rate: Double(ex.rateMicros) / 1_000_000.0)
            }
            converted.append(e)
        }
        let (deduped, exactSkipped) = ImporterCSV.dedup(converted, carID: car.id, existing: existing)
        var possible = [Entry]()
        var fresh = [Entry]()
        for item in deduped {
            let key = "\(formatter.string(from: item.date))|\(item.kopecks)"
            if dayAmountCount[key, default: 0] > 0 {
                possible.append(item)
            } else {
                fresh.append(item)
            }
        }
        return Preview(currency: envelope.payload.currency, exactDuplicates: exactSkipped,
                       possibleMatches: possible, newEntries: fresh)
    }

    /// Extracts the exact raw UTF-8 slice of the top-level `"payload": { ... }` value so SHA-256 matches web `JSON.stringify(payload)`.
    private static func extractRawPayloadBytes(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        let needle = Array("\"payload\"".utf8)
        var i = 0
        var inString = false
        var escaped = false
        var depth = 0
        while i < bytes.count {
            let b = bytes[i]
            if inString {
                if escaped { escaped = false }
                else if b == 0x5C { escaped = true }
                else if b == 0x22 { inString = false }
                i += 1
                continue
            }
            if b == 0x7B { depth += 1; i += 1; continue }
            if b == 0x7D { depth -= 1; i += 1; continue }
            if depth == 1, b == 0x22, i + needle.count <= bytes.count,
               Array(bytes[i..<(i + needle.count)]) == needle {
                var j = i + needle.count
                while j < bytes.count && (bytes[j] == 0x20 || bytes[j] == 0x09 || bytes[j] == 0x0A || bytes[j] == 0x0D) { j += 1 }
                guard j < bytes.count, bytes[j] == 0x3A else { i += 1; continue }
                j += 1
                while j < bytes.count && (bytes[j] == 0x20 || bytes[j] == 0x09 || bytes[j] == 0x0A || bytes[j] == 0x0D) { j += 1 }
                guard j < bytes.count, bytes[j] == 0x7B else { return nil }
                let start = j
                var objDepth = 0
                var str = false
                var esc = false
                while j < bytes.count {
                    let c = bytes[j]
                    if str {
                        if esc { esc = false }
                        else if c == 0x5C { esc = true }
                        else if c == 0x22 { str = false }
                    } else {
                        if c == 0x22 { str = true }
                        else if c == 0x7B { objDepth += 1 }
                        else if c == 0x7D {
                            objDepth -= 1
                            if objDepth == 0 {
                                return Data(bytes[start...j])
                            }
                        }
                    }
                    j += 1
                }
                return nil
            }
            if b == 0x22 { inString = true }
            i += 1
        }
        return nil
    }
}
