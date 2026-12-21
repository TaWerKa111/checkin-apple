import OSLog
import SwiftUI
import UserNotifications
import GarageCore

struct MaintenanceView: View {
    @Environment(Garage.self) private var garage
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(MaintenanceNotifications.preferenceKey) private var remindersEnabled = false
    @State private var requestingPermission = false
    @State private var permissionMessage: String?
    @State private var editor: EditRequest?

    private struct EditRequest: Identifiable {
        let entry: Entry
        let isNew: Bool
        var id: UUID { entry.id }
    }

    let car: Car

    var body: some View {
        let maintenance = Maintenance(car: car, entries: garage.data.entries)
        VStack(alignment: .leading, spacing: 20) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Обслуживание").font(.title2.bold())
                    Spacer()
                    addButton
                }
                VStack(alignment: .leading) {
                    Text("Обслуживание").font(.title2.bold())
                    addButton
                }
            }
            panel("Ближайшие сроки", icon: "calendar") {
                if maintenance.deadlines.isEmpty {
                    Text("Добавьте дату или пробег следующего обслуживания.").foregroundStyle(.secondary)
                } else {
                    ForEach(maintenance.deadlines) { deadline in
                        record(deadline.entry) {
                            deadlineDetails(deadline)
                        }
                    }
                }
            }
            panel("Расходы на 90 дней", icon: "chart.bar") {
                Text(rubles(maintenance.forecastKopecks)).font(.title2.monospacedDigit())
                Text("Сумма включает просроченные работы. Прогноз по пробегу учитывает недавние показания одометра.")
                    .font(.footnote).foregroundStyle(.secondary)
                if maintenance.unpricedForecastCount > 0 {
                    Text("Позиций без оценки: \(maintenance.unpricedForecastCount)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            panel("Шины", icon: "tire") {
                if let fitted = maintenance.fittedTires, let type = fitted.maintenanceType {
                    Text("Установлены: \(type.label)")
                }
                history(maintenance.tireHistory, empty: "Добавьте запись о смене шин.")
            }
            panel("Документы", icon: "doc.text") {
                if maintenance.documents.isEmpty {
                    Text("Добавьте страховку, техосмотр или другой документ.").foregroundStyle(.secondary)
                }
                ForEach(maintenance.documents) { entry in
                    record(entry) {
                        if let due = entry.dueDate?.date() {
                            Text("Действует до \(formattedDate(due))")
                        } else {
                            Text("Срок не указан")
                        }
                    }
                }
            }
            panel("История работ", icon: "wrench.and.screwdriver") {
                DisclosureGroup("Замена компонентов") {
                    history(maintenance.replacements, empty: "Записей пока нет.")
                }
                DisclosureGroup("Обслуживание") {
                    history(maintenance.serviceHistory, empty: "Записей пока нет.")
                }
            }
            panel("Напоминания", icon: "bell") {
                Toggle("На этом устройстве", isOn: Binding(get: { remindersEnabled }, set: setReminders))
                    .disabled(requestingPermission)
                Text("Уведомления приходят за 7 дней и в день наступления срока. На экране блокировки показывается только общее напоминание.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let permissionMessage {
                    Text(permissionMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $editor) { request in
            MaintenanceEditor(entry: request.entry, original: request.isNew ? nil : request.entry)
        }
        .task { await syncReminders() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await syncReminders() } }
        }
    }

    private var addButton: some View {
        Menu {
            ForEach(MaintenanceType.allCases, id: \.self) { type in
                Button(type.label) {
                    var entry = Entry(carID: car.id, kind: .service, category: type.fixedName ?? "")
                    entry.maintenanceType = type
                    editor = EditRequest(entry: entry, isNew: true)
                }
            }
        } label: {
            Label("Добавить запись", systemImage: "plus")
        }
        .buttonStyle(.bordered)
    }

    private func panel<Content: View>(
        _ title: String, icon: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func record<Details: View>(_ entry: Entry, @ViewBuilder details: () -> Details) -> some View {
        Button {
            editor = EditRequest(entry: entry, isNew: false)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.category).font(.subheadline.weight(.semibold))
                    VStack(alignment: .leading, spacing: 2, content: details)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func history(_ entries: [Entry], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if entries.isEmpty {
                Text(empty).foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                record(entry) {
                    Text(formattedDate(entry.date))
                    if let km = entry.odometer { Text("\(km.formatted()) км") }
                    if entry.kopecks != 0 { Text(rubles(entry.kopecks)) }
                }
            }
        }
    }

    @ViewBuilder
    private func deadlineDetails(_ deadline: Maintenance.Deadline) -> some View {
        if deadline.isOverdue {
            Text("Срок прошёл").foregroundStyle(.red)
        } else if deadline.isDueToday {
            Text("Срок сегодня").foregroundStyle(.orange)
        }
        if let date = deadline.entry.dueDate?.date() { Text(formattedDate(date)) }
        if let km = deadline.remainingKM {
            if km < 0 {
                Text("Перепробег \((-km).formatted()) км")
            } else {
                Text("Осталось \(km.formatted()) км")
            }
        }
        if let forecast = deadline.forecastDate, !deadline.isOverdue, !deadline.isDueToday,
           deadline.entry.dueDate?.date().map({ !Calendar.current.isDate($0, inSameDayAs: forecast) }) ?? true {
            Text("Прогноз на \(formattedDate(forecast))")
        }
        if let estimate = deadline.estimatedKopecks { Text("Оценка: \(rubles(estimate))") }
    }

    private func syncReminders() async {
        guard remindersEnabled, !requestingPermission else { return }
        let allowed = await MaintenanceNotifications.authorized
        permissionMessage = allowed ? nil : "Разрешите уведомления для Check-in в системных настройках."
        MaintenanceNotifications.refresh(garage.data)
    }

    private func setReminders(_ enabled: Bool) {
        if !enabled {
            remindersEnabled = false
            permissionMessage = nil
            MaintenanceNotifications.refresh(garage.data)
            return
        }
        guard MaintenanceNotifications.available else {
            permissionMessage = "Уведомления доступны в установленном приложении Check-in."
            return
        }
        requestingPermission = true
        Task {
            defer { requestingPermission = false }
            do {
                remindersEnabled = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                permissionMessage = remindersEnabled ? nil : "Разрешите уведомления для Check-in в системных настройках."
                MaintenanceNotifications.refresh(garage.data)
            } catch {
                permissionMessage = "Не удалось запросить разрешение. Попробуйте ещё раз."
            }
        }
    }
}

private struct MaintenanceEditor: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var entry: Entry
    @State private var dueDate: Date
    @State private var hasDueDate: Bool
    @State private var dueKM: String
    @State private var odometer: String
    @State private var amount: String
    @State private var estimate: String
    @State private var error: String?
    @State private var confirmingDelete = false
    let original: Entry?

    init(entry: Entry, original: Entry?) {
        _entry = State(initialValue: entry)
        _dueDate = State(initialValue: entry.dueDate?.date() ?? .now)
        _hasDueDate = State(initialValue: entry.dueDate != nil || entry.maintenanceType?.isDocument == true)
        _dueKM = State(initialValue: entry.dueKM.map(String.init) ?? "")
        _odometer = State(initialValue: entry.odometer.map(String.init) ?? "")
        _amount = State(initialValue: entry.kopecks == 0 ? "" : String(describing: Decimal(entry.kopecks) / 100))
        _estimate = State(initialValue: entry.estimatedKopecks.map { String(describing: Decimal($0) / 100) } ?? "")
        self.original = original
    }

    private var type: MaintenanceType { entry.maintenanceType ?? .service }

    var body: some View {
        NavigationStack {
            Form {
                Section(type.label) {
                    if type.fixedName == nil { TextField("Название", text: $entry.category) }
                    DatePicker(type.isTire ? "Дата установки" : "Дата записи", selection: $entry.date,
                               in: ...max(Date.now, entry.date), displayedComponents: .date)
                    if !type.isDocument { TextField("Пробег, км", text: $odometer) }
                    TextField("Оплачено, ₽", text: $amount)
                    TextField("Заметка", text: $entry.note, axis: .vertical)
                }
                Section("Следующий срок") {
                    if !type.isDocument { Toggle("Указать дату", isOn: $hasDueDate) }
                    if hasDueDate {
                        DatePicker(type.isDocument ? "Действует до" : "Дата срока", selection: $dueDate,
                                   displayedComponents: .date)
                    }
                    if !type.isDocument { TextField("Пробег при следующем обслуживании, км", text: $dueKM) }
                    TextField("Ожидаемая стоимость, ₽", text: $estimate)
                }
                if original != nil {
                    Button("Удалить запись", role: .destructive) { confirmingDelete = true }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(original == nil ? "Новая запись" : "Редактирование")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
            .confirmationDialog("Удалить запись?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) { persist(nil) }
            }
            .alert("Не удалось сохранить запись", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 530)
        #endif
    }

    private func save() {
        do {
            var updated = entry
            updated.category = type.fixedName ?? entry.category.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !updated.category.isEmpty else { throw GarageError("Укажите название.") }
            updated.odometer = try parse(odometer, digits: 0, limit: 9_999_999, message: "Проверьте пробег.").map(Int.init)
            updated.dueKM = try parse(dueKM, digits: 0, limit: 9_999_999, message: "Проверьте пробег следующего обслуживания.").map(Int.init)
            updated.dueDate = hasDueDate ? MaintenanceDay(dueDate) : nil
            updated.kopecks = try parse(amount, digits: 2, limit: 9_000_000_000_000, signed: true, message: "Проверьте оплаченную сумму.") ?? 0
            updated.estimatedKopecks = try parse(estimate, digits: 2, limit: 9_000_000_000_000, message: "Проверьте ожидаемую стоимость.")
            persist(updated)
        } catch { self.error = error.localizedDescription }
    }

    private func parse(_ input: String, digits: Int, limit: Int64, signed: Bool = false, message: String) throws -> Int64? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let cleaned = EntryDraft.numericFieldText(value, digits: digits, grouped: false)
        guard (digits > 0 || (!cleaned.contains(".") && !cleaned.contains(","))),
              let result = scaled(cleaned, digits: digits), ((signed ? -limit : 0)...limit).contains(result)
        else { throw GarageError(message) }
        return result
    }

    private func persist(_ updated: Entry?) {
        do {
            var data = garage.data
            let index = data.entries.firstIndex { $0.id == entry.id }
            guard index.map({ data.entries[$0] }) == original else {
                throw GarageError("Запись изменилась. Закройте её и откройте снова.")
            }
            if let index {
                if let updated { data.entries[index] = updated }
                else { data.entries.remove(at: index) }
            } else if let updated {
                data.entries.append(updated)
            }
            try garage.save(data)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private extension MaintenanceType {
    var label: String {
        switch self {
        case .service: "Обслуживание"
        case .replacement: "Замена компонента"
        case .summerTires: "Летние шины"
        case .winterTires: "Зимние шины"
        case .insurance: "Страховка"
        case .inspection: "Техосмотр"
        case .document: "Другой документ"
        }
    }

    var fixedName: String? {
        switch self {
        case .summerTires, .winterTires, .insurance, .inspection: label
        case .service, .replacement, .document: nil
        }
    }
}

private func formattedDate(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "ru_RU")))
}

private func rubles(_ kopecks: Int64) -> String {
    (Decimal(kopecks) / 100).formatted(.currency(code: "RUB")
        .locale(Locale(identifier: "ru_RU")).precision(.fractionLength(kopecks % 100 == 0 ? 0 : 2)))
}

@MainActor
enum MaintenanceNotifications {
    static let preferenceKey = "maintenanceNotificationsEnabled"
    private static let prefix = "checkin.maintenance."
    private static let logger = Logger(subsystem: "tech.dadg.CheckIn", category: "maintenance-notifications")
    private static var pendingData: GarageData?
    private static var worker: Task<Void, Never>?

    static var available: Bool {
        Bundle.main.bundleIdentifier != nil && !CommandLine.arguments.contains("--visual-check")
    }

    static var authorized: Bool {
        get async {
            guard available else { return false }
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            return status == .authorized || status == .provisional
        }
    }

    static func refresh(_ data: GarageData) {
        guard available else { return }
        pendingData = data
        guard worker == nil else { return }
        worker = Task {
            while let data = pendingData {
                pendingData = nil
                await reconcile(data)
            }
            worker = nil
        }
    }

    private static func reconcile(_ data: GarageData) async {
        let center = UNUserNotificationCenter.current()
        let existing = await center.pendingNotificationRequests()
        let ours = existing.filter { $0.identifier.hasPrefix(prefix) }
        guard await authorized, UserDefaults.standard.bool(forKey: preferenceKey) else {
            center.removePendingNotificationRequests(withIdentifiers: ours.map(\.identifier))
            return
        }
        // A new snapshot supersedes this one before requests are changed.
        guard pendingData == nil else { return }
        let now = Date.now
        let calendar = Calendar.current
        let entries = Dictionary(grouping: data.entries, by: \.carID)
        let reminders = data.cars.flatMap { car in
            Maintenance(car: car, entries: entries[car.id] ?? [], now: now, calendar: calendar)
                .reminders(after: now, calendar: calendar)
        }.sorted {
            if $0.fireDate != $1.fireDate { return $0.fireDate < $1.fireDate }
            return $0.entryID.uuidString < $1.entryID.uuidString
        }
        let budget = max(0, 60 - (existing.count - ours.count))
        let desired = reminders.prefix(budget).map { reminder in
            (id: prefix + reminder.entryID.uuidString + "." + String(reminder.leadDays), date: reminder.fireDate)
        }
        let desiredIDs = Set(desired.map(\.id))
        center.removePendingNotificationRequests(withIdentifiers: ours.map(\.identifier).filter { !desiredIDs.contains($0) })
        let scheduledDates = Dictionary(uniqueKeysWithValues: ours.compactMap { request in
            (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate().map { (request.identifier, $0) }
        })
        for reminder in desired where scheduledDates[reminder.id] != reminder.date {
            guard pendingData == nil else { return }
            let content = UNMutableNotificationContent()
            content.title = "Check-in"
            content.body = "Проверьте ближайшие сроки в приложении."
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            } catch {
                logger.error("Could not schedule a maintenance reminder.")
            }
        }
    }
}
