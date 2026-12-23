import SwiftUI
import GarageCore

@MainActor @Observable
final class Garage {
    private(set) var generation = UUID()
    private(set) var data = GarageData() {
        didSet {
            generation = UUID()
            updateSummary()
            if !isPreview {
                MaintenanceNotifications.refresh(data)
                Spotlight.shared.refresh(data)
                #if os(iOS)
                TripActivity.refresh(data)
                #endif
            }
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

    @ObservationIgnored var proTask: Task<Void, Never>?
    var pendingCapture: String?
    var pendingReceipt: Data?
    @ObservationIgnored weak var undoManager: UndoManager?
    private var isPreview = false
    private(set) var recoveryBackups: RecoveryBackups?
    private(set) var recoveryBackupIssue: String?
    private(set) var recoveryBackupUpdate = UUID()
    private(set) var automaticBackups = UserDefaults.standard.bool(forKey: "recoveryAutomaticBackups")
    @ObservationIgnored private var recoveryTimer: Task<Void, Never>?
    @ObservationIgnored private var recoveryCapture: Task<Void, Never>?
    @ObservationIgnored private var recoveryGeneration = UUID()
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
        stopRecoveryBackups()
        recoveryBackups = nil
        var requested = cloudRequested ?? UserDefaults.standard.bool(forKey: "sync")
        #if PRO_ENABLED || CLOUD_ENABLED
        if requested && data.hasBindings {
            requested = false
            UserDefaults.standard.set(false, forKey: "sync")
        }
        #endif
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
            if !isPreview {
                recoveryBackups = RecoveryBackups(directory: directory.appending(path: "Recovery"), keys: RecoveryKeychain())
                startRecoveryBackups()
            }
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
                scheduleRecoveryBackup()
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
        if isPreview {
            try store.save(updated)
        } else {
            try store.saveWithRecovery(updated, replacing: before)
        }
        data = updated
        scheduleRecoveryBackup()
        conflicts = try store.conflicts()
        selectIfNeeded()
        if before.proJournals != updated.proJournals {
            undoManager?.removeAllActions(withTarget: self)
            return
        }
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

    func replaceBindings(_ journals: [ProJournal]?) throws {
        guard let store, !loading, !cloud else { throw GarageError("Для Pro нужен локальный гараж.") }
        var next = data
        next.proJournals = journals
        try next.validate()
        try store.save(next)
        undoManager?.removeAllActions(withTarget: self)
        data = next
        scheduleRecoveryBackup()
    }

    func setAutomaticBackups(_ enabled: Bool) {
        guard recoveryBackups != nil else { return }
        automaticBackups = enabled
        UserDefaults.standard.set(enabled, forKey: "recoveryAutomaticBackups")
        stopRecoveryBackups()
        startRecoveryBackups()
    }

    func restoreTrash(_ id: UUID) throws {
        guard let store, !cloud, !loading, !isPreview else {
            throw GarageError("Корзину можно восстановить только в локальном гараже.")
        }
        // Re-read before the candidate is constructed so the restore keeps all current records.
        data = try store.load()
        try save(store.recoveryRestoreCandidate(id))
    }

    func restoreArchive(_ restored: GarageData, to expectedStore: GarageStore) throws {
        guard store === expectedStore, !cloud, !loading, !isPreview else {
            throw GarageError("Откройте пустой локальный гараж для восстановления архива.")
        }
        let current = try expectedStore.load()
        guard current.cars.isEmpty, current.entries.isEmpty else {
            throw GarageError("Для восстановления архива нужен пустой локальный гараж.")
        }
        data = current
        try save(restored)
    }

    private func startRecoveryBackups() {
        guard recoveryBackups != nil else { return }
        maintainRecovery()
        recoveryTimer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
                guard let self else { return }
                self.maintainRecovery()
            }
        }
    }

    private func maintainRecovery() {
        _ = try? store?.recoveryJournal()
        scheduleRecoveryBackup(maintain: true)
    }

    private func stopRecoveryBackups() {
        recoveryGeneration = UUID()
        recoveryTimer?.cancel()
        recoveryTimer = nil
        recoveryCapture?.cancel()
        recoveryCapture = nil
        recoveryBackupIssue = nil
    }

    private func scheduleRecoveryBackup(maintain: Bool = false) {
        guard let backups = recoveryBackups, recoveryCapture == nil, !isPreview,
              automaticBackups || maintain else { return }
        let snapshot = data
        let enabled = automaticBackups
        let generation = recoveryGeneration
        recoveryCapture = Task { [weak self] in
            var issue: String?
            do {
                if enabled { try await backups.captureIfDue(snapshot) }
                else { _ = try await backups.list() }
            } catch {
                issue = error.localizedDescription
            }
            guard let self, self.recoveryGeneration == generation, !Task.isCancelled else { return }
            self.recoveryCapture = nil
            self.recoveryBackupIssue = issue
            self.recoveryBackupUpdate = UUID()
            if enabled, issue == nil, self.data != snapshot { self.scheduleRecoveryBackup() }
        }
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

func currentUnitPreferences() -> UnitPreferences {
    let defaults = UserDefaults.standard
    let distance = DistanceUnit(rawValue: defaults.string(forKey: "units.distance") ?? "") ?? .km
    let volume = VolumeUnit(rawValue: defaults.string(forKey: "units.volume") ?? "") ?? .liters
    let economy = EconomyUnit(rawValue: defaults.string(forKey: "units.economy") ?? "") ?? .lPer100KM
    return UnitPreferences(distance: distance, volume: volume, economy: economy)
}

func money(_ value: Int64, currency: LedgerCurrency = .rub) -> String {
    currency.format(minor: value)
}
