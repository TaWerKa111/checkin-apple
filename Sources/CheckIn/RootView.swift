import SwiftUI
import GarageCore

struct RootView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.undoManager) private var undo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appearance") private var appearance = 0
    @State private var garage: Garage
    init(garage: Garage = Garage()) { _garage = State(initialValue: garage) }
    @State private var addingCar = false
    @State private var settings = false
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        Group {
            #if os(macOS)
            if let car = garage.car {
                MacGarage(car: car, addCar: { addingCar = true }, settings: { settings = true }).id(car.id)
                    .disabled(garage.loading || garage.store == nil)
                    .overlay {
                        if garage.loading { ProgressView() }
                        else if garage.store == nil {
                            Button("Открыть локальную копию") { Task { await garage.start(cloudRequested: false) } }
                                .buttonStyle(.borderedProminent)
                        }
                    }
            } else if garage.loading {
                ProgressView("Открываем гараж…")
            } else if garage.store == nil {
                ContentUnavailableView {
                    Label("Гараж недоступен", systemImage: "externaldrive.badge.exclamationmark")
                } actions: {
                    Button("Открыть локальную копию") { Task { await garage.start(cloudRequested: false) } }
                }
            } else {
                WelcomeTour(add: { addingCar = true }, settings: { settings = true })
            }
            #else
            if garage.data.cars.isEmpty && garage.store != nil {
                WelcomeTour(add: { addingCar = true }, settings: { settings = true })
            } else {
                NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
                    List(selection: $garage.selection) {
                        HStack(spacing: 10) {
                            if let logo = CarArt.logo {
                                Image(decorative: logo, scale: 2).resizable().frame(width: 36, height: 36).clipShape(.rect(cornerRadius: 10))
                            }
                            VStack(alignment: .leading) {
                                Text("Check-in").font(.title3.bold())
                                Text("Personal garage").font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 10)
                        Section("My cars") {
                            ForEach(garage.data.cars) { car in
                                NavigationLink(value: car.id) {
                                    Label(car.name, systemImage: "car.side.fill")
                                }
                            }
                            Button("Add car", systemImage: "plus.circle", action: { addingCar = true })
                                .buttonStyle(.borderless)
                                .keyboardShortcut("n", modifiers: [.command, .shift])
                                .disabled(garage.store == nil)
                        }
                    }
                    .navigationTitle("")
                    .listStyle(.sidebar)
                    .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
                    .safeAreaInset(edge: .bottom) {
                        VStack(spacing: 0) {
                            if !garage.conflicts.isEmpty {
                                Button("Review sync conflicts", systemImage: "icloud.slash") { settings = true }
                                    .foregroundStyle(.orange).padding(.bottom, 10)
                            }
                            Picker("Appearance", selection: $appearance) {
                                Label("System", systemImage: "display").tag(0)
                                Label("Light", systemImage: "sun.max").tag(1)
                                Label("Dark", systemImage: "moon").tag(2)
                            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 12)
                            Button { settings = true } label: {
                                HStack {
                                    Label(garage.cloud ? "iCloud" : "On this device",
                                          systemImage: garage.cloud ? "icloud" : "internaldrive")
                                    Spacer()
                                    Image(systemName: garage.syncIssue == nil ? "gearshape" : "exclamationmark.triangle.fill")
                                }
                                .padding()
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(",", modifiers: .command)
                            .accessibilityLabel("Storage and backups")
                        }
                    }
                } detail: {
                    if garage.loading {
                        ProgressView("Opening garage…")
                    } else if garage.store == nil {
                        ContentUnavailableView {
                            Label("Garage unavailable", systemImage: "externaldrive.badge.exclamationmark")
                        } actions: {
                            Button("Open local copy") { Task { await garage.start(cloudRequested: false) } }
                        }
                    } else if let car = garage.car {
                        Dashboard(car: car).id(car.id)
                    } else {
                        WelcomeTour(add: { addingCar = true }, settings: { settings = true })
                            .frame(maxWidth: .infinity, maxHeight: .infinity).garageCanvas(scheme)
                    }
                }
            }
            #endif
        }
        .sheet(isPresented: $addingCar) { CarEditor(original: nil) }
        .sheet(isPresented: $settings) { StoragePanel() }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: garage.selection)
        .modifier(SearchRouting(garage: garage))
        .environment(garage)
        .onChange(of: garage.car != nil && CaptureRouter.shared.request != nil, initial: true) {
            #if os(iOS)
            if CaptureRouter.shared.request != nil, garage.car != nil {
                compactColumn = .detail
                columns = .detailOnly
            }
            #endif
        }
        #if CLOUD_ENABLED
        .onChange(of: phase, initial: true) {
            if phase == .active, garage.store != nil { WidgetPublisher.update(garage.car, data: garage.data) }
        }
        #endif
        .onChange(of: undo, initial: true) {
            garage.undoManager = undo
            undo?.levelsOfUndo = 12
        }
        .onDisappear { undo?.removeAllActions(withTarget: garage) }
        .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
        .task { if garage.store == nil { await garage.start() } }
        .alert("Не удалось выполнить действие", isPresented: Binding(get: { garage.failure != nil }, set: { if !$0 { garage.failure = nil } })) {
            Button("OK") { garage.failure = nil }
        } message: { Text(garage.failure ?? "") }
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 560)
        #endif
    }
}
