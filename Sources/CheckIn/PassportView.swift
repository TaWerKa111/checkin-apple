import GarageCore
import SwiftUI

struct PassportView: View {
    let car: Car

    @Environment(Garage.self) private var garage
    @Environment(\.colorScheme) private var scheme
    @State private var editor: PassportEdit?
    @State private var filter: PassportFilter = .all
    @State private var showingExport = false

    var body: some View {
        ScrollView {
            if let current = garage.data.cars.first(where: { $0.id == car.id }) {
                let passport = current.passport ?? VehiclePassport()
                let entries = garage.data.entries.filter { $0.carID == current.id }
                let biography = VehicleBiography(car: current, entries: entries)
                VStack(alignment: .leading, spacing: 16) {
                    header(current, km: biography.currentKM)
                    specifications(passport.specifications)
                    records("Владение", icon: "person.2", kinds: [.owner], in: passport)
                    records("Детали и артикулы", icon: "shippingbox", kinds: [.part], in: passport)
                    records("Документы и гарантия", icon: "doc.text", kinds: [.document, .warranty], in: passport)
                    records("Модификации", icon: "slider.horizontal.3", kinds: [.modification], in: passport)
                    timeline(biography, passport: passport, entries: entries)
                }
                .frame(maxWidth: 720)
                .padding()
                .frame(maxWidth: .infinity)
                .sheet(isPresented: $showingExport) {
                    PassportExportView(car: current, biography: biography)
                }
            } else {
                ContentUnavailableView("Автомобиль удалён", systemImage: "car")
            }
        }
        .background(scheme == .dark ? Color(red: 0.04, green: 0.05, blue: 0.07) : Color(red: 0.93, green: 0.95, blue: 0.98))
        .navigationTitle("Паспорт")
        .sheet(item: $editor) { request in
            PassportEditor(carID: car.id, request: request)
        }
    }

    private var accent: Color {
        scheme == .dark ? Color(red: 0.22, green: 0.74, blue: 0.97) : Color(red: 0, green: 0.36, blue: 0.77)
    }

