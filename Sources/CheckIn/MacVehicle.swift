#if os(macOS)
import SwiftUI
import GarageCore

struct MacVehicle: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("home.metrics") private var metrics = true
    @AppStorage("home.actions") private var actions = true
    let car: Car
    let report: Report
    let editing: Bool
    let newEntry: (Kind) -> Void
    private var palette: MacPalette { MacPalette(scheme) }
    private var model: String {
        let parts = car.name.split(separator: " ")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " ") : car.name
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = proxy.size.height
                let size = min(width * 0.957, height * 1.56, 930)
                ZStack {
                    Text(model).tracking(-size * 0.022)
                        .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.24)
                        .foregroundStyle(LinearGradient(colors: [.white.opacity(palette.dark ? 0.24 : 0.85), .white.opacity(0.05)],
                                                        startPoint: .top, endPoint: .bottom))
                        .frame(maxWidth: width * 0.95).offset(y: -size * 0.124).accessibilityHidden(true)
                    CarArt(image: car.photo, studioMode: true, cutout: car.studioCutout == true, lights: car.headlights ?? [])
                        .frame(width: size, height: size * 555 / 1220)
                        .offset(y: size * 0.071)
                }.frame(width: width, height: height)
            }
            if !editing && actions {
                HStack(spacing: 14) {
                    ForEach(Kind.allCases, id: \.self) { kind in
                        Button { newEntry(kind) } label: {
                            Label(kind.macName, systemImage: kind.icon)
                                .font(.system(size: 15, weight: .medium)).frame(width: 138, height: 43)
                                .macPanel(radius: 24).contentShape(.capsule)
                        }.buttonStyle(.plain)
                    }
                }.padding(.bottom, 22)
            }
            if metrics {
                GeometryReader { proxy in
                    let compact = proxy.size.width < 550
                    let units = currentUnitPreferences()
                    let odoValue = Int(units.distance.fromKM(Double(report.currentKM)).rounded()).formatted()
                    let economyValue = report.litersPer100KM
                        .flatMap { units.economy.convert(litersPer100KM: $0) }
                        .map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—"
                    let next = report.services.first?.dueKM.map {
                        Int(units.distance.fromKM(Double(max(0, $0 - report.currentKM))).rounded()).formatted()
                    }
                    HStack(spacing: 0) {
                        readout("gauge.with.dots.needle.50percent", "Пробег", odoValue, units.distance.label, compact)
                        divider
                        readout("fuelpump", "Расход", economyValue, units.economy.label, compact)
                        divider
                        readout("wrench.and.screwdriver", "До ТО", next ?? "—", units.distance.label, compact)
                    }.frame(height: proxy.size.height).macPanel(radius: 26)
                }.frame(height: 111)
            }
        }
    }

    private var divider: some View { Rectangle().fill(palette.line).frame(width: 1, height: 54) }
    private func readout(_ symbol: String, _ title: String, _ value: String, _ unit: String, _ compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.steel)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(.system(size: compact ? 20 : 24, weight: .semibold))
                Text(unit).font(.system(size: compact ? 12 : 14, weight: .medium)).foregroundStyle(palette.steel)
            }.lineLimit(1).minimumScaleFactor(0.63)
        }.padding(.horizontal, 5).frame(maxWidth: .infinity)
    }
}
#endif
