#if os(macOS)
import SwiftUI
import GarageCore

enum MacSection: String, CaseIterable {
    case garage = "Гараж", journal = "Журнал", analytics = "Аналитика", service = "Сервис"
}

private struct InspectorRequest: Identifiable {
    let entry: Entry
    var service: String?
    var capture: String?
    var receipt: Data?
    let id = UUID()
}

struct MacGarage: View {
    @Environment(Garage.self) private var garage
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var commands = false
    @State private var tool: GarageTool?
    @State private var studio = false
    @AppStorage("home.favorite") private var favorite = GarageTool.passport
    @State private var section = MacSection.garage
    @State private var editor: InspectorRequest?
    @State private var pending: InspectorRequest?
    @State private var modified = false
    @State private var choosingCar = false
    @State private var pendingCar: Car?
    @State private var confirmAdd = false
    @State private var editCar = false
    @State private var droppedPhoto: Data?
    @State private var importing = false
    @State private var query = ""
    @State private var filter: Kind?
    @FocusState private var searching: Bool
    let car: Car
    let addCar: () -> Void
    let settings: () -> Void
    private var palette: MacPalette { MacPalette(scheme) }

    init(car: Car, addCar: @escaping () -> Void, settings: @escaping () -> Void) {
        self.car = car
        self.addCar = addCar
        self.settings = settings
        var fuel = Entry(carID: car.id, kind: .fuel)
        #if DEBUG
        if CommandLine.arguments.contains("--visual-check") {
            fuel = previewFuel(for: car.id)
            if !CommandLine.arguments.contains("--edit-check") { fuel.category = "" }
            if CommandLine.arguments.contains("--showroom") { _studio = State(initialValue: true) }
            if CommandLine.arguments.contains("--journal") { _section = State(initialValue: .journal) }
            if CommandLine.arguments.contains("--analytics") { _section = State(initialValue: .analytics) }
            if CommandLine.arguments.contains("--service") { _section = State(initialValue: .service) }
        }
        #endif
        _editor = State(initialValue: InspectorRequest(entry: fuel))
    }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 980
            let pad: CGFloat = compact ? 16 : 26
            let rows = garage.rows
            let report = garage.report ?? Report(car: car, entries: rows)
            VStack(spacing: 0) {
                header(compact: compact)
                HStack(spacing: pad) {
                    VStack(spacing: 0) {
                        carHeader(compact: compact)
                        switch section {
                        case .garage:
                            MacVehicle(car: car, report: report, editing: editor != nil, newEntry: start)
                                .dropDestination(for: VehicleDrop.self) { files, _ in
                                    guard let data = files.first?.data else { return false }
                                    droppedPhoto = data
                                    editCar = true
                                    return true
                                }
                        case .journal:
                            journal(rows)
                        case .analytics:
                            ScrollView {
                                VStack(alignment: .leading, spacing: 18) {
                                    InsightsView(car: car, entries: rows, report: report)
                                }
                                    .padding(23).macPanel(radius: 24)
                            }.scrollIndicators(.never).padding(.top, 22)
                        case .service:
                            service(report)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    if let editor {
                        MacEntryInspector(entry: editor.entry, service: editor.service, modified: $modified) {
                            modified = false
                            self.editor = nil
                        }
                            .id(editor.id)
                            .frame(width: min(420, max(344, bounds.size.width * 0.35)))
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }.padding(.horizontal, pad).padding(.bottom, compact ? 16 : 25)
            }
            .animation(reduced ? nil : .easeOut(duration: 0.16), value: editor?.id)
            .background(StudioBackdrop())
            .foregroundStyle(palette.ink)
        }
        .disabled(studio)
        .overlay {
            if studio { Showroom { studio = false }.transition(.opacity) }
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.25), value: studio)
        .sheet(item: $tool) { ToolSheet(tool: $0, car: car) }
        .ignoresSafeArea(.container, edges: .top)
        .background {
            Group {
                Button("Новая запись") { start(.expense) }.keyboardShortcut("n")
                Button("Добавить автомобиль") {
                    if modified { confirmAdd = true } else { addCar() }
                }.keyboardShortcut("n", modifiers: [.command, .shift])
            }.opacity(0).accessibilityHidden(true)
        }
        .alert("Сменить автомобиль?", isPresented: Binding(
            get: { pendingCar != nil || confirmAdd },
            set: { if !$0 { pendingCar = nil; confirmAdd = false } }), presenting: pendingCar ?? car) { next in
            Button("Не сохранять", role: .destructive) {
                if next.id == car.id { addCar() } else { garage.selection = next.id }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in Text("Несохранённые изменения в записи будут потеряны.") }
        .onChange(of: CaptureRouter.shared.request?.id, initial: true) {
            guard let request = CaptureRouter.shared.take() else { return }
            present(InspectorRequest(entry: Entry(carID: car.id, kind: request.kind), capture: request.text, receipt: request.receipt))
        }
        .sheet(isPresented: $editCar, onDismiss: { droppedPhoto = nil }) { CarEditor(original: car, droppedPhoto: droppedPhoto) }
        .sheet(isPresented: $importing) { ImportPanel(car: car) }
        .alert("Открыть другую запись?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { request in
            Button("Открыть", role: .destructive) { modified = false; openEditor(request) }
            Button("Отмена", role: .cancel) {}
        } message: { _ in Text("Несохранённые изменения в текущей записи будут потеряны.") }
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: compact ? 12 : 24) {
            MacBrand(compact: compact)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(MacSection.allCases, id: \.self) { tab in
                    Button {
                        withAnimation(reduced ? nil : .easeOut(duration: 0.17)) {
                            section = tab
                            if tab != .garage && !modified { editor = nil }
                        }
                    } label: {
                        Text(tab.rawValue).font(.system(size: compact ? 14 : 15, weight: tab == section ? .semibold : .medium))
                            .foregroundStyle(tab == section ? palette.ink : palette.steel)
                            .padding(.horizontal, compact ? 13 : 21).frame(height: 36)
                            .background {
                                if tab == section { Capsule().fill(palette.selected).shadow(color: .black.opacity(0.10), radius: 4, y: 2) }
                            }.contentShape(.capsule)
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == section ? .isSelected : [])
                }
            }.padding(4).background(palette.well, in: .capsule)
            Spacer(minLength: 0)
            MacRoundButton(title: "Все команды (⌘K)", icon: "square.grid.2x2") { commands = true }
                .keyboardShortcut("k")
                .popover(isPresented: $commands) {
                    GarageCommands(open: openTool) { kind in
                        commands = false
                        start(kind)
                    }
                }
            MacRoundButton(title: "Поиск по журналу", icon: "magnifyingglass") {
                section = .journal
                Task { @MainActor in searching = true }
            }.keyboardShortcut("f")
            MacSettingsButton(settings: settings)
        }.frame(height: compact ? 70 : 84).padding(.horizontal, compact ? 16 : 28)
    }

    private func carHeader(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 14) {
            VStack(alignment: .leading, spacing: 5) {
                Button { choosingCar = true } label: {
                    HStack(spacing: 10) {
                        Text(car.name).tracking(-1.3).font(.system(size: compact ? 27 : 35, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.64)
                        Image(systemName: "chevron.down").font(.system(size: 14, weight: .medium)).foregroundStyle(palette.steel)
                    }
                }.buttonStyle(.plain)
                .help("Выбрать или изменить автомобиль")
                .popover(isPresented: $choosingCar) {
                    VStack(alignment: .leading, spacing: 13) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(garage.data.cars) { candidate in
                                    Button {
                                        choosingCar = false
                                        guard candidate.id != car.id else { return }
                                        if modified { pendingCar = candidate } else { garage.selection = candidate.id }
                                    } label: {
                                        Label(candidate.name, systemImage: candidate.id == car.id ? "checkmark" : "car.side")
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: min(150, CGFloat(garage.data.cars.count) * 30))
                        Divider()
                        Button("Добавить автомобиль", systemImage: "plus") {
                            choosingCar = false
                            if modified { confirmAdd = true } else { addCar() }
                        }
                        Button("Изменить автомобиль", systemImage: "pencil") { choosingCar = false; editCar = true }
                        Button("Импорт расходов из CSV", systemImage: "square.and.arrow.down") { choosingCar = false; importing = true }
                    }.buttonStyle(.plain).padding(18).frame(width: 255)
                }
                if let details = car.details, !details.isEmpty {
                    Text(details).font(.system(size: 15, weight: .medium)).foregroundStyle(palette.steel).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            MacRoundButton(title: favorite.rawValue, icon: favorite.icon) { openTool(favorite) }
            if section == .garage && (car.photo == nil || car.headlights?.isEmpty == false) { HeadlightControl() }
            MacRoundButton(title: "Фото и параметры автомобиля", icon: "camera") { editCar = true }
            if editor == nil && section != .garage {
                MacRoundButton(title: "Новая запись", icon: "plus", tint: palette.blue) { start(.expense) }
            }
        }.padding(.horizontal, compact ? 4 : 18).padding(.top, compact ? 12 : 23)
    }

    private func openTool(_ item: GarageTool) {
        commands = false
        if item == .showroom { studio = true } else { tool = item }
    }

    private func start(_ kind: Kind) {
        present(InspectorRequest(entry: Entry(carID: car.id, kind: kind)))
    }

    private func present(_ request: InspectorRequest) {
        if editor?.entry == request.entry && editor?.service == request.service { return }
        if modified { pending = request } else { openEditor(request) }
    }

    private func openEditor(_ request: InspectorRequest) {
        garage.pendingCapture = request.capture
        garage.pendingReceipt = request.receipt
        editor = request
    }

    private func journal(_ rows: [Entry]) -> some View {
        let visible = rows.filter {
            (filter == nil || $0.kind == filter) &&
            (query.isEmpty || [$0.category, $0.note, $0.fuelGrade ?? ""].joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
        return VStack(spacing: 14) {
            HStack {
                TextField("Найти запись", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                Picker("Тип", selection: $filter) {
                    Text("Все записи").tag(Kind?.none)
                    ForEach(Kind.allCases, id: \.self) { Text($0.macName).tag(Optional($0)) }
                }.labelsHidden().fixedSize()
            }
            if visible.isEmpty {
                ContentUnavailableView("Записей нет", systemImage: "book.closed")
                Button("Импортировать CSV") { importing = true }.buttonStyle(.borderless)
            } else {
                entryList(visible)
            }
        }.padding(20).macPanel(radius: 24).padding(.top, 22)
    }

    private func service(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MaintenanceView(car: car)
                    ServiceGrid(report: report) { name in
                        present(InspectorRequest(entry: Entry(carID: car.id, kind: .service), service: name))
                    }
                }.padding(14)
            }
        }.macPanel(radius: 24).padding(.top, 22)
    }

    private func entryList(_ rows: [Entry]) -> some View {
        ScrollView { entryRows(rows) }
    }

    private func entryRows(_ rows: [Entry]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                Button { present(InspectorRequest(entry: row)) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: row.kind.icon).foregroundStyle(row.kind.color)
                            .frame(width: 36, height: 36).background(row.kind.color.opacity(0.13), in: .circle)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.category).font(.headline)
                            Text([row.date.formatted(date: .abbreviated, time: .omitted), row.fuelGrade, row.note]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .lineLimit(1).foregroundStyle(palette.steel)
                        }
                        Spacer()
                        if row.receipt != nil { Image(systemName: "paperclip") }
                        VStack(alignment: .trailing) {
                            if row.kind != .mileage { Text(money(row.kopecks)).bold() }
                            if let km = row.odometer { Text("\(km.formatted()) км").foregroundStyle(palette.steel) }
                        }.monospacedDigit()
                    }.padding(10).contentShape(.rect)
                }.buttonStyle(.plain)
                Divider()
            }
        }
    }
}