    private func header(_ car: Car, km: Int) -> some View {
        panel("Автомобиль", icon: "car") {
            Text(car.name).font(.largeTitle.bold())
            Text("\(passportNumber(km)) км").font(.title3.monospacedDigit()).foregroundStyle(.secondary)
            Button("PDF для продажи", systemImage: "square.and.arrow.up") { showingExport = true }
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
    }

    private func specifications(_ value: VehiclePassport.Specifications) -> some View {
        panel("Характеристики", icon: "list.bullet.rectangle") {
            let fields = PassportField.allCases.compactMap { field in
                field.value(in: value).map { (field, $0) }
            }
            if fields.isEmpty {
                Text("Добавьте VIN, комплектацию и параметры шин.").foregroundStyle(.secondary)
            }
            ForEach(fields, id: \.0) { field, value in
                LabeledContent(field.title, value: value)
            }
            Button("Редактировать характеристики", systemImage: "pencil") { editor = .specifications(value) }
                .controlSize(.large)
        }
    }

    private func records(_ title: String, icon: String, kinds: [PassportRecord.Kind], in passport: VehiclePassport) -> some View {
        panel(title, icon: icon) {
            let visible = passport.records.filter { kinds.contains($0.kind) }.sorted { a, b in
                (a.day?.date() ?? .distantPast) > (b.day?.date() ?? .distantPast)
            }
            if visible.isEmpty { Text("Записей пока нет.").foregroundStyle(.secondary) }
            ForEach(visible) { record in
                DisclosureGroup {
                    recordDetails(record)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.title).font(.headline)
                        if let value = record.value { Text(value).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .frame(minHeight: 44)
                }
            }
            addMenu(kinds)
        }
    }

    private func timeline(_ biography: VehicleBiography, passport: VehiclePassport, entries: [Entry]) -> some View {
        panel("Биография", icon: "clock.arrow.circlepath") {
            Picker("События биографии", selection: $filter) {
                ForEach(PassportFilter.allCases, id: \.self) { option in Text(option.title).tag(option) }
            }
            .pickerStyle(.menu)
            addMenu([.purchase, .trip, .event])
            let recordsByID = Dictionary(uniqueKeysWithValues: passport.records.map { ($0.id, $0) })
            let servicesByID = Dictionary(uniqueKeysWithValues: entries.filter { $0.kind == .service }.map { ($0.id, $0) })
            let moments = biography.moments.filter { filter.includes($0.source) }
            if moments.isEmpty {
                Text("Здесь появятся датированные события.").foregroundStyle(.secondary)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(moments) { moment in
                    switch moment.source {
                    case let .record(id, kind):
                        if let record = recordsByID[id] {
                            timelineRow(moment, title: record.title, category: kind.title, icon: kind.icon) {
                                recordDetails(record, showsDay: false)
                            }
                        }
                    case let .service(id):
                        if let service = servicesByID[id] {
                            timelineRow(moment, title: service.category, category: "Сервис", icon: "wrench.and.screwdriver") {
                                LabeledContent("Стоимость", value: money(service.kopecks))
                                if !service.note.isEmpty { Text(service.note) }
                            }
                        }
                    case let .mileage(_, milestone):
                        timelineRow(moment, title: "\(passportNumber(milestone)) км", category: "Рубеж пробега", icon: "gauge.with.dots.needle.50percent") {
                            if let km = moment.odometer {
                                Text("Зафиксированный пробег — \(passportNumber(km)) км.")
                            }
                        }
                    }
                }
            }
        }
    }

    private func timelineRow<Details: View>(_ moment: VehicleBiography.Moment, title: String, category: String,
                                            icon: String, @ViewBuilder details: @escaping () -> Details) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(accent)
                .frame(width: 32, height: 32)
                .background(accent.opacity(0.12), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8, content: details)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(passportDate(moment.date)).font(.caption).foregroundStyle(.secondary)
                        Text(title).font(.headline)
                        Text(category).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                }
                Divider()
            }
        }
        .padding(.vertical, 8)
    }

    private func recordDetails(_ record: PassportRecord, showsDay: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsDay, let date = record.day?.date() {
                LabeledContent(record.kind.dayTitle, value: passportDate(date))
            }
            if let date = record.endDay?.date() { LabeledContent(record.kind.endDayTitle, value: passportDate(date)) }
            if let km = record.odometer { LabeledContent("Пробег", value: "\(passportNumber(km)) км") }
            if let notes = record.notes { Text(notes).textSelection(.enabled) }
            if let photo = record.photo { PassportPhoto(data: photo) }
            Button("Редактировать", systemImage: "pencil") { editor = .record(record, isNew: false) }
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    @ViewBuilder private func addMenu(_ kinds: [PassportRecord.Kind]) -> some View {
        if kinds.count == 1, let kind = kinds.first {
            Button("Добавить", systemImage: "plus") { add(kind) }.controlSize(.large)
        } else {
            Menu {
                ForEach(kinds, id: \.self) { kind in Button(kind.title, systemImage: kind.icon) { add(kind) } }
            } label: {
                Label("Добавить запись", systemImage: "plus")
            }
            .controlSize(.large)
        }
    }

    private func add(_ kind: PassportRecord.Kind) {
        editor = .record(PassportRecord(kind: kind, day: kind.requiresDay ? MaintenanceDay(.now) : nil), isNew: true)
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(accent).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }
}

private enum PassportFilter: CaseIterable {
    case all, events, service, mileage

    var title: String {
        switch self {
        case .all: "Все события"
        case .events: "События автомобиля"
        case .service: "Сервис"
        case .mileage: "Рубежи пробега"
        }
    }

    func includes(_ source: VehicleBiography.Moment.Source) -> Bool {
        switch (self, source) {
        case (.all, _), (.events, .record), (.service, .service), (.mileage, .mileage): true
        default: false
        }
    }
}

func passportDate(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "ru_RU")))
}

func passportNumber(_ number: Int) -> String {
    number.formatted(.number.locale(Locale(identifier: "ru_RU")))
}
