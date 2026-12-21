import GarageCore
import MapKit
import SwiftUI

struct TripView: View {
    @Environment(Garage.self) private var garage
    @Environment(\.dismiss) private var dismiss
    @AppStorage("requireUnlock") private var requireUnlock = false
    @AppStorage("trip.showCost") private var showCost = false
    @State private var state = TripState()
    @State private var failure: String?
    @State private var ready = false
    @State private var placeEntry: Entry?
    @State private var showingActivityFailure = false
    let car: Car
    private let file = TripLocalFile<TripState>(name: "trip.json")

    private var entries: [Entry] {
        garage.data.entries.filter { $0.carID == car.id }
    }

    private var visits: [Entry] { state.visits(carID: car.id, entries: entries) }

    var body: some View {
        NavigationStack {
            List {
                Section("Поездка") {
                    if let start = state.started[car.id] {
                        LabeledContent("Начало", value: start.formatted(date: .abbreviated, time: .shortened))
                        LabeledContent("Расходы") {
                            Text(state.costs(carID: car.id, entries: entries), format: .currency(code: "RUB"))
                                .monospacedDigit()
                        }
                        Button("Завершить поездку") { changeTrip(start: nil) }
                    } else {
                        Button("Начать поездку") { changeTrip(start: .now) }
                    }
                    #if os(iOS)
                    Toggle("Расходы на экране блокировки", isOn: $showCost)
                        .disabled(requireUnlock)
                        .onChange(of: showCost) { TripActivity.refresh(garage.data) }
                    #endif
                    if showingActivityFailure {
                        Text("Не удалось показать поездку на экране блокировки.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Заправки и сервисы") {
                    if visits.isEmpty {
                        Text("Выберите место для записи журнала, чтобы увидеть его на карте.")
                            .foregroundStyle(.secondary)
                    } else {
                        Map {
                            ForEach(visits) { entry in
                                if let place = state.places[entry.id] {
                                    Marker(place.name, systemImage: entry.kind.icon, coordinate: place.coordinate)
                                        .tint(entry.kind.color)
                                }
                            }
                        }
                        .frame(height: 240)
                        .clipShape(.rect(cornerRadius: 12))
                    }
                    ForEach(entries.filter { TripState.supportsPlace($0.kind) }.sorted { $0.date > $1.date }) { entry in
                        Button {
                            placeEntry = entry
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(state.places[entry.id]?.name ?? "Выбрать место")
                                    Text("\(entry.kind.label) · \(entry.date.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: entry.kind.icon).foregroundStyle(entry.kind.color)
                            }
                        }
                    }
                }
            }
            .disabled(!ready || !garage.data.cars.contains { $0.id == car.id })
            .navigationTitle("Путешествия")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .task {
                do {
                    state = try file.read() ?? TripState()
                    ready = true
                } catch {
                    failure = "Не удалось открыть данные поездок."
                }
            }
            .sheet(item: $placeEntry) { entry in
                TripPlacePicker(current: state.places[entry.id]) { place in
                    guard entries.contains(where: { $0.id == entry.id && TripState.supportsPlace($0.kind) }) else { return }
                    update { $0.places[entry.id] = place }
                }
            }
            .alert("Путешествия", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("ОК") { failure = nil }
            } message: { Text(failure ?? "") }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 540)
        #endif
    }

    @discardableResult
    private func update(_ apply: (inout TripState) -> Void) -> Bool {
        do {
            var next = try file.read() ?? TripState()
            apply(&next)
            try file.write(next)
            state = next
            return true
        } catch {
            failure = "Не удалось сохранить данные поездок."
            return false
        }
    }

    private func changeTrip(start: Date?) {
        let previous = state.started[car.id]
        guard update({ $0.started[car.id] = start }) else { return }
        #if os(iOS)
        showingActivityFailure = false
        if let start {
            showingActivityFailure = !TripActivity.start(date: start, carID: car.id)
            TripActivity.refresh(garage.data)
        } else if let previous {
            TripActivity.end(started: previous)
        }
        #endif
    }
}

private extension TripPlace {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

private struct TripPlacePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [TripPlace] = []
    @State private var status: String?
    @State private var searchTerm: String?
    let current: TripPlace?
    let save: (TripPlace?) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Название, адрес или город", text: $query)
                        .onSubmit(search)
                    Button("Найти на Apple Картах", action: search)
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let status { Text(status).foregroundStyle(.secondary) }
                }
                ForEach(results.indices, id: \.self) { index in
                    let result = results[index]
                    Button(result.name) {
                        save(result)
                        dismiss()
                    }
                }
                if current != nil {
                    Button("Убрать место", role: .destructive) {
                        save(nil)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Место посещения")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
            .task(id: searchTerm) {
                guard let searchTerm else { return }
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = searchTerm
                request.resultTypes = [.pointOfInterest, .address]
                do {
                    let response = try await MKLocalSearch(request: request).start()
                    guard !Task.isCancelled else { return }
                    results = response.mapItems.compactMap { item in
                        TripPlace(name: item.placemark.title ?? item.name ?? "",
                                  latitude: item.placemark.coordinate.latitude,
                                  longitude: item.placemark.coordinate.longitude)
                    }
                    status = results.isEmpty ? "Места не найдены." : nil
                } catch {
                    if !Task.isCancelled { status = "Поиск недоступен. Попробуйте ещё раз." }
                }
                if !Task.isCancelled { self.searchTerm = nil }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 360)
        #endif
    }

    private func search() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, searchTerm != term else { return }
        results = []
        status = "Поиск…"
        searchTerm = term
    }
}
