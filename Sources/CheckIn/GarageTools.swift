import SwiftUI
import GarageCore

enum GarageTool: String, Identifiable, CaseIterable {
    case passport = "Паспорт и история"
    case finance = "Финансы и бюджет"
    case assistant = "Спросить о машине"
    case trips = "Поездки и карта"
    case parking = "Парковка"
    case tripSplit = "Разделить поездку"
    case calculators = "Калькуляторы и VIN"
    case migration = "Импорт и перенос"
    case showroom = "3D-студия"
    case wallet = "Карточка Apple Wallet"
    #if PRO_ENABLED
    case pro = "Check-in Pro и семья"
    #endif
    case recovery = "История и корзина"
    case layout = "Настроить обзор"

    var id: Self { self }
    var icon: String {
        switch self {
        case .passport: "book.pages"
        case .finance: "chart.xyaxis.line"
        case .assistant: "bubble.left.and.text.bubble.right"
        case .trips: "map"
        case .parking: "parkingsign.circle"
        case .tripSplit: "person.3"
        case .calculators: "gauge.with.dots.needle.67percent"
        case .migration: "arrow.left.arrow.right.circle"
        case .showroom: "cube.transparent"
        case .wallet: "wallet.bifold"
        #if PRO_ENABLED
        case .pro: "person.2"
        #endif
        case .recovery: "clock.arrow.circlepath"
        case .layout: "slider.horizontal.3"
        }
    }
}

struct ToolSheet: View {
    let tool: GarageTool
    let car: Car
    @Environment(\.dismiss) private var dismiss
    @AppStorage("home.metrics") private var metrics = true
    @AppStorage("home.actions") private var actions = true
    @AppStorage("home.maintenance") private var maintenance = true
    @AppStorage("home.recent") private var recent = true
    @AppStorage("home.favorite") private var favorite = GarageTool.passport

    var body: some View {
        switch tool {
        case .finance: FinanceView(car: car)
        case .assistant: FinanceAssistant(car: car)
        case .trips: TripView(car: car)
        case .parking: ParkingToolView(car: car)
        case .tripSplit: TripSplitView(car: car)
        case .calculators: CalculatorsAndVINView(car: car)
        case .migration: MigrationView(car: car)
        case .recovery: RecoveryView()
        #if PRO_ENABLED
        case .pro: ProView(car: car)
        #endif
        default:
            NavigationStack {
                Group {
                    switch tool {
                    case .passport: PassportView(car: car)
                    case .wallet: WalletView(car: car)
                    case .layout:
                        Form {
                            Picker("Быстрый доступ", selection: $favorite) {
                                ForEach(GarageTool.allCases.filter { $0 != .layout }) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            #if os(macOS)
                            Toggle("Показатели автомобиля", isOn: $metrics)
                            Toggle("Быстрые действия под машиной", isOn: $actions)
                            #else
                            Toggle("Обслуживание", isOn: $maintenance)
                            Toggle("Последние записи", isOn: $recent)
                            #endif
                        }.formStyle(.grouped)
                    default: EmptyView()
                    }
                }
                .navigationTitle(tool.rawValue)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
                }
            }
            #if os(macOS)
            .frame(minWidth: 510, idealWidth: 640, minHeight: tool == .passport ? 520 : 300, idealHeight: tool == .passport ? 680 : 370)
            #endif
        }
    }
}

#if os(macOS)
struct GarageCommands: View {
    let open: (GarageTool) -> Void
    let create: (Kind) -> Void
    @State private var query = ""
    @State private var cursor = 0
    @FocusState private var focused: Bool

    private struct Command: Identifiable {
        let title: String
        let icon: String
        let perform: () -> Void
        var id: String { title }
    }

    private var results: [Command] {
        let tools = GarageTool.allCases.map { item in
            Command(title: item.rawValue, icon: item.icon) { open(item) }
        }
        let entries = Kind.allCases.map { kind in
            Command(title: "Добавить · " + kind.macName, icon: kind.icon) { create(kind) }
        }
        return (tools + entries).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let items = results
        VStack(spacing: 8) {
            TextField("Найти команду", text: $query)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
                .onChange(of: query) { cursor = 0 }
                .onSubmit { if items.indices.contains(cursor) { items[cursor].perform() } }
                .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
                .onKeyPress(.downArrow) { cursor = max(0, min(items.count - 1, cursor + 1)); return .handled }
            if items.isEmpty { Text("Команды не найдены").foregroundStyle(.secondary).padding() }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            Button(action: item.perform) {
                                Label(item.title, systemImage: item.icon)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8).contentShape(.rect)
                                    .background(Color.accentColor.opacity(index == cursor ? 0.17 : 0), in: .rect(cornerRadius: 8))
                            }.buttonStyle(.plain).id(index)
                        }
                    }
                }
                .frame(height: min(396, CGFloat(items.count) * 36))
                .onChange(of: cursor) { proxy.scrollTo(cursor) }
            }
        }
        .padding(12).frame(width: 330)
        .onAppear { focused = true }
    }
}
#endif
