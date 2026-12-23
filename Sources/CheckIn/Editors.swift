import SwiftUI
import GarageCore
import UniformTypeIdentifiers
import Vision

struct CarEditor: View {
    let original: Car?
    var droppedPhoto: Data? = nil
    @State private var prepared: VehiclePhoto?
    @State private var processing = false
    @State private var cutout = false
    @State private var lights: [CGPoint] = []
    @State private var initialized = false
    @State private var photo: Data?
    @State private var choosing = false
    @State private var name = ""
    @State private var details = ""
    @State private var km = ""
    @State private var currency: LedgerCurrency = .rub
    @State private var error = ""
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CarArt(image: photo, studioMode: true, cutout: cutout, lights: lights, place: { point in
                        if lights.count == 2 { lights.removeAll() }
                        lights.append(point)
                    }).frame(maxHeight: 150).frame(maxWidth: .infinity)
                        .overlay { if processing { ProgressView("Обрабатываем на устройстве…").padding().background(.regularMaterial, in: .rect(cornerRadius: 12)) } }
                        .dropDestination(for: VehicleDrop.self) { files, _ in
                            guard let data = files.first?.data, !processing else { return false }
                            prepare(data)
                            return true
                        }
                    HStack {
                        Button("Choose photo…", systemImage: "photo") { choosing = true }
                        if photo != nil { Button("Use studio car") { photo = nil; prepared = nil; lights = []; cutout = false } }
                    }.buttonStyle(.borderless)
                    if let prepared, prepared.cutout != nil {
                        Toggle("Убрать фон", isOn: $cutout).onChange(of: cutout) {
                            photo = cutout ? prepared.cutout : prepared.original
                            lights = []
                        }
                    }
                    if photo != nil {
                        Text("Нажмите на фото в двух местах, чтобы расположить фары.").font(.caption).foregroundStyle(.secondary)
                        if !lights.isEmpty { Button("Сбросить расположение фар") { lights = [] } }
                    }
                }.disabled(processing)
                TextField("Car name", text: $name, prompt: Text("BMW 530i"))
                #if os(macOS)
                TextField("Серия, год и привод", text: $details, prompt: Text("G30   ·   2020   ·   xDrive"))
                #else
                TextField("Series, year and trim", text: $details, prompt: Text("G30   ·   2020   ·   xDrive"))
                #endif
                TextField("Starting mileage (km)", text: $km)
                let currencyLocked = original.map { orig in garage.data.entries.contains { $0.carID == orig.id } } ?? false
                Picker("Валюта учёта", selection: $currency) {
                    ForEach(LedgerCurrency.allCases) { item in
                        Text("\(item.rawValue) (\(item.symbol))").tag(item)
                    }
                }
                .disabled(currencyLocked)
                if currencyLocked {
                    Text("Валюта фиксируется после добавления первой записи, чтобы не искажать баланс.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle(original == nil ? "New car" : "Edit car")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(processing) }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.jpeg,.png,.heic]) { result in
                do {
                    prepare(try readFile(result.get(), limit: 30 * 1024 * 1024))
                } catch { self.error = error.localizedDescription }
            }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                photo = original?.photo
                cutout = original?.studioCutout ?? false
                lights = original?.headlights ?? []
                if let droppedPhoto { prepare(droppedPhoto) }
                name = original?.name ?? ""
                details = original?.details ?? ""
                km = original.map { String($0.initialKM) } ?? ""
                currency = original?.effectiveCurrency ?? .rub
            }
        }
        #if os(macOS)
        .frame(width: 500, height: 565)
        #endif
    }
    private func prepare(_ data: Data) {
        guard !processing else { return }
        processing = true
        Task {
            defer { processing = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) { try VehiclePhoto.prepare(data) }.value
                prepared = result
                cutout = result.cutout != nil
                photo = result.cutout ?? result.original
                lights = []
                error = cutout ? "" : "Не удалось отделить автомобиль. Можно сохранить исходный кадр."
            } catch { self.error = error.localizedDescription }
        }
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let amount = Int(km.isEmpty ? "0" : km), (0...9_999_999).contains(amount) else {
            error = "Enter a car name and a valid mileage."
            return
        }
        var data = garage.data
        var car = original ?? Car(name: title)
        car.name = title
        car.initialKM = amount
        car.currency = currency == .rub && original?.currency == nil ? nil : currency
        car.photo = photo
        car.studioCutout = cutout ? true : nil
        car.headlights = lights.isEmpty ? nil : lights
        let subtitle = details.trimmingCharacters(in: .whitespacesAndNewlines)
        car.details = subtitle.isEmpty ? nil : subtitle
        if let original {
            guard let index = data.cars.firstIndex(of: original) else { error = "Car changed. Reopen the editor."; return }
            data.cars[index] = car
        } else { data.cars.append(car) }
        do {
            try garage.save(data)
            garage.selection = car.id
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct EntryEditor: View {
    let original: Entry
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EntryDraft
    @State private var capture = QuickCaptureSession()
    @State private var error = ""
    @State private var deleting = false
    @State private var choosingImage = false
    #if os(iOS)
    @State private var showingScanner = false
    @State private var scannedImage: Data?
    #endif

    init(entry: Entry, service: String?) {
        original = entry
        _draft = State(initialValue: EntryDraft(entry: entry, service: service))
    }
    private var isNew: Bool { original.category.isEmpty }
    var body: some View {
        NavigationStack {
            Form {
                if isNew {
                    Section {
                        Button("Из текста", systemImage: "text.badge.plus") { capture.startText() }
                        if let previous = EntryDraft.lastFill(for: draft.entry.carID, in: garage.data.entries) {
                            Button("Повторить последнюю заправку", systemImage: "arrow.counterclockwise") {
                                capture.repeatFill(previous)
                            }
                        }
                    }
                    .disabled(capture.isBusy)
                }
                Section {
                    Picker("Type", selection: kindSelection) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.label) }
                    }.pickerStyle(.segmented)
                    DatePicker("Date", selection: $draft.entry.date, displayedComponents: .date)
                    if draft.entry.kind != .mileage {
                        TextField("Category", text: $draft.entry.category, prompt: Text(draft.entry.kind.label))
                        TextField("Amount (₽)", text: $draft.amount)
                    }
                    TextField("Odometer (km)", text: $draft.mileage)
                    if draft.entry.kind == .fuel {
                        TextField("Litres", text: $draft.volume)
                        Picker("Марка топлива", selection: $draft.entry.fuelGrade) {
                            Text("Не указана").tag(nil as String?)
                            ForEach(fuelGrades, id: \.self) { Text($0).tag(Optional($0)) }
                        }
                        if let rate = draft.pricePerLitre { LabeledContent("Цена за литр", value: rate) }
                        Toggle("Full tank", isOn: $draft.entry.fullTank)
                        Toggle("Missed a previous fill-up", isOn: $draft.entry.missedFill)
                    }
                    if draft.entry.kind == .service { TextField("Next service (km)", text: $draft.nextService) }
                    TextField("Notes", text: $draft.entry.note, axis: .vertical).lineLimit(2...6)
                }
                Section("Receipt") {
                    #if os(iOS)
                    if QuickCaptureCamera.isSupported {
                        Button("Сканировать чек", systemImage: "doc.viewfinder") { showingScanner = true }
                            .disabled(capture.isBusy)
                    }
                    #endif
                    if let receipt = draft.entry.receipt {
                        if let source = CGImageSourceCreateWithData(receipt as CFData, nil),
                           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                            Image(decorative: image, scale: 2).resizable().scaledToFit().frame(maxHeight: 180)
                        }
                        Button("Распознать поля чека", systemImage: "text.viewfinder") { capture.readReceipt(receipt) }
                            .disabled(capture.isBusy)
                        Button("Remove image", role: .destructive) { draft.entry.receipt = nil }
                    } else {
                        Button("Attach image", systemImage: "paperclip") { choosingImage = true }
                            .disabled(capture.isBusy)
                    }
                    if capture.scanning { ProgressView("Распознаём чек…") }
                    if !capture.error.isEmpty { Text(capture.error).foregroundStyle(.red) }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if !isNew {
                    Button("Delete entry", role: .destructive) { deleting = true }
                        .confirmationDialog("Delete this entry?", isPresented: $deleting) {
                            Button("Delete entry", role: .destructive) { commit(delete: true) }
                        }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New entry" : "Edit entry")
            .quickCapture(capture, garage: garage, isNew: isNew, apply: apply)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { commit(delete: false) }.disabled(capture.isBusy) }
            }
            .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.jpeg, .png, .heic]) { result in
                capture.importReceipt(result)
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showingScanner, onDismiss: {
                if let scannedImage {
                    capture.readReceipt(scannedImage)
                    self.scannedImage = nil
                }
            }) {
                QuickCaptureCamera { result in
                    switch result {
                    case .success(let data): scannedImage = data
                    case .failure(let error): capture.error = error.localizedDescription
                    case nil: break
                    }
                    showingScanner = false
                }
                .ignoresSafeArea()
            }
            #endif
        }
        #if os(macOS)
        .frame(width: 510, height: 550)
        #endif
    }

    private var fuelGrades: [String] {
        let grades = QuickCaptureParser.fuelGrades
        guard let grade = draft.entry.fuelGrade, !grades.contains(grade) else { return grades }
        return grades + [grade]
    }

    private var kindSelection: Binding<Kind> {
        Binding(get: { draft.entry.kind }, set: { kind in
            guard draft.entry.kind != kind else { return }
            draft.entry.kind = kind
            draft.entry.category = ""
        })
    }

    private func apply(_ proposal: QuickCaptureProposal) {
        proposal.apply(to: &draft)
        error = ""
    }

    private func commit(delete: Bool) {
        var data = garage.data
        let index = data.entries.firstIndex(of: original)
        guard isNew || index != nil else { error = "Entry changed. Reopen the editor."; return }
        do {
            if delete {
                if let index { data.entries.remove(at: index) }
            } else {
                let updated = try draft.committed(defaultCategory: draft.entry.kind.label)
                if let index { data.entries[index] = updated } else { data.entries.append(updated) }
            }
            try garage.save(data)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
