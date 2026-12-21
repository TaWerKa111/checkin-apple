import Foundation

public enum FinanceIntent: Sendable {
    case ownership, lastPlugs, summerService, spendingChange, unsupported

    public init(question: String) {
        let text = question.lowercased().replacingOccurrences(of: "ё", with: "е")
        let words = text.split { !$0.isLetter && !$0.isNumber }
        func has(_ stem: String) -> Bool { words.contains { $0.hasPrefix(stem) } }

        guard !words.contains(where: { $0.allSatisfy(\.isNumber) }),
              !text.contains("другой машин"), !text.contains("другого авто"),
              !text.contains("в этом месяце"), !text.contains("на этой неделе") else {
            self = .unsupported
            return
        }

        var matches: [Self] = []
        if has("покуп") && (has("после") || words.contains("с")) &&
            (has("сколько") || has("расход") || has("потрат") || has("затрат")) {
            matches.append(.ownership)
        }
        if has("свеч") && (has("когда") || has("последн")) { matches.append(.lastPlugs) }
        if (has("летом") || has("летн") || has("лето") || has("лету")) &&
            (has("то") || has("сервис") || has("обслуж") || has("работ") || has("план") || has("предсто")) {
            matches.append(.summerService)
        }
        if (has("почему") || has("из") || has("отчего")) &&
            (has("дорож") || has("дорог") || has("вырос") || text.contains("трачу больше")) {
            matches.append(.spendingChange)
        }
        self = matches.count == 1 ? matches[0] : .unsupported
    }

    public func answer(from finance: Finance, purchaseDate: Date?) -> String {
        switch self {
        case .ownership:
            guard let purchaseDate else {
                return "Укажите дату покупки в разделе «Финансы», чтобы посчитать расходы с этого дня."
            }
            let rows = finance.expenses(since: purchaseDate)
            guard let first = rows.first, let last = rows.last else {
                return "В журнале нет расходов с даты покупки \(Self.date(purchaseDate))."
            }
            return "С даты покупки \(Self.date(purchaseDate)) в журнале учтено \(Self.money(Finance.total(rows))). Период записей: \(Self.date(first.date)) – \(Self.date(last.date))."
        case .lastPlugs:
            guard let record = finance.lastPlugs() else { return "В журнале нет записи о свечах." }
            let km = record.odometer.map { ", пробег \($0.formatted(.number.locale(Self.locale))) км" } ?? ""
            return "Последняя запись о свечах — \(Self.date(record.date))\(km). Запись: \(record.category)."
        case .summerService:
            guard let summer = finance.summerReserves() else { return "Не удалось определить летний период." }
            let year = summer.period.start.formatted(.dateTime.year().locale(Self.locale))
            guard !summer.items.isEmpty else {
                return "На лето \(year) в журнале нет предстоящих работ с датой или прогнозом по пробегу."
            }
            let lines = summer.items.compactMap { item -> String? in
                guard let due = item.dueDate else { return nil }
                let date = Self.date(due) + (item.isMileageForecast ? " (прогноз по пробегу)" : "")
                return "\(date) — \(item.category), \(item.rubles.map(Self.money) ?? "без оценки")"
            }
            return "Предстоящие сроки на лето \(year):\n" + lines.joined(separator: "\n")
        case .spendingChange:
            guard let change = finance.change else {
                return "Для сравнения нужны записи о расходах за два последних завершённых месяца."
            }
            let periods = "\(Self.month(change.previous.start)): \(Self.money(change.previousRubles)); \(Self.month(change.recent.start)): \(Self.money(change.recentRubles))."
            guard change.difference > 0 else { return periods + " По журналу расходы за этот период не выросли." }
            let drivers = [Kind.fuel, .service, .expense]
                .compactMap { kind in change.byKind[kind].map { (kind, $0) } }
                .filter { $0.1 > 0 }
                .sorted { $0.1 > $1.1 }
                .map { "\(Self.kindName($0.0)) +\(Self.money($0.1))" }
            return periods + " Рост на \(Self.money(change.difference)). Выросли статьи: " + drivers.joined(separator: ", ") + "."
        case .unsupported:
            return "Могу ответить о расходах с покупки, последней записи о свечах, летнем обслуживании и изменении расходов за два последних завершённых месяца."
        }
    }

    private static func kindName(_ kind: Kind) -> String {
        switch kind {
        case .fuel: "топливо"
        case .service: "сервис"
        case .expense: "прочие расходы"
        case .mileage: "пробег"
        }
    }

    private static let locale = Locale(identifier: "ru_RU")

    public static func money(_ rubles: Decimal) -> String {
        rubles.formatted(.currency(code: "RUB").locale(locale))
    }

    public static func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
    }

    public static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year().locale(locale))
    }
}
