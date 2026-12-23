import SwiftUI
import UniformTypeIdentifiers
import GarageCore

func readFile(_ url: URL, limit: Int) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
        throw GarageError("Choose a file up to \(limit / 1_048_576) MB.")
    }
    return try Data(contentsOf: url)
}

private struct Archive: FileDocument {
    static let readableContentTypes = [UTType.data]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw GarageError("Cannot read backup.") }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct StoragePanel: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showQuickMenu") private var showQuickMenu = true
    @AppStorage("showWidgetData") private var widget = false
    @AppStorage("garageSpotlight") private var spotlight = false
    @AppStorage("spotlightIssue") private var spotlightIssue = false
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("requireUnlock") private var requireUnlock = false
    @AppStorage("units.distance") private var distanceUnitRaw = DistanceUnit.km.rawValue
    @AppStorage("units.volume") private var volumeUnitRaw = VolumeUnit.liters.rawValue
    @AppStorage("units.economy") private var economyUnitRaw = EconomyUnit.lPer100KM.rawValue
    @State private var recovery = false
    @State private var disconnect = false
    @State private var account: String?
    @State private var confirming = false
    @State private var key = ""
    @State private var archive: Archive?
    @State private var exporting = false
    @State private var importing = false
    @State private var restoreKey = ""
    @State private var status = ""
    private func description(_ payload: Data?) -> String {
        guard let payload else { return "Deleted" }
        if let car = try? JSONDecoder().decode(Car.self, from: payload) { return "\(car.name) · \(car.initialKM) km" }
        if let row = try? JSONDecoder().decode(Entry.self, from: payload) {
            return [row.date.formatted(date: .abbreviated, time: .omitted), row.category, money(row.kopecks),
                    row.odometer.map { "\($0) km" } ?? "", row.note].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return "Unknown entry"
    }
    var body: some View {
        NavigationStack {
            Form {
                #if os(macOS)
                Section("Оформление") {
                    Toggle("Быстрая запись в строке меню", isOn: $showQuickMenu)
                    Picker("Тема", selection: $appearance) {
                        Text("Системная").tag(0)
                        Text("Светлая").tag(1)
                        Text("Тёмная").tag(2)
                    }.pickerStyle(.segmented)
                }
                #endif
                Section("Единицы измерения") {
                    Picker("Расстояние", selection: $distanceUnitRaw) {
                        ForEach(DistanceUnit.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Picker("Объём топлива", selection: $volumeUnitRaw) {
                        ForEach(VolumeUnit.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Picker("Расход топлива", selection: $economyUnitRaw) {
                        ForEach(EconomyUnit.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    let prefs = UnitPreferences(
                        distance: DistanceUnit(rawValue: distanceUnitRaw) ?? .km,
                        volume: VolumeUnit(rawValue: volumeUnitRaw) ?? .liters,
                        economy: EconomyUnit(rawValue: economyUnitRaw) ?? .lPer100KM
                    )
                    Text("Пример: \(prefs.formatDistance(km: 100_000)) · \(prefs.formatVolume(milliliters: 50_000)) · \(prefs.formatEconomy(litersPer100KM: 9.5) ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DADGAccountSection()
                Section("Storage") {
                    Label(garage.cloud ? "Private iCloud sync enabled" : "On this device", systemImage: garage.cloud ? "icloud" : "internaldrive")
                    if let message = garage.syncIssue { Text(message).foregroundStyle(.orange) }
                    #if PRO_ENABLED || CLOUD_ENABLED
                    if garage.data.hasBindings && !garage.cloud {
                        Button("Отключить все привязки Check-in Pro", role: .destructive) { disconnect = true }
                            .confirmationDialog("Отвязать автомобили от сервера?", isPresented: $disconnect, titleVisibility: .visible) {
                                Button("Удалить привязки", role: .destructive) {
                                    do {
                                        #if PRO_ENABLED
                                        try ProView.disconnectAll(garage)
                                        #else
                                        try garage.replaceBindings(nil)
                                        #endif
                                        status = "Привязки удалены."
                                    } catch { status = error.localizedDescription }
                                }
                            } message: {
                                Text("Машины и записи останутся на устройстве и сервере. Связи записей будут утрачены. При повторном подключении возможны дубликаты. Если включить iCloud, туда попадут и импортированные записи.")
                            }
                    }
                    #endif
                    if Garage.supportsCloud {
                        if garage.cloud {
                            Button(garage.syncing ? "Синхронизация…" : "Синхронизировать сейчас",
                                   systemImage: "arrow.triangle.2.circlepath", action: garage.synchronize)
                                .disabled(garage.syncing || garage.loading)
                            if !garage.syncStatus.isEmpty { Text(garage.syncStatus).font(.caption) }
                        }
                        Button(garage.cloud ? "Stop syncing" : "Enable iCloud sync") {
                            Task {
                                do {
                                    account = garage.cloud ? nil : try await GarageStore.currentCloudAccount()
                                    confirming = true
                                } catch { status = error.localizedDescription }
                            }
                        }
                            #if PRO_ENABLED || CLOUD_ENABLED
                            .disabled(garage.loading || (!garage.cloud && garage.data.hasBindings))
                            #endif
                            .confirmationDialog(garage.cloud ? "Keep your local copy and stop syncing? Existing copies stay in iCloud." :
                                "Sync all cars, entries and receipts with your current iCloud account?", isPresented: $confirming, titleVisibility: .visible) {
                                Button("Continue") {
                                    Task {
                                        do {
                                            if !garage.cloud {
                                                guard let account, let store = garage.store else { return }
                                                try await store.authorizeCloud(account: account)
                                            }
                                            await garage.start(cloudRequested: !garage.cloud)
                                            status = garage.failure ?? ""
                                        } catch { status = error.localizedDescription }
                                    }
                                }
                            }
                    } else {
                        Text("iCloud requires the CloudKit-signed build. This build stores your garage locally.").foregroundStyle(.secondary)
                    }
                }
                ForEach(garage.conflicts) { conflict in
                    Section("Both devices edited this record") {
                        ForEach([false, true], id: \.self) { remote in
                            let payload = remote ? conflict.remote : conflict.local
                            VStack(alignment: .leading, spacing: 6) {
                                Text(description(payload))
                                Button(remote ? "Keep iCloud version" : "Keep this device’s version") {
                                    do { try garage.store?.resolve(conflict, useRemote: remote) }
                                    catch { status = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
                Section("Privacy") {
                    Toggle("Искать записи в Spotlight", isOn: $spotlight)
                        .disabled(requireUnlock)
                        .onChange(of: spotlight) { Spotlight.shared.refresh(garage.data) }
                    Text("Категории записей, названия документов и гарантий и их даты будут видны в системном поиске. При включении блокировки индекс удаляется.")
                        .font(.caption).foregroundStyle(.secondary)
                    if spotlightIssue {
                        Button("Повторить обновление Spotlight") { Spotlight.shared.refresh(garage.data) }
                    }
                    #if CLOUD_ENABLED
                    Toggle("Показывать сводку в виджете", isOn: $widget)
                        .disabled(requireUnlock)
                        .onChange(of: widget) { WidgetPublisher.update(garage.car, data: garage.data) }
                    Text("Фото и название выбранного автомобиля, пробег, затраты и ближайшее ТО будут видны вне приложения. При блокировке сводка отключается.")
                        .font(.caption).foregroundStyle(.secondary)
                    #endif
                    Button(requireUnlock ? "Turn off app lock" : "Require device authentication") {
                        Task {
                            do {
                                if try await authenticate() {
                                    requireUnlock.toggle()
                                    if requireUnlock {
                                        #if os(iOS)
                                        UserDefaults.standard.set(false, forKey: "trip.showCost")
                                        TripActivity.refresh(garage.data)
                                        #endif
                                        spotlight = false
                                        Spotlight.shared.refresh(GarageData())
                                    }
                                    #if CLOUD_ENABLED
                                    if requireUnlock {
                                        widget = false
                                        WidgetPublisher.update(nil, data: GarageData())
                                    }
                                    #endif
                                }
                            } catch { status = error.localizedDescription }
                        }
                    }
                }
                Section("История и восстановление") {
                    Button("Корзина и автоматические копии", systemImage: "clock.arrow.circlepath") { recovery = true }
                        .sheet(isPresented: $recovery) { RecoveryView() }
                }
                Section("Encrypted backup") {
                    Button("Prepare backup", systemImage: "lock.doc") {
                        do {
                            let result = try Backup.create(garage.data)
                            archive = Archive(result.data)
                            key = result.key
                            status = ""
                        } catch { status = error.localizedDescription }
                    }.disabled(garage.data.cars.isEmpty)
                    if archive != nil {
                        Text("Save this recovery key separately before exporting. It cannot be recovered.")
                        Text(key).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Button("Save backup…") { exporting = true }
                    }
                }
                Section("Restore") {
                    if garage.data.cars.isEmpty && !garage.cloud {
                        SecureField("Recovery key", text: $restoreKey)
                        Button("Choose backup…") { importing = true }.disabled(restoreKey.isEmpty)
                    } else {
                        Text("Restore is available in an empty local garage to prevent overwriting records.").foregroundStyle(.secondary)
                    }
                }
                if !status.isEmpty { Text(status) }
            }
            .formStyle(.grouped)
            .navigationTitle("Storage and backups")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: archive, contentType: .data, defaultFilename: "CheckIn.garage") { result in
                do { _ = try result.get(); status = "Backup saved." } catch { status = error.localizedDescription }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                do {
                    guard garage.data.cars.isEmpty, !garage.cloud else { throw GarageError("Garage must be empty.") }
                    let file = try readFile(result.get(), limit: Backup.maximumBytes)
                    guard let store = garage.store else { throw GarageError("Гараж недоступен.") }
                    try garage.restoreArchive(Backup.open(file, key: restoreKey), to: store)
                    dismiss()
                } catch { status = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 510)
        #endif
    }
}

struct ImportPanel: View {
    let car: Car
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var file: Data?
    @State private var preview: ExpenseCSV?
    @State private var message = ""
    var body: some View {
        NavigationStack {
            Form {
                Section(car.name) {
                    Text("Import expense dates, categories, amounts, fuel, mileage and notes. Month-only dates use the first day. Links and item details stay in the original export.")
                    Button("Choose Check-in CSV…") { choosing = true }
                }
                if let preview {
                    Section("\(preview.rows.count) new · \(preview.skipped) identical rows skipped") {
                        ForEach(preview.rows.prefix(8)) { entry in
                            LabeledContent(entry.category, value: money(entry.kopecks, currency: car.effectiveCurrency))
                        }
                    }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle("Import expenses")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        guard let file else { return }
                        do {
                            var data = garage.data
                            data.entries += try ExpenseCSV(file: file, carID: car.id, existing: data.entries, currency: car.effectiveCurrency).rows
                            try garage.save(data)
                            dismiss()
                        } catch { message = error.localizedDescription }
                    }.disabled(preview?.rows.isEmpty != false)
                }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText,.plainText]) { result in
                preview = nil
                do {
                    let input = try readFile(result.get(), limit: 5_242_880)
                    preview = try ExpenseCSV(file: input, carID: car.id, existing: garage.data.entries, currency: car.effectiveCurrency)
                    file = input
                    message = ""
                } catch { message = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 440)
        #endif
    }
}
