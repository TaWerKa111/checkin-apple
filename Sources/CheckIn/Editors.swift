import SwiftUI
import GarageCore
import UniformTypeIdentifiers
import Vision

struct CarEditor: View {
    let original: Car?
    @State private var photo: Data?
    @State private var choosing = false
    @State private var name = ""
    @State private var details = ""
    @State private var km = ""
    @State private var error = ""
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                CarArt(image: photo).frame(maxHeight: 150).frame(maxWidth: .infinity)
                HStack {
                    Button("Choose photo…", systemImage: "photo") { choosing = true }
                    if photo != nil { Button("Use studio car") { photo = nil } }
                }
                TextField("Car name", text: $name, prompt: Text("BMW 530i"))
                #if os(macOS)
                TextField("Серия, год и привод", text: $details, prompt: Text("G30   ·   2020   ·   xDrive"))
                #else
                TextField("Series, year and trim", text: $details, prompt: Text("G30   ·   2020   ·   xDrive"))
                #endif
                TextField("Starting mileage (km)", text: $km)
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            .navigationTitle(original == nil ? "New car" : "Edit car")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.jpeg,.png,.heic]) { result in
                do {
                    let data = try readFile(result.get(), limit: 5_242_880)
                    guard CGImageSourceCreateWithData(data as CFData, nil) != nil else { throw GarageError("Invalid car photo.") }
                    photo = data
                    error = ""
                } catch { self.error = error.localizedDescription }
            }
            .onAppear {
                photo = original?.photo
                name = original?.name ?? ""
                details = original?.details ?? ""
                km = original.map { String($0.initialKM) } ?? ""
            }
        }
        #if os(macOS)
        .frame(width: 470, height: 495)
        #endif
    }
    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let amount = Int(km.isEmpty ? "0" : km), (0...9_999_999).contains(amount) else {
            error = "Enter a car name and a valid mileage."
            return
        }
        var data = garage.data
        var car = Car(id: original?.id ?? UUID(), name: title, initialKM: amount)
        car.photo = photo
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
    @State private var draft: Entry
    @State private var amount: String
    @State private var km: String
    @State private var volume: String
    @State private var due: String
    @State private var error = ""
    @State private var deleting = false
    @State private var choosingImage = false
    @State private var scanning = false

    init(entry: Entry, service: String?) {
        original = entry
        var first = entry
        if let service { first.category = service }
        _draft = State(initialValue: first)
        _amount = State(initialValue: entry.kopecks == 0 ? "" : "\(Decimal(entry.kopecks) / 100)")
        _volume = State(initialValue: entry.milliliters.map { "\(Decimal($0) / 1000)" } ?? "")
        _km = State(initialValue: entry.odometer.map(String.init) ?? "")
        _due = State(initialValue: entry.dueKM.map(String.init) ?? "")
    }
    private var isNew: Bool { original.category.isEmpty }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.label) }
                    }.pickerStyle(.segmented)
                    DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                    if draft.kind != .mileage {
                        TextField("Category", text: $draft.category, prompt: Text(draft.kind.label))
                        TextField("Amount (₽)", text: $amount)
                    }
                    TextField("Odometer (km)", text: $km)
                    if draft.kind == .fuel {
                        TextField("Litres", text: $volume)
                        Toggle("Full tank", isOn: $draft.fullTank)
                        Toggle("Missed a previous fill-up", isOn: $draft.missedFill)
                    }
                    if draft.kind == .service { TextField("Next service (km)", text: $due) }
                    TextField("Notes", text: $draft.note, axis: .vertical).lineLimit(2...6)
                }
                Section("Receipt") {
                    if let receipt = draft.receipt {
                        if let source = CGImageSourceCreateWithData(receipt as CFData, nil),
                           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                            Image(decorative: image, scale: 2).resizable().scaledToFit().frame(maxHeight: 180)
                        }
                        Button(scanning ? "Reading…" : "Append text to notes", systemImage: "text.viewfinder") {
                            recognize(receipt)
                        }.disabled(scanning)
                        Button("Remove image", role: .destructive) { draft.receipt = nil }
                    } else {
                        Button("Attach image", systemImage: "paperclip") { choosingImage = true }
                    }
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
            .onChange(of: draft.kind) { _, _ in draft.category = "" }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { commit(delete: false) }.disabled(scanning) }
            }
            .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.jpeg, .png, .heic]) { result in
                do {
                    let data = try readFile(result.get(), limit: 5_242_880)
                    guard CGImageSourceCreateWithData(data as CFData, nil) != nil else { throw GarageError("Invalid image.") }
                    draft.receipt = data
                    error = ""
                } catch { self.error = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(width: 510, height: 550)
        #endif
    }

    private func recognize(_ image: Data) {
        scanning = true
        Task {
            defer { scanning = false }
            do {
                let text = try await Task.detached {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLanguages = ["ru-RU", "en-US"]
                    try VNImageRequestHandler(data: image).perform([request])
                    return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
                }.value
                guard draft.receipt == image else { return }
                if text.isEmpty { error = "No text found." }
                else { draft.note += (draft.note.isEmpty ? "" : "\n") + text }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func commit(delete: Bool) {
        var data = garage.data
        let index = data.entries.firstIndex(of: original)
        guard isNew || index != nil else { error = "Entry changed. Reopen the editor."; return }
        if delete {
            if let index { data.entries.remove(at: index) }
        } else {
            guard let price = draft.kind == .mileage ? 0 : scaled(amount.isEmpty && draft.kind == .service ? "0" : amount, digits: 2),
                  (km.isEmpty && draft.kind != .mileage || Int(km) != nil),
                  draft.kind != .service || due.isEmpty || Int(due) != nil else {
                error = "Check the amount and mileage."; return
            }
            draft.kopecks = price
            draft.odometer = Int(km)
            draft.dueKM = draft.kind == .service ? Int(due) : nil
            draft.milliliters = nil
            if draft.kind == .fuel {
                guard let ml = scaled(volume, digits: 3), ml > 0 else { error = "Enter litres."; return }
                draft.milliliters = Int(ml)
            } else { draft.fullTank = false; draft.missedFill = false; draft.fuelGrade = nil }
            draft.category = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
            if draft.category.isEmpty { draft.category = draft.kind.label }
            if let index { data.entries[index] = draft } else { data.entries.append(draft) }
        }
        do { try garage.save(data); dismiss() } catch { self.error = error.localizedDescription }
    }
}
