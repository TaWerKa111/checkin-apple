#if CLOUD_ENABLED
import Foundation
import WidgetKit

struct WidgetSnapshot: Codable, Sendable {
    static let kind = "CheckInOverview"
    static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.tech.dadg.CheckIn")?
            .appending(path: "Overview.json")
    }
    let name: String
    let odometer: Int
    let month: Date
    let kopecks: Int64
    let service: String?
    let date: Date?
    let remaining: Int?
    let thumbnail: Data?
}

#if !WIDGET_EXTENSION
import GarageCore
import ImageIO
import UniformTypeIdentifiers

@MainActor enum WidgetPublisher {
    private static var work: Task<Void, Never>?

    static func update(_ car: Car?, data: GarageData) {
        work?.cancel()
        guard let url = WidgetSnapshot.file else { return }
        let preferences = UserDefaults.standard
        guard preferences.bool(forKey: "showWidgetData"), !preferences.bool(forKey: "requireUnlock"), let car else {
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
            }
            return
        }
        work = Task {
            let snapshot = await Task.detached(priority: .utility) {
                let now = Date.now
                let entries = data.entries.filter { $0.carID == car.id }
                let summary = Maintenance(car: car, entries: entries, now: now)
                let first = summary.deadlines.first
                let current = entries.filter { $0.date <= now && Calendar.current.isDate($0.date, equalTo: now, toGranularity: .month) }
                return WidgetSnapshot(name: car.name, odometer: summary.currentKM, month: now,
                                      kopecks: current.reduce(0) { $0 + $1.kopecks },
                                      service: first?.entry.category, date: first?.forecastDate,
                                      remaining: first?.remainingKM, thumbnail: thumbnail(car.photo))
            }.value
            guard !Task.isCancelled else { return }
            do {
                try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: url)
            }
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
        }
    }

    nonisolated private static func thumbnail(_ data: Data?) -> Data? {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 300,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(output, photo, nil)
        return CGImageDestinationFinalize(output) ? bytes as Data : nil
    }
}
#endif
#endif
