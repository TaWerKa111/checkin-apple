import GarageCore
import SwiftUI
import UniformTypeIdentifiers

private struct JournalDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw GarageError("Не удалось прочитать журнал.") }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct MigrationView: View {
    enum Source: String, CaseIterable, Identifiable {
        case csv = "Check-in CSV"
        case xlsx = "Excel (.xlsx)"
        case fuelio = "Fuelio CSV"
        case lubelogger = "LubeLogger CSV"
        case bank = "Выписка банка"
        case journal = "Журнал Check-in (JSON)"
        var id: String { rawValue }
    }

    let car: Car
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss

    @State private var source: Source = .xlsx
    @State private var dateOrder: MigrationDateOrder = .ymd
    @State private var distanceUnit: DistanceUnit = .km
    @State private var volumeUnit: VolumeUnit = .liters
    @State private var lubeType: LubeLoggerImporter.RecordType = .fuel
    @State private var onlyAutoBank = true

    @State private var choosingFile = false
    @State private var exportingJournal = false
    @State private var exportDoc: JournalDocument?

    @State private var pendingRows: [Entry] = []
    @State private var possibleMatches: [Entry] = []
    @State private var selectedPossible: Set<UUID> = []
    @State private var skippedCount = 0
    @State private var warnings: [String] = []
    @State private var status = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Источник данных для «\(car.name)» (\(car.effectiveCurrency.rawValue))") {
                    Picker("Формат", selection: $source) {
                        ForEach(Source.allCases) { item in Text(item.rawValue).tag(item) }
                    }
                    if source == .fuelio || source == .lubelogger {
                        Picker("Порядок даты", selection: $dateOrder) {
                            ForEach(MigrationDateOrder.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("Пробег в файле", selection: $distanceUnit) {
                            ForEach(DistanceUnit.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("Объём в файле", selection: $volumeUnit) {
                            ForEach(VolumeUnit.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    if source == .lubelogger {
                        Picker("Тип таблицы", selection: $lubeType) {
                            ForEach(LubeLoggerImporter.RecordType.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    if source == .bank {
                        Toggle("Только автомобильные категории и MCC", isOn: $onlyAutoBank)
                    }
                }

                Section("Действия") {
                    Button("Выбрать файл для предпросмотра…", systemImage: "doc.badge.plus") {
                        choosingFile = true
                    }
                    if source == .journal {
                        Button("Экспортировать журнал JSON (SHA-256)…", systemImage: "square.and.arrow.up") {
                            do {
                                let bytes = try OwnerJournalTransfer.export(car: car, entries: garage.data.entries)
                                exportDoc = JournalDocument(bytes)
                                exportingJournal = true
                                status = ""
                            } catch { status = error.localizedDescription }
                        }
                    }
                }

                if !pendingRows.isEmpty || skippedCount > 0 || !possibleMatches.isEmpty {
                    Section("Предпросмотр: новых \(pendingRows.count) · дублей пропущено \(skippedCount)") {
                        ForEach(pendingRows.prefix(8)) { entry in
                            LabeledContent(entry.category, value: car.effectiveCurrency.format(minor: entry.kopecks))
                        }
                        if pendingRows.count > 8 {
                            Text("И ещё \(pendingRows.count - 8) записей…").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                if !possibleMatches.isEmpty {
                    Section("Возможные совпадения (та же дата и сумма)") {
                        ForEach(possibleMatches) { entry in
                            Toggle(isOn: Binding(
                                get: { selectedPossible.contains(entry.id) },
                                set: { if $0 { selectedPossible.insert(entry.id) } else { selectedPossible.remove(entry.id) } }
                            )) {
                                Text("\(entry.date.formatted(date: .abbreviated, time: .omitted)) · \(entry.category) · \(car.effectiveCurrency.format(minor: entry.kopecks))")
                            }
                        }
                    }
                }

                if !warnings.isEmpty {
                    Section("Предупреждения") {
                        ForEach(Array(warnings.prefix(10).enumerated()), id: \.offset) { _, w in
                            Text(w).font(.caption).foregroundStyle(.orange)
                        }
                    }
                }

                if !status.isEmpty {
                    Section { Text(status).foregroundStyle(.secondary) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Импорт и перенос")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Импортировать") { commitImport() }
                        .disabled(pendingRows.isEmpty && selectedPossible.isEmpty)
                }
            }
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: allowedTypes) { result in
                handleImport(result)
            }
            .fileExporter(isPresented: $exportingJournal, document: exportDoc, contentType: .json,
                          defaultFilename: "\(car.name)-journal.json") { result in
                do { _ = try result.get(); status = "Журнал сохранён." }
                catch { status = error.localizedDescription }
            }
            .onChange(of: source) { resetPreview() }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 460)
        #endif
    }

    private var allowedTypes: [UTType] {
        switch source {
        case .xlsx: [UTType(filenameExtension: "xlsx") ?? .data]
        case .journal: [.json]
        default: [.commaSeparatedText, .plainText, .tabSeparatedText]
        }
    }

    private func resetPreview() {
        pendingRows = []; possibleMatches = []; selectedPossible = []; skippedCount = 0; warnings = []; status = ""
    }

    private func handleImport(_ result: Result<URL, Error>) {
        resetPreview()
        do {
            let limit = source == .journal ? 8_388_608 : 5_242_880
            let data = try readFile(result.get(), limit: limit)
            let currency = car.effectiveCurrency
            switch source {
            case .csv:
                let parsed = try ExpenseCSV(file: data, carID: car.id, existing: garage.data.entries, currency: currency)
                pendingRows = parsed.rows
                skippedCount = parsed.skipped
            case .xlsx:
                let parsed = try XLSXImporter.importFile(data, carID: car.id, existing: garage.data.entries, currency: currency)
                pendingRows = parsed.rows
                skippedCount = parsed.skipped
            case .fuelio:
                let parsed = try FuelioImporter.importFile(data, carID: car.id, existing: garage.data.entries,
                                                           options: .init(dateOrder: dateOrder, distanceUnit: distanceUnit,
                                                                          volumeUnit: volumeUnit, currency: currency))
                pendingRows = parsed.rows
                skippedCount = parsed.skipped
                warnings = parsed.warnings
            case .lubelogger:
                let parsed = try LubeLoggerImporter.importFile(data, type: lubeType, carID: car.id, existing: garage.data.entries,
                                                               dateOrder: dateOrder, distanceUnit: distanceUnit,
                                                               volumeUnit: volumeUnit, currency: currency)
                pendingRows = parsed.rows
                skippedCount = parsed.skipped
                warnings = parsed.warnings
            case .bank:
                let parsed = try BankStatementImporter.importFile(data, carID: car.id, existing: garage.data.entries,
                                                                  currency: currency, onlyAutoRelated: onlyAutoBank)
                pendingRows = parsed.rows
                skippedCount = parsed.skipped
                warnings = parsed.warnings
            case .journal:
                let preview = try OwnerJournalTransfer.preview(data, car: car, existing: garage.data.entries)
                pendingRows = preview.newEntries
                possibleMatches = preview.possibleMatches
                skippedCount = preview.exactDuplicates
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private func commitImport() {
        let extras = possibleMatches.filter { selectedPossible.contains($0.id) }
        let additions = pendingRows + extras
        guard !additions.isEmpty else { return }
        do {
            var next = garage.data
            next.entries += additions
            try garage.save(next)
            status = "Импортировано записей: \(additions.count)."
            dismiss()
        } catch {
            status = error.localizedDescription
        }
    }
}