extension Kind {
    var macName: String {
        switch self {
        case .fuel: "Заправка"
        case .service: "Сервис"
        case .expense: "Расход"
        case .mileage: "Пробег"
        }
    }
}

struct MacBrand: View {
    var compact = false
    var body: some View {
        HStack(spacing: 11) {
            if let logo = CarArt.logo {
                Image(decorative: logo, scale: 2).resizable().frame(width: 39, height: 39)
                    .clipShape(.rect(cornerRadius: 11))
            }
            if !compact { Text("Чек-ин").tracking(-0.7).font(.system(size: 23, weight: .bold)) }
        }.padding(.leading, compact ? 75 : 91)
    }
}

struct MacSettingsButton: View {
    @Environment(Garage.self) private var garage
    let settings: () -> Void
    var body: some View {
        let warning = !garage.conflicts.isEmpty || garage.syncIssue != nil
        MacRoundButton(title: warning ? "Проверить синхронизацию" : "Настройки",
                       icon: warning ? "exclamationmark.triangle.fill" : "gearshape",
                       tint: warning ? .orange : nil, action: settings)
            .keyboardShortcut(",")
    }
}

private struct HeadlightControl: View {
    @AppStorage("headlights") private var lit = true
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        MacRoundButton(title: lit ? "Выключить фары" : "Включить фары", icon: "headlight.high.beam",
                       tint: lit ? MacPalette(scheme).blue : MacPalette(scheme).steel) { lit.toggle() }
    }
}
#endif
