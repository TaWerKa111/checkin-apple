import GarageCore
import SwiftUI
import UniformTypeIdentifiers

private struct RecoveryDocument: FileDocument {
    static let readableContentTypes = [UTType.data]
    let data: Data

    init(_ data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= Backup.maximumBytes else {
            throw GarageError("Не удалось прочитать архив.")
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct RecoveryView: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("requireUnlock") private var requireUnlock = false
    @State private var journal: RecoveryJournal?
    @State private var backups: [RecoveryBackup] = []
    @State private var work: Task<Void, Never>?
    @State private var status: String?
    @State private var visible = false
    @State private var pendingTrash: RecoveryTrashItem?
    @State private var pendingBackup: RecoveryBackup?
    @State private var archive: RecoveryDocument?
    @State private var exportKey = ""
    @State private var restoreKey = ""
    @State private var exporting = false
    @State private var importing = false

    private var canRestore: Bool {
        garage.store != nil && !garage.cloud && !garage.loading && garage.data.cars.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                backupSection
                restoreSection
                trashSection
                historySection
                if let status { Text(status).font(.callout) }
            }
            .formStyle(.grouped)
            .navigationTitle("Восстановление")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if work != nil { ProgressView().controlSize(.small).padding() }
            }
            .fileExporter(isPresented: $exporting, document: archive, contentType: .data,
                          defaultFilename: "CheckIn.garage") { result in
                if case .failure(let error) = result { status = error.localizedDescription }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                guard visible, canRestore, let store = garage.store else { return }
                let key = restoreKey
                restoreKey = ""
                run {
                    let url = try result.get()
                    let restored = try await Task.detached(priority: .userInitiated) {
                        try RecoveryBackups.open(RecoveryBackups.read(url), key: key)
                    }.value
                    try Task.checkCancellation()
                    try garage.restoreArchive(restored, to: store)
                    status = "Гараж восстановлен."
                    try await reload()
                }
            }
            .confirmationDialog("Вернуть запись в журнал?", isPresented: Binding(
                get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }
            ), titleVisibility: .visible, presenting: pendingTrash) { item in
                Button("Восстановить запись") {
                    run {
                        try garage.restoreTrash(item.id)
                        status = "Запись восстановлена."
                        try await reload()
                    }
                }
            }
            .confirmationDialog("Восстановить гараж из этой копии?", isPresented: Binding(
                get: { pendingBackup != nil }, set: { if !$0 { pendingBackup = nil } }
            ), titleVisibility: .visible, presenting: pendingBackup) { backup in
                Button("Восстановить гараж") {
                    guard canRestore, let store = garage.store, let storage = garage.recoveryBackups else { return }
                    run {
                        let restored = try await storage.restore(backup.id)
                        try Task.checkCancellation()
                        try garage.restoreArchive(restored, to: store)
                        status = "Гараж восстановлен."
                        try await reload()
                    }
                }
            }
            .onAppear {
                visible = true
                run { try await reload() }
            }
            .task(id: garage.recoveryBackupUpdate) {
                do {
                    let listed = try await garage.recoveryBackups?.list() ?? []
                    try Task.checkCancellation()
                    backups = listed
                } catch {
                    if !Task.isCancelled { status = error.localizedDescription }
                }
            }
            .onDisappear {
                visible = false
                clearSensitiveState()
            }
            .onChange(of: phase) { _, phase in
                if phase == .background && requireUnlock { clearSensitiveState() }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 540)
        #endif
    }

    private var backupSection: some View {
        Section("Резервные копии") {
            Toggle("Автоматические копии на этом устройстве", isOn: Binding(
                get: { garage.automaticBackups }, set: { garage.setAutomaticBackups($0) }
            ))
            .disabled(garage.recoveryBackups == nil || work != nil)
            Text("Копия создаётся до одного раза в день, пока приложение открыто. Хранятся до 7 копий за последние 30 дней, всего до 1 ГБ.")
                .font(.caption).foregroundStyle(.secondary)
            if let issue = garage.recoveryBackupIssue { Text(issue).foregroundStyle(.secondary) }
            ForEach(backups) { backup in
                VStack(alignment: .leading, spacing: 6) {
                    Text(backup.date.formatted(date: .abbreviated, time: .shortened))
                    Button("Подготовить к экспорту", systemImage: "square.and.arrow.up") {
                        guard let storage = garage.recoveryBackups else { return }
                        run {
                            let result = try await storage.export(backup.id)
                            try Task.checkCancellation()
                            archive = RecoveryDocument(result.data)
                            exportKey = result.key
                        }
                    }
                    if canRestore {
                        Button("Восстановить эту копию", systemImage: "arrow.counterclockwise") {
                            pendingBackup = backup
                        }
                    }
                }
                .buttonStyle(.borderless)
                .disabled(work != nil)
            }
            Button("Обновить список", systemImage: "arrow.clockwise") {
                run { try await reload() }
            }.disabled(work != nil)
            Button("Создать копию для экспорта", systemImage: "lock.doc") {
                let snapshot = garage.data
                run {
                    let result = try await Task.detached(priority: .userInitiated) {
                        try Backup.create(snapshot)
                    }.value
                    try Task.checkCancellation()
                    archive = RecoveryDocument(result.data)
                    exportKey = result.key
                }
            }.disabled(work != nil || garage.data.cars.isEmpty)
            if archive != nil {
                Text("Сохраните ключ отдельно от файла. У каждой копии свой ключ.")
                    .font(.caption).foregroundStyle(.secondary)
                Text(exportKey).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .privacySensitive()
                Button("Сохранить файл…") { exporting = true }
                Button("Скрыть ключ") {
                    exportKey = ""
                    archive = nil
                }
            }
        }
    }

    private var restoreSection: some View {
        Section("Восстановление из файла") {
            if canRestore {
                SecureField("Ключ восстановления", text: $restoreKey)
                Button("Выбрать архив…", systemImage: "folder") { importing = true }
                    .disabled(restoreKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || work != nil)
            } else {
                Text("Восстановление архива доступно в пустом локальном гараже.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var trashSection: some View {
        Section("Корзина") {
            if journal?.trash.isEmpty != false {
                Text("Нет записей в корзине.").foregroundStyle(.secondary)
            } else {
                Text("Записи хранятся до 30 дней. Восстановление доступно при отключённом iCloud.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(journal?.trash ?? []) { item in
                let car = garage.data.cars.first { $0.id == item.carID }
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.category)
                    Text("\(item.date.formatted(date: .abbreviated, time: .omitted)) · \(car?.name ?? "Автомобиль отсутствует")")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Восстановить запись", systemImage: "arrow.uturn.backward") {
                        pendingTrash = item
                    }.disabled(garage.cloud || garage.loading || car == nil || work != nil)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private var historySection: some View {
        Section("История изменений на этом устройстве") {
            if journal?.changes.isEmpty != false {
                Text("Изменений пока нет.").foregroundStyle(.secondary)
            }
            ForEach(journal?.changes ?? []) { change in
                VStack(alignment: .leading, spacing: 4) {
                    Text(change.date.formatted(date: .abbreviated, time: .shortened))
                    if change.carsChanged { Text("Обновлён гараж").foregroundStyle(.secondary) }
                    if change.added + change.edited + change.deleted > 0 {
                        Text("Добавлено: \(change.added) · Изменено: \(change.edited) · Удалено: \(change.deleted)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard work == nil, visible else { return }
        status = nil
        work = Task {
            defer { if !Task.isCancelled { work = nil } }
            do { try await action() }
            catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }

    private func reload() async throws {
        journal = try garage.store?.recoveryJournal()
        let listed = try await garage.recoveryBackups?.list() ?? []
        try Task.checkCancellation()
        backups = listed
    }

    private func clearSensitiveState() {
        work?.cancel()
        work = nil
        archive = nil
        exportKey = ""
        restoreKey = ""
        pendingBackup = nil
        pendingTrash = nil
    }
}
