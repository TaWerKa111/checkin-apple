import GarageCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum PassportEdit: Identifiable {
    case specifications(VehiclePassport.Specifications)
    case record(PassportRecord, isNew: Bool)

    var id: String {
        switch self {
        case .specifications: "specifications"
        case let .record(record, _): record.id.uuidString
        }
    }
}

enum PassportField: CaseIterable {
    case vin, trim, engine, transmission, color, paintCode
    case frontTireSize, rearTireSize, frontPressureBar, rearPressureBar

    var title: String {
        switch self {
        case .vin: "VIN"
        case .trim: "Комплектация"
        case .engine: "Двигатель"
        case .transmission: "Коробка передач"
        case .color: "Цвет"
        case .paintCode: "Код краски"
        case .frontTireSize: "Передние шины"
        case .rearTireSize: "Задние шины"
        case .frontPressureBar: "Давление спереди, бар"
        case .rearPressureBar: "Давление сзади, бар"
        }
    }

    var textKey: WritableKeyPath<VehiclePassport.Specifications, String?>? {
        switch self {
        case .vin: \.vin
        case .trim: \.trim
        case .engine: \.engine
        case .transmission: \.transmission
        case .color: \.color
        case .paintCode: \.paintCode
        case .frontTireSize: \.frontTireSize
        case .rearTireSize: \.rearTireSize
        case .frontPressureBar, .rearPressureBar: nil
        }
    }

    var pressureKey: WritableKeyPath<VehiclePassport.Specifications, Double?>? {
        switch self {
        case .frontPressureBar: \.frontPressureBar
        case .rearPressureBar: \.rearPressureBar
        default: nil
        }
    }

    func value(in specs: VehiclePassport.Specifications) -> String? {
        if let textKey { return specs[keyPath: textKey] }
        guard let pressureKey, let value = specs[keyPath: pressureKey] else { return nil }
        return String(value).replacingOccurrences(of: ".", with: ",")
    }
}

extension PassportRecord.Kind {
    var title: String {
        switch self {
        case .owner: "Владелец"
        case .part: "Деталь"
        case .document: "Документ"
        case .warranty: "Гарантия"
        case .modification: "Модификация"
        case .purchase: "Покупка"
        case .trip: "Поездка"
        case .event: "Другое событие"
        }
    }

    var icon: String {
        switch self {
        case .owner: "person"
        case .part: "shippingbox"
        case .document: "doc.text"
        case .warranty: "checkmark.shield"
        case .modification: "slider.horizontal.3"
        case .purchase: "key"
        case .trip: "map"
        case .event: "flag"
        }
    }

    var titlePrompt: String {
        switch self {
        case .owner: "Имя или обозначение владельца"
        case .part: "Название детали"
        case .document, .warranty: "Название"
        case .modification, .purchase, .trip, .event: "Название события"
        }
    }

    var valuePrompt: String? {
        switch self {
        case .part: "Артикул"
        case .document, .warranty: "Номер"
        default: nil
        }
    }

    var dayTitle: String {
        switch self {
        case .owner: "Начало владения"
        case .document: "Дата выдачи"
        case .warranty: "Начало гарантии"
        default: "Дата события"
        }
    }

    var endDayTitle: String { self == .owner ? "Конец владения" : "Действует до" }
}

struct PassportEditor: View {
    let carID: UUID
    let request: PassportEdit
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var fields: [PassportField: String]
    @State private var record: PassportRecord
    @State private var mileage: String
    @State private var importingPhoto = false
    @State private var loadingPhoto = false
    @State private var confirmingDelete = false
    @State private var failure: String?

