#if DEBUG && os(macOS)
import AppKit
import SwiftUI
import GarageCore

@MainActor
func visualCheck(_ garage: Garage) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sample = Car(name: "BMW 530i", initialKM: 84312)
    let store = try await GarageStore(directory: folder, cloud: false)
    let demo = GarageData(cars: [sample], entries: [
        Entry(carID: sample.id, kind: .fuel, category: "Fuel", kopecks: 287840, odometer: 84312, milliliters: 40000, note: "Premium", fullTank: true),
        Entry(carID: sample.id, kind: .service, category: "Oil change", kopecks: 815210, odometer: 84021)
    ])
    try store.save(demo)
    garage.preview(store: store, data: demo)
    let light = CommandLine.arguments.contains("--light")
    let view = NSHostingView(rootView: RootView(garage: garage)
        .environment(\.colorScheme, light ? .light : .dark).frame(width: 1120, height: 780))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    window.contentView = view
    window.orderFrontRegardless()
    try await Task.sleep(for: .milliseconds(650))
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw GarageError("No visible garage.") }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw GarageError("Cannot render PNG.") }
    try png.write(to: URL(filePath: FileManager.default.currentDirectoryPath + "/.build/garage.png"))
    window.orderOut(nil)
}
#endif
