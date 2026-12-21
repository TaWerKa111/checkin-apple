import SwiftUI
import ImageIO
import WidgetKit

private struct Overview: TimelineEntry {
    var date: Date = .now
    let snapshot: WidgetSnapshot?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Overview { Overview(snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (Overview) -> Void) {
        guard !context.isPreview else { completion(placeholder(in: context)); return }
        completion(read())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Overview>) -> Void) {
        let entry = read()
        guard let snapshot = entry.snapshot,
              let month = Calendar.current.dateInterval(of: .month, for: snapshot.month), month.end > entry.date else {
            completion(Timeline(entries: [entry], policy: .never))
            return
        }
        let rollover = Overview(date: month.end, snapshot: snapshot)
        completion(Timeline(entries: [entry, rollover], policy: .after(month.end)))
    }

    private func read() -> Overview {
        guard let url = WidgetSnapshot.file, let bytes = try? Data(contentsOf: url) else { return Overview(snapshot: nil) }
        return Overview(snapshot: try? JSONDecoder().decode(WidgetSnapshot.self, from: bytes))
    }
}

private struct Summary: View {
    @Environment(\.widgetFamily) private var family
    let entry: Overview

    var body: some View {
        Group {
            if let car = entry.snapshot {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(car.name).font(.headline)
                        Text("\(car.odometer) км").foregroundStyle(.secondary)
                        Spacer()
                        if Calendar.current.isDate(car.month, equalTo: entry.date, toGranularity: .month) {
                            Text(car.month, format: .dateTime.month(.wide)).font(.caption)
                            Text((Decimal(car.kopecks) / 100).formatted(.currency(code: "RUB").precision(.fractionLength(0))))
                                .font(.title2.bold().monospacedDigit())
                        } else {
                            Text("Откройте гараж для обновления").font(.caption).lineLimit(2)
                        }
                        if let service = car.service {
                            Label { Text(service) } icon: { Image(systemName: "wrench") }.font(.caption)
                            if let date = car.date {
                                Text(date, format: .dateTime.day().month(.abbreviated)).font(.caption)
                            } else if let km = car.remaining {
                                Text("Через \(max(km, 0)) км").font(.caption)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if family == .systemMedium {
                        if let photo = car.thumbnail, let source = CGImageSourceCreateWithData(photo as CFData, nil),
                           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                            Image(decorative: image, scale: 2).resizable().scaledToFit().frame(width: 132)
                        } else {
                            Image(systemName: "car.side.fill").font(.system(size: 52)).foregroundStyle(.blue)
                        }
                    }
                }.lineLimit(1).minimumScaleFactor(0.68).privacySensitive()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Check-in", systemImage: "car.side.fill").font(.headline)
                    Text("Включите сводку в настройках гаража.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.containerBackground(for: .widget) { LinearGradient(colors: [.blue.opacity(0.18), .clear], startPoint: .topLeading, endPoint: .bottomTrailing) }
    }
}

@main struct CheckInWidgetBundle: WidgetBundle {
    var body: some Widget {
        CheckInWidget()
        #if os(iOS)
        TripLiveActivity()
        #endif
    }
}

struct CheckInWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: Provider()) { Summary(entry: $0) }
            .configurationDisplayName("Мой гараж")
            .description("Пробег, расходы за месяц и ближайшее обслуживание.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
