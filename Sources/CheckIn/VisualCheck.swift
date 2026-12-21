#if DEBUG && os(macOS)
import AppKit
import SwiftUI
import GarageCore

func previewFuel(for id: UUID) -> Entry {
    let date = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: .now) ?? .now
    var entry = Entry(id: id, carID: id, date: date, kind: .fuel, category: "Заправка", kopecks: 287840,
                      odometer: 84312, milliliters: 40000, fullTank: true)
    entry.fuelGrade = "АИ-95"
    return entry
}

@MainActor
func visualCheck(_ garage: Garage) async throws {
    if CommandLine.arguments.contains("--showroom") {
        try await Showroom.verify()
        print("Loaded the coupe, verified both opening doors and all three environments.")
    }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var sample = Car(name: "BMW 530i", initialKM: 84312)
    sample.details = "G30   ·   2020   ·   xDrive"
    if CommandLine.arguments.contains("--photo") {
        guard let source = CarArt.bundle.url(forResource: "bmw-g30-studio", withExtension: "webp") else { throw GarageError("No sample.") }
        let result = try await Task.detached { try VehiclePhoto.prepare(Data(contentsOf: source)) }.value
        sample.photo = result.cutout ?? result.original
        sample.studioCutout = result.cutout != nil
        print("Image processing complete. Foreground mask: \(result.cutout != nil)")
    }
    let store = try await GarageStore(directory: folder, cloud: false)
    var demo = GarageData(cars: [sample], entries: [
        Entry(carID: sample.id, date: .now.addingTimeInterval(-90000), kind: .fuel, category: "Заправка",
              kopecks: 302232, odometer: 83812, milliliters: 40000, fullTank: true),
        Entry(carID: sample.id, kind: .fuel, category: "Заправка", kopecks: 302232,
              odometer: 84312, milliliters: 42000, fullTank: true),
        Entry(carID: sample.id, kind: .service, category: "Замена масла", kopecks: 815210, odometer: 84021, dueKM: 90000)
    ])
    let editing = CommandLine.arguments.contains("--edit-check")
    if editing { demo.entries.append(previewFuel(for: sample.id)) }
    if CommandLine.arguments.contains("--empty") { demo = GarageData() }
    try store.save(demo)
    garage.preview(store: store, data: demo)
    let light = CommandLine.arguments.contains("--light")
    let compact = CommandLine.arguments.contains("--compact")
    let width: CGFloat = compact ? 820 : 1200
    let height: CGFloat = compact ? 560 : 776
    let view = NSHostingView(rootView: RootView(garage: garage)
        .environment(\.colorScheme, light ? .light : .dark).frame(width: width, height: height))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(650))
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw GarageError("No visible garage.") }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw GarageError("Cannot render PNG.") }
    try png.write(to: URL(filePath: FileManager.default.currentDirectoryPath + "/.build/garage.png"))
    if CommandLine.arguments.contains("--commands") {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: "k", charactersIgnoringModifiers: "k",
                                           isARepeat: false, keyCode: 40),
              view.performKeyEquivalent(with: event) else { throw GarageError("Command palette did not open.") }
        try await Task.sleep(for: .milliseconds(400))
        guard try store.load() == demo else { throw GarageError("Command palette changed the garage.") }
        print("Command-K handled without altering the garage.")
    }
    if editing {
        // Click the third fuel grade on the 1200-point reference window.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let click = NSEvent.mouseEvent(with: type, location: NSPoint(x: 964, y: height - 292),
                                                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                                clickCount: 1, pressure: 1) else { throw GarageError("Missing click event.") }
            NSApp.postEvent(click, atStart: false)
        }
        try await Task.sleep(for: .milliseconds(300))
    }
    if editing || CommandLine.arguments.contains("--save-check") {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36) else { throw GarageError("Cannot synthesize Save.") }
        let handled = view.performKeyEquivalent(with: event)
        try await Task.sleep(for: .milliseconds(250))
        let saved = try store.load().entries
        guard handled, saved.count == demo.entries.count + (editing ? 0 : 1),
              saved.contains(where: { $0.kopecks == 287840 && $0.milliliters == 40000 && $0.fuelGrade == (editing ? "АИ-98" : "АИ-95") }) else {
            throw GarageError("Save failed. Handled \(handled), rows \(saved.count).")
        }
        guard let undo = garage.undoManager, undo.canUndo else { throw GarageError("Undo unavailable.") }
        undo.undo()
        guard try store.load() == demo else { throw GarageError("Undo did not restore the garage.") }
        undo.redo()
        guard try store.load().entries == saved else { throw GarageError("Redo did not restore the entry.") }
        print("Undo and redo persisted.")
        print(editing ? "Edited fuel grade via inspector and saved." : "Saved new fuel entry via Command-Return.")
    }
    window.orderOut(nil)
}
#endif