    init(carID: UUID, request: PassportEdit) {
        self.carID = carID
        self.request = request
        switch request {
        case let .specifications(specs):
            _fields = State(initialValue: Dictionary(uniqueKeysWithValues: PassportField.allCases.map {
                ($0, $0.value(in: specs) ?? "")
            }))
            _record = State(initialValue: PassportRecord(kind: .event))
            _mileage = State(initialValue: "")
        case let .record(record, _):
            _fields = State(initialValue: [:])
            _record = State(initialValue: record)
            _mileage = State(initialValue: record.odometer.map(String.init) ?? "")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch request {
                case .specifications:
                    Section("Автомобиль") { specificationFields(PassportField.allCases.prefix(6)) }
                    Section("Шины") { specificationFields(PassportField.allCases.dropFirst(6)) }
                case let .record(_, isNew):
                    recordFields
                    if !isNew {
                        Section { Button("Удалить запись", role: .destructive) { confirmingDelete = true } }
                    }
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }.disabled(loadingPhoto)
                }
            }
            .confirmationDialog("Удалить запись?", isPresented: $confirmingDelete) {
                Button("Удалить", role: .destructive) { save(deleting: true) }
            }
            .fileImporter(isPresented: $importingPhoto, allowedContentTypes: [.image], onCompletion: importPhoto)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 480)
        #endif
    }

    private var title: String {
        switch request {
        case .specifications: "Характеристики"
        case .record: record.kind.title
        }
    }

    private func specificationFields(_ items: ArraySlice<PassportField>) -> some View {
        ForEach(items, id: \.self) { field in
            TextField(field.title, text: Binding(get: { fields[field, default: ""] }, set: { fields[field] = $0 }))
        }
    }

    private var recordFields: some View {
        Group {
            Section {
                TextField(record.kind.titlePrompt, text: $record.title)
                if let prompt = record.kind.valuePrompt {
                    TextField(prompt, text: optionalText($record.value))
                }
                TextField("Заметка", text: optionalText($record.notes), axis: .vertical).lineLimit(2...5)
                if record.kind.allowsOdometer { TextField("Пробег, км", text: $mileage) }
            }
            if record.kind.allowsDay {
                Section("Даты") {
                    dateField(record.kind.dayTitle, day: $record.day, required: record.kind.requiresDay)
                    if record.kind.allowsEndDay {
                        dateField(record.kind.endDayTitle, day: $record.endDay, required: false)
                    }
                }
            }
            Section("Фотография") {
                if loadingPhoto { ProgressView("Обработка фотографии") }
                if let photo = record.photo { PassportPhoto(data: photo) }
                Button(record.photo == nil ? "Выбрать фото" : "Заменить фото", systemImage: "photo") { importingPhoto = true }
                    .disabled(loadingPhoto)
                if record.photo != nil {
                    Button("Убрать фото", role: .destructive) { record.photo = nil }.disabled(loadingPhoto)
                }
            }
        }
    }

    private func optionalText(_ text: Binding<String?>) -> Binding<String> {
        Binding(get: { text.wrappedValue ?? "" }, set: { text.wrappedValue = $0 })
    }

    @ViewBuilder private func dateField(_ label: String, day: Binding<MaintenanceDay?>, required: Bool) -> some View {
        if !required {
            Toggle(label, isOn: Binding(get: { day.wrappedValue != nil },
                                        set: { day.wrappedValue = $0 ? MaintenanceDay(.now) : nil }))
        }
        if required || day.wrappedValue != nil {
            DatePicker(label, selection: Binding(get: { day.wrappedValue?.date() ?? .now },
                                                 set: { day.wrappedValue = MaintenanceDay($0) }), displayedComponents: .date)
                .labelsHidden()
        }
    }

    private func importPhoto(_ result: Result<URL, Error>) {
        loadingPhoto = true
        failure = nil
        Task {
            defer { loadingPhoto = false }
            do {
                let url = try result.get()
                record.photo = try await Task.detached(priority: .userInitiated) {
                    try PassportPhoto.prepare(readFile(url, limit: 30 * 1024 * 1024))
                }.value
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func save(deleting: Bool = false) {
        do {
            var snapshot = garage.data
            let conflict = GarageError("Данные изменились. Откройте редактор заново.")
            guard let carIndex = snapshot.cars.firstIndex(where: { $0.id == carID }) else { throw conflict }
            var passport = snapshot.cars[carIndex].passport ?? VehiclePassport()
            switch request {
            case let .specifications(original):
                guard passport.specifications == original else { throw conflict }
                for field in PassportField.allCases {
                    let value = clean(fields[field])
                    if let key = field.textKey { passport.specifications[keyPath: key] = field == .vin ? value?.uppercased() : value }
                    if let key = field.pressureKey {
                        if let value {
                            guard let pressure = Double(value.replacingOccurrences(of: ",", with: ".")) else {
                                throw GarageError("Введите давление числом в барах.")
                            }
                            passport.specifications[keyPath: key] = pressure
                        } else {
                            passport.specifications[keyPath: key] = nil
                        }
                    }
                }
            case let .record(original, isNew):
                if !isNew, !passport.records.contains(original) { throw conflict }
                if deleting {
                    passport.records.removeAll { $0.id == original.id }
                } else {
                    var updated = record
                    updated.title = clean(updated.title) ?? ""
                    updated.value = clean(updated.value)
                    updated.notes = clean(updated.notes)
                    if let value = clean(mileage) {
                        guard let number = Int(value) else { throw GarageError("Введите пробег целым числом.") }
                        updated.odometer = number
                    } else {
                        updated.odometer = nil
                    }
                    if let index = passport.records.firstIndex(where: { $0.id == updated.id }) {
                        passport.records[index] = updated
                    } else {
                        passport.records.append(updated)
                    }
                }
            }
            try passport.validate()
            snapshot.cars[carIndex].passport = passport == VehiclePassport() ? nil : passport
            try garage.save(snapshot)
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }

    private func clean(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

struct PassportPhoto: View {
    let data: Data

    var body: some View {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceThumbnailMaxPixelSize: 640,
               kCGImageSourceCreateThumbnailWithTransform: true
           ] as CFDictionary) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 220)
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityLabel("Фотография записи")
        }
    }

    nonisolated static func prepare(_ data: Data) throws -> Data {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            for size in [1280, 960, 640, 320] {
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: size,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ] as CFDictionary) else { break }
                let bytes = NSMutableData()
                guard let output = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { break }
                CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
                if CGImageDestinationFinalize(output), bytes.length <= VehiclePassport.maximumPhotoBytes {
                    return bytes as Data
                }
            }
        }
        throw GarageError("Не удалось подготовить фотографию.")
    }
}
