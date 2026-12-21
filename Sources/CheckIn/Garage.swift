import SwiftUI
import GarageCore

@MainActor @Observable
final class Garage {
    private(set) var data = GarageData() {
        didSet {
            updateSummary()
            if !isPreview { MaintenanceNotifications.refresh(data) }
        }
    }
    #if os(macOS)
    private(set) var rows: [Entry] = []
    private(set) var report: Report?
    #endif
    private(set) var store: GarageStore?
    private(set) var cloud = false
    private(set) var loading = false
    private var syncTask: Task<Void, Never>?
    var syncing: Bool { syncTask != nil }
    private(set) var syncStatus = ""

    func synchronize() {
        guard let store, cloud, !loading, !syncing else { return }
        syncStatus = ""
        syncTask = Task { [weak self] in
            defer { self?.syncTask = nil }
            do {
                let pending = try await store.syncNow()
                guard let self, self.store === store, !Task.isCancelled else { return }
                syncStatus = pending == 0 && conflicts.isEmpty
                    ? "Проверено в " + Date.now.formatted(date: .omitted, time: .shortened)
                    : "Ожидают отправки: \(pending). Конфликты: \(conflicts.count)."
            } catch {
                if !Task.isCancelled { self?.syncStatus = error.localizedDescription }
            }
        }
    }

    var pendingCapture: String?
    var pendingReceipt: Data?
    @ObservationIgnored weak var undoManager: UndoManager?
    private var isPreview = false
    var failure: String?
    var syncIssue: String?
    var conflicts = [GarageConflict]()
    var selection: UUID? {
        didSet { if selection != oldValue { updateSummary() } }
    }

    private func updateSummary() {
        #if CLOUD_ENABLED
        if !isPreview { WidgetPublisher.update(car, data: data) }
        #endif
        #if os(macOS)
        guard let car else { rows = []; report = nil; return }
        rows = data.entries.filter { $0.carID == car.id }.sorted { $0.date > $1.date }
        report = Report(car: car, entries: rows)
        #endif
    }
    #if CLOUD_ENABLED
    static let supportsCloud = true
    #else
    static let supportsCloud = false
    #endif
    var car: Car? { data.cars.first { $0.id == selection } }

    #if DEBUG && os(macOS)
    func preview(store: GarageStore, data: GarageData) {
        isPreview = true
        self.store = store
        self.data = data
        selectIfNeeded()
    }
    #endif

    func start(cloudRequested: Bool? = nil) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        #if DEBUG && os(macOS)
        if CommandLine.arguments.contains("--visual-check") { return }
        #endif
        let requested = cloudRequested ?? UserDefaults.standard.bool(forKey: "sync")
        var directory = URL.applicationSupportDirectory.appending(path: "tech.dadg.CheckIn")
        undoManager?.removeAllActions(withTarget: self)
        failure = nil
        if cloudRequested == false { UserDefaults.standard.set(false, forKey: "sync") }
        store?.onChange = nil
        let manual = syncTask
        manual?.cancel()
        await store?.stopCloud()
        await manual?.value
        syncStatus = ""
        syncIssue = nil
        cloud = false
        store = nil
        do {
            #if os(iOS)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
            #endif
            let next = try await GarageStore(directory: directory, cloud: Self.supportsCloud && requested)
            data = try next.load()
            conflicts = try next.conflicts()
            store = next
            cloud = Self.supportsCloud && requested
            if cloudRequested != nil { UserDefaults.standard.set(cloud, forKey: "sync") }
            syncIssue = next.syncError?.localizedDescription
            next.onChange = { [weak self] in self?.refresh() }
            selectIfNeeded()
        } catch { failure = error.localizedDescription }
    }

    private func selectIfNeeded() {
        if car == nil { selection = data.cars.first?.id }
    }

    private func refresh() {
        guard let store else { return }
        syncIssue = store.syncError?.localizedDescription
        do {
            let snapshot = try store.load()
            if snapshot != data {
                undoManager?.removeAllActions(withTarget: self)
                data = snapshot
            }
            conflicts = try store.conflicts()
            selectIfNeeded()
        } catch { failure = error.localizedDescription }
    }

    func save(_ updated: GarageData) throws {
        guard let store, !loading else { throw GarageError("Garage is still opening.") }
        try updated.validate()
        let before = data
        let priorSelection = selection
        try store.save(updated)
        conflicts = try store.conflicts()
        data = updated
        selectIfNeeded()
        guard before != updated else { return }
        undoManager?.registerUndo(withTarget: self) { garage in
            MainActor.assumeIsolated {
                guard garage.data == updated else { return }
                do {
                    try garage.save(before)
                    garage.selection = priorSelection
                    garage.selectIfNeeded()
                } catch { garage.failure = error.localizedDescription }
            }
        }
        undoManager?.setActionName("изменение гаража")
    }
}

extension Kind {
    var label: String {
        switch self {
        case .fuel: "Топливо"
        case .service: "Сервис"
        case .expense: "Расход"
        case .mileage: "Пробег"
        }
    }
    var icon: String {
        switch self {
        case .fuel: "fuelpump.fill"
        case .service: "wrench.and.screwdriver.fill"
        case .expense: "creditcard.fill"
        case .mileage: "gauge.with.dots.needle.50percent"
        }
    }
    var color: Color {
        switch self {
        case .fuel: .teal
        case .service: .orange
        case .expense: .blue
        case .mileage: .indigo
        }
    }
}

func money(_ value: Int64) -> String {
    (Decimal(value) / 100).formatted(.currency(code: "RUB").precision(.fractionLength(value % 100 == 0 ? 0 : 2)))
}
