import Foundation

public struct ExpenseCSV {
    public let rows: [Entry]
    public let skipped: Int

    public init(file: Data, carID: UUID, existing: [Entry], currency: LedgerCurrency = .rub) throws {
        guard file.count <= 5_242_880, var text = String(data: file, encoding: .utf8) else {
            throw GarageError("Choose a UTF-8 CSV file up to 5 MB.")
        }
        if text.first == "\u{feff}" { text.removeFirst() }
        let separator: Character = text.prefix(while: { !$0.isNewline }).contains(";") ? ";" : ","
        let records = try Self.parse(text, separator)
        guard let first = records.first, records.count > 1, records.count <= 10_001 else {
            throw GarageError("Expected a header and 1 to 10,000 expenses.")
        }
        let header = first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        var additions = [Entry]()
        var seen = Dictionary(grouping: existing.filter { $0.carID == carID }, by: Signature.init).mapValues { $0.count }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.isLenient = false
        for (index, fields) in records.dropFirst().enumerated() {
            let issue = GarageError("Invalid Check-in expense on row \(index + 2). No rows imported.")
            guard fields.count == header.count else { throw issue }
            func value(_ names: String...) -> String {
                guard let i = header.firstIndex(where: names.contains) else { return "" }
                return fields[i].trimmingCharacters(in: .whitespaces)
            }
            func flag(_ string: String) -> Bool { ["true", "1", "да", "yes"].contains(string.lowercased()) }
            let day = value("date", "дата")
            formatter.dateFormat = day.contains(".") ? "dd.MM.yyyy" : day.count == 7 ? "yyyy-MM" : "yyyy-MM-dd"
            let category = value("category", "категория")
            let rawAmount = currency == .rub
                ? value(currency.csvAmountColumn, "amount_rub", "сумма_руб", "amount")
                : value(currency.csvAmountColumn)
            guard let date = formatter.date(from: day), formatter.string(from: date) == day,
                  !category.isEmpty, let money = scaled(rawAmount, digits: 2) else { throw issue }
            var fx: EntryFX?
            let origCurrText = value("original_currency").uppercased()
            let origAmtText = value("original_amount")
            let rateText = value("exchange_rate")
            if !origCurrText.isEmpty || !origAmtText.isEmpty || !rateText.isEmpty {
                guard let origCurr = LedgerCurrency(rawValue: origCurrText),
                      let origMinor = scaled(origAmtText, digits: 2),
                      let rate = Double(rateText.replacingOccurrences(of: ",", with: ".")),
                      rate.isFinite, rate > 0 else { throw issue }
                fx = EntryFX(originalCurrency: origCurr, originalMinor: origMinor, rate: rate)
            }
            let liters = value("liters", "литры")
            let km = value("odometer_km", "пробег_км")
            let volume = scaled(liters, digits: 3).flatMap(Int.init(exactly:))
            guard (liters.isEmpty || volume != nil), (km.isEmpty || Int(km) != nil) else { throw issue }
            var note = value("comment", "комментарий")
            if value("checkin_comment_v1") == "escaped", note.hasPrefix("text: ") {
                var source = note.dropFirst(6).makeIterator()
                note = ""
                while let c = source.next() {
                    if c == "\\", let next = source.next() {
                        note.append(next == "r" ? "\r" : next == "0" ? "\0" : next)
                    } else { note.append(c) }
                }
            }
            let kind: Kind = ["fuel","топливо"].contains(category.lowercased()) || volume != nil ? .fuel :
                (["service", "maintenance", "то", "обслуживание"].contains(category.lowercased()) ? .service : .expense)
            var entry = Entry(carID: carID, date: date, kind: kind, category: category, kopecks: money,
                              odometer: Int(km), milliliters: volume, note: note,
                              fullTank: flag(value("is_full_tank","полный_бак")),
                              missedFill: flag(value("missed_previous","пропуск_заправки")))
            entry.fx = fx
            let signature = Signature(entry)
            if seen[signature, default: 0] > 0 { seen[signature, default: 0] -= 1 }
            else { additions.append(entry) }
        }
        try GarageData(cars: [Car(id: carID, name: "Import", currency: currency)], entries: additions).validate()
        rows = additions
        skipped = records.count - 1 - rows.count
    }

    private struct Signature: Hashable {
        let day: Date
        let category: String
        let amount: Int64
        let note: String
        let volume: Int?
        let km: Int?
        let full: Bool
        let missed: Bool
        init(_ row: Entry) {
            day = Calendar.current.startOfDay(for: row.date)
            category = row.category
            amount = row.kopecks
            note = row.note
            volume = row.milliliters
            km = row.odometer
            full = row.fullTank
            missed = row.missedFill
        }
    }

    private static func parse(_ text: String, _ separator: Character) throws -> [[String]] {
        var rows = [[String]]()
        var row = [String]()
        var field = ""
        var quoted = false
        var ended = false
        let invalid = GarageError("Invalid CSV quoting or row size.")
        for c in text + "\n" {
            if quoted {
                if c == "\"" { quoted = false; ended = true } else { field.append(c) }
            } else if c == "\"" && (field.isEmpty || ended) {
                if ended { field.append(c) }
                quoted = true
                ended = false
            } else if c == separator || c.isNewline {
                row.append(field)
                guard row.count <= 128, rows.count <= 10_001 else { throw invalid }
                field = ""
                ended = false
                if c.isNewline {
                    if row != [""] { rows.append(row) }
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
}
