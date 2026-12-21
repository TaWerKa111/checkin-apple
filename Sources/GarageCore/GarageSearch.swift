import Foundation

/// Only this projection may leave the garage for the system search index.
public struct GarageSearch: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let date: Date?

    public static func items(_ data: GarageData) -> [Self] {
        var result = data.entries.map { row in
            let kind = switch row.kind {
            case .fuel: "Заправка"
            case .expense: "Расход"
            case .service: "Сервис"
            case .mileage: "Пробег"
            }
            let title = row.category.isEmpty || row.category == kind ? kind : "\(kind) · \(row.category.prefix(100))"
            return Self(id: entryID(row), title: title, date: row.date)
        }
        for car in data.cars {
            for item in car.passport?.records ?? [] where item.kind == .document || item.kind == .warranty {
                let kind = item.kind == .document ? "Документ" : "Гарантия"
                result.append(Self(id: documentID(car: car, record: item), title: "\(kind) · \(item.title.prefix(100))",
                                   date: item.day?.date()))
            }
        }
        return result
    }

    public static func entryID(_ row: Entry) -> String { "entry.\(row.carID).\(row.id)" }
    public static func documentID(car: Car, record: PassportRecord) -> String { "document.\(car.id).\(record.id)" }
}
