import SwiftUI
import GarageCore

struct RootView: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("appearance") private var appearance = 0
    @State private var garage: Garage
    init(garage: Garage = Garage()) { _garage = State(initialValue: garage) }
    @State private var addingCar = false
    @State private var settings = false
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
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
                #if os(macOS)
                if garage.car != nil {
                    Button { garage.quickEntry = true } label: {
                        Label("Add expense", systemImage: "plus").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .foregroundStyle(.white)
                            .background(Color(red: 0.035, green: 0.39, blue: 0.86).gradient, in: .capsule)
                            .overlay { Capsule().strokeBorder(.white.opacity(0.32)) }
                            .shadow(color: .blue.opacity(0.22), radius: 8, y: 4)
                    }.buttonStyle(.plain).padding(.bottom, 8)
                }
                #endif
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
                Welcome { addingCar = true } storage: { settings = true }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).garageCanvas(scheme)
            }
        }
        .sheet(isPresented: $addingCar) { CarEditor(original: nil) }
        .sheet(isPresented: $settings) { StoragePanel() }
        .environment(garage)
        .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
        .task { if garage.store == nil { await garage.start() } }
        .alert("Couldn’t open garage", isPresented: Binding(get: { garage.failure != nil }, set: { if !$0 { garage.failure = nil } })) {
            Button("OK") { garage.failure = nil }
        } message: { Text(garage.failure ?? "") }
        #if os(macOS)
        .frame(minWidth: 780, minHeight: 520)
        #endif
    }
}

private struct Welcome: View {
    let add: () -> Void
    let storage: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            CarArt().frame(maxWidth: 470, maxHeight: 220)
            Text("Your garage").font(.largeTitle.bold())
            Text("Track fuel, maintenance and costs. Start offline or bring your garage over from iCloud.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            Button("Add your first car", systemImage: "plus", action: add)
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button("Sync or restore a backup", action: storage).buttonStyle(.borderless)
        }.padding(28)
    }
}
