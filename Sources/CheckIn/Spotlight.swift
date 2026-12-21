import CoreSpotlight
import SwiftUI
import GarageCore

@MainActor final class Spotlight {
    static let shared = Spotlight()
    static var allowed: Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: "garageSpotlight") && !defaults.bool(forKey: "requireUnlock")
    }
    private let domain = "tech.dadg.CheckIn.journal"
    private var pending: GarageData?
    private var running = false
    private var previous: [String: GarageSearch]?

    func refresh(_ data: GarageData) {
        guard !CommandLine.arguments.contains("--visual-check") else { return }
        if !Self.allowed && !running && previous?.isEmpty == true { return }
        pending = Self.allowed ? data : GarageData()
        guard !running else { return }
        running = true
        Task {
            defer { running = false }
            while let snapshot = pending {
                pending = nil
                let index = CSSearchableIndex.default()
                do {
                    if previous == nil || !Self.allowed {
                        try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                        previous = [:]
                    }
                    guard Self.allowed else {
                        UserDefaults.standard.removeObject(forKey: "spotlightIssue")
                        continue
                    }
                    let rows = await Task.detached(priority: .utility) { GarageSearch.items(snapshot) }.value
                    guard pending == nil, Self.allowed else { continue }
                    let current = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
                    let old = previous ?? [:]
                    let removed = old.keys.filter { current[$0] == nil }
                    if !removed.isEmpty { try await index.deleteSearchableItems(withIdentifiers: removed) }
                    let changes = current.values.filter { old[$0.id] != $0 }
                    for start in stride(from: 0, to: changes.count, by: 200) {
                        guard Self.allowed else { break }
                        let items = changes[start..<min(start + 200, changes.count)].map { row in
                            let attributes = CSSearchableItemAttributeSet(contentType: .text)
                            attributes.title = row.title
                            attributes.contentCreationDate = row.date
                            attributes.contentDescription = row.date?.formatted(date: .long, time: .omitted)
                            return CSSearchableItem(uniqueIdentifier: row.id, domainIdentifier: domain, attributeSet: attributes)
                        }
                        try await index.indexSearchableItems(items)
                    }
                    previous = current
                } catch {
                    previous = nil
                    if !Self.allowed {
                        try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                    }
                    UserDefaults.standard.set(true, forKey: "spotlightIssue")
                    continue
                }
                UserDefaults.standard.removeObject(forKey: "spotlightIssue")
            }
        }
    }
}

private struct SearchResult: Identifiable { let id: String }

struct SearchRouting: ViewModifier {
    let garage: Garage
    @State private var result: SearchResult?

    func body(content: Content) -> some View {
        content.onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard Spotlight.allowed, let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
            result = SearchResult(id: id)
        }
        .sheet(item: $result) { target in
            NavigationStack {
                Group {
                    if garage.loading || garage.store == nil {
                        ProgressView()
                    } else if let entry = garage.data.entries.first(where: { GarageSearch.entryID($0) == target.id }),
                              let car = garage.data.cars.first(where: { $0.id == entry.carID }) {
                        Form {
                            Text(car.name).font(.headline)
                            Text(entry.category)
                            Text(entry.date.formatted(date: .long, time: .omitted))
                            if entry.kopecks != 0 { Text(money(entry.kopecks)) }
                            if let km = entry.odometer { Text("\(km.formatted()) км") }
                            if !entry.note.isEmpty { Text(entry.note) }
                        }.formStyle(.grouped)
                    } else if let car = garage.data.cars.first(where: { car in
                        car.passport?.records.contains { GarageSearch.documentID(car: car, record: $0) == target.id } == true
                    }) {
                        PassportView(car: car)
                    } else {
                        ContentUnavailableView("Запись недоступна", systemImage: "magnifyingglass")
                    }
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { result = nil } } }
            }
            #if os(macOS)
            .frame(width: 540, height: 500)
            #endif
        }
    }
}
