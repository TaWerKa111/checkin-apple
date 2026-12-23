import SwiftUI
import Charts
import GarageCore

struct Dashboard: View {
    let car: Car
    @Environment(\.colorScheme) private var scheme
    @AppStorage("home.maintenance") private var maintenance = true
    @AppStorage("home.recent") private var recent = true
    @AppStorage("home.favorite") private var favorite = GarageTool.passport
    @State private var tool: GarageTool?
    @State private var studio = false
    @State private var service: String?
    @Environment(Garage.self) private var garage
    @State private var editing: Entry?
    @State private var showCar = false
    @State private var importing = false
    @State private var query = ""
    @State private var tab = "Обзор"
    @State private var filter: Kind?
    private var entries: [Entry] {
        garage.data.entries.filter { $0.carID == car.id }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let rows = entries
        let report = Report(car: car, entries: rows)
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                ForEach(["Обзор","Журнал","Аналитика","Сервис"], id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 400).padding()
            if tab == "Журнал" {
                journal(rows)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let issue = garage.syncIssue {
                            Label(issue, systemImage: "icloud.slash").foregroundStyle(.orange)
                        }
                        if tab == "Обзор" {
                            HStack {
                                Text(car.name).font(.title.bold()).lineLimit(1)
                                Spacer()
                                Button { editing = Entry(carID: car.id, kind: .mileage) } label: {
                                    Label(currentUnitPreferences().formatDistance(km: report.currentKM), systemImage: "gauge.with.dots.needle.50percent")
                                        .font(.headline).monospacedDigit().foregroundStyle(.secondary)
                                }.buttonStyle(.plain)
                            }
                            Studio(car: car, rows: rows) { kind in
                                editing = Entry(carID: car.id, kind: kind)
                            } analytics: { tab = "Аналитика" } changePhoto: { showCar = true }
                            .padding(.vertical, 12)
                            Button(favorite.rawValue, systemImage: favorite.icon) { openTool(favorite) }
                                .buttonStyle(.bordered)
                            if maintenance {
                                ServiceGrid(report: report) { name in
                                    service = name
                                    editing = Entry(carID: car.id, kind: .service)
                                }
                                if !report.services.isEmpty {
                                    Text("Upcoming service").font(.title2.bold())
                                    ForEach(report.services) { item in
                                        let remaining = (item.dueKM ?? 0) - report.currentKM
                                        HStack {
                                            Label(item.category, systemImage: Kind.service.icon)
                                            Spacer()
                                            Text(remaining > 0 ? "Через \(remaining) км" : "Пора на ТО")
                                                .foregroundStyle(remaining > 0 ? Color.secondary : .orange)
                                        }
                                    }
                                }
                            }
                            if recent {
                                HStack {
                                    Text("Recent entries").font(.title2.bold())
                                    Spacer()
                                    Button("See all") { tab = "Журнал" }.buttonStyle(.borderless)
                                }
                                if rows.isEmpty {
                                    ContentUnavailableView("No entries yet", systemImage: "book.closed",
                                                           description: Text("Add an entry above or import your existing expenses."))
                                    Button("Import Check-in CSV", systemImage: "square.and.arrow.down") { importing = true }
                                }
                                ForEach(rows.prefix(6)) { row in entryButton(row); Divider() }
                            }
                        } else if tab == "Сервис" {
                            MaintenanceView(car: car)
                        } else {
                            InsightsView(car: car, entries: rows, report: report)
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 12)
                }
            }
        }
        .garageCanvas(scheme)
        .navigationTitle(tab == "Обзор" ? "Гараж" : car.name)
        .toolbar {
            Button("New entry", systemImage: "plus") { editing = Entry(carID: car.id) }
                .keyboardShortcut("n")
            Menu("Все команды", systemImage: "square.grid.2x2") {
                ForEach(GarageTool.allCases) { item in
                    Button(item.rawValue, systemImage: item.icon) { openTool(item) }
                }
            }
            Menu("Car options", systemImage: "ellipsis.circle") {
                Button("Edit car", systemImage: "pencil") { showCar = true }
                Button("Import Check-in CSV", systemImage: "square.and.arrow.down") { importing = true }
            }
        }
        .onChange(of: CaptureRouter.shared.request?.id, initial: true) { receiveCapture() }
        .sheet(item: $tool, onDismiss: receiveCapture) { ToolSheet(tool: $0, car: car) }
        #if os(iOS)
        .fullScreenCover(isPresented: $studio, onDismiss: receiveCapture) { Showroom { studio = false } }
        #endif
        .sheet(item: $editing, onDismiss: { service = nil; receiveCapture() }) { EntryEditor(entry: $0, service: service) }
        .sheet(isPresented: $showCar) { CarEditor(original: car) }
        .sheet(isPresented: $importing) { ImportPanel(car: car) }
    }

    private func openTool(_ item: GarageTool) {
        if item == .showroom { studio = true } else { tool = item }
    }

    private func receiveCapture() {
        guard editing == nil, tool == nil, !studio, let request = CaptureRouter.shared.take() else { return }
        garage.pendingCapture = request.text
        garage.pendingReceipt = request.receipt
        editing = Entry(carID: car.id, kind: request.kind)
    }

    private func journal(_ rows: [Entry]) -> some View {
        VStack {
            HStack {
                TextField("Search entries", text: $query).textFieldStyle(.roundedBorder)
                Picker("Filter", selection: $filter) {
                    Text("All types").tag(Kind?.none)
                    ForEach(Kind.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }.labelsHidden().fixedSize()
            }.padding(.horizontal)
            List(rows.filter {
                (filter == nil || $0.kind == filter) &&
                (query.isEmpty || ($0.category + " " + $0.note).localizedCaseInsensitiveContains(query))
            }) { row in entryButton(row) }.listStyle(.plain)
        }
    }

    private func entryButton(_ row: Entry) -> some View {
        Button { editing = row } label: {
            HStack(spacing: 12) {
                Image(systemName: row.kind.icon).foregroundStyle(row.kind.color)
                    .frame(width: 36, height: 36).background(row.kind.color.opacity(0.12), in: .circle)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.category).font(.headline)
                    Text(row.date.formatted(date: .abbreviated, time: .omitted) + (row.note.isEmpty ? "" : " · " + row.note))
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                if row.receipt != nil { Image(systemName: "paperclip") }
                VStack(alignment: .trailing, spacing: 4) {
                    if row.kind != .mileage { Text(money(row.kopecks)).bold() }
                    if let km = row.odometer { Text("\(km.formatted()) км").foregroundStyle(.secondary) }
                }.monospacedDigit()
            }.padding(.vertical, 4).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}

struct Insights: View {
    let report: Report
    var body: some View {
        if let consumption = report.litersPer100KM,
           let formatted = currentUnitPreferences().formatEconomy(litersPer100KM: consumption) {
            LabeledContent("Расход топлива", value: formatted)
        }
        if !report.months.isEmpty {
            Text("Monthly spending · ₽").font(.title2.bold())
            Chart(report.months.keys.sorted(), id: \.self) { month in
                BarMark(x: .value("Month", month, unit: .month),
                        y: .value("RUB", Double(report.months[month] ?? 0) / 100))
                    .foregroundStyle(.teal.gradient).cornerRadius(4)
            }.frame(height: 210)
            Text("By category").font(.title2.bold())
            ForEach(report.byCategory.keys.sorted(), id: \.self) { category in
                LabeledContent(category, value: money(report.byCategory[category] ?? 0))
                Divider()
            }
        }
    }
}
