import SwiftUI
import Charts
import GarageCore

struct Dashboard: View {
    let car: Car
    @Environment(\.colorScheme) private var scheme
    @State private var service: String?
    @Environment(Garage.self) private var garage
    @State private var editing: Entry?
    @State private var showCar = false
    @State private var importing = false
    @State private var query = ""
    @State private var tab = "Overview"
    @State private var filter: Kind?
    private var entries: [Entry] {
        garage.data.entries.filter { $0.carID == car.id }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let rows = entries
        let report = Report(car: car, entries: rows)
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                ForEach(["Overview","Journal","Analytics"], id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 400).padding()
            if tab == "Journal" {
                journal(rows)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let issue = garage.syncIssue {
                            Label(issue, systemImage: "icloud.slash").foregroundStyle(.orange)
                        }
                        if tab == "Overview" {
                            HStack {
                                Text(car.name).font(.title.bold()).lineLimit(1)
                                Spacer()
                                Button { editing = Entry(carID: car.id, kind: .mileage) } label: {
                                    Label("\(report.currentKM.formatted()) km", systemImage: "gauge.with.dots.needle.50percent")
                                        .font(.headline).monospacedDigit().foregroundStyle(.secondary)
                                }.buttonStyle(.plain)
                            }
                            Studio(car: car, rows: rows) { kind in
                                editing = Entry(carID: car.id, kind: kind)
                            } analytics: { tab = "Analytics" } changePhoto: { showCar = true }
                            .padding(.vertical, 12)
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
                                        Text(remaining > 0 ? "In \(remaining) km" : "Due now")
                                            .foregroundStyle(remaining > 0 ? Color.secondary : .orange)
                                    }
                                }
                            }
                            HStack {
                                Text("Recent entries").font(.title2.bold())
                                Spacer()
                                Button("See all") { tab = "Journal" }.buttonStyle(.borderless)
                            }
                            if rows.isEmpty {
                                ContentUnavailableView("No entries yet", systemImage: "book.closed",
                                                       description: Text("Add an entry above or import your existing expenses."))
                                Button("Import Check-in CSV", systemImage: "square.and.arrow.down") { importing = true }
                            }
                            ForEach(rows.prefix(6)) { row in entryButton(row); Divider() }
                        } else {
                            Insights(report: report)
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 12)
                }
            }
        }
        .onChange(of: garage.quickEntry, initial: true) { _, requested in
            if requested { garage.quickEntry = false; editing = Entry(carID: car.id) }
        }
        .garageCanvas(scheme)
        .navigationTitle(tab == "Overview" ? "Garage" : car.name)
        .toolbar {
            Button("New entry", systemImage: "plus") { editing = Entry(carID: car.id) }
                .keyboardShortcut("n")
            Menu("Car options", systemImage: "ellipsis.circle") {
                Button("Edit car", systemImage: "pencil") { showCar = true }
                Button("Import Check-in CSV", systemImage: "square.and.arrow.down") { importing = true }
            }
        }
        .sheet(item: $editing, onDismiss: { service = nil }) { EntryEditor(entry: $0, service: service) }
        .sheet(isPresented: $showCar) { CarEditor(original: car) }
        .sheet(isPresented: $importing) { ImportPanel(car: car) }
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
                    if let km = row.odometer { Text("\(km.formatted()) km").foregroundStyle(.secondary) }
                }.monospacedDigit()
            }.padding(.vertical, 4).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}

private struct Insights: View {
    let report: Report
    var body: some View {
        Text("All-time spending").font(.headline).foregroundStyle(.secondary)
        Text(money(report.total)).font(.largeTitle.bold()).monospacedDigit()
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), alignment: .leading)], alignment: .leading, spacing: 18) {
            metric("Logged distance", "\(report.distance.formatted()) km")
            metric("Cost per km", report.costPerKM?.formatted(.currency(code: "RUB")) ?? "—")
            metric("L / 100 km", report.litersPer100KM?.formatted(.number.precision(.fractionLength(1))) ?? "—")
        }
        Text("Distance uses logged readings. Fuel economy needs two full tanks with mileage and no missed fill-ups between them.")
            .font(.callout).foregroundStyle(.secondary)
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

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            Text(value).font(.title3.bold())
        }
    }
}
