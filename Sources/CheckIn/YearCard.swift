import GarageCore
import SwiftUI

struct YearCard: View {
    let car: Car
    let year: CarInsights.Year
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric private var size: CGFloat = 52

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(car.name, systemImage: "car.side.fill").font(.headline).lineLimit(1)
            Text(String(year.year)).font(.system(size: min(size, 76), weight: .black, design: .rounded))
                .contentTransition(.numericText())
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Записей за год · \(year.summary.recordCount)")
                    if let distance = year.summary.distance {
                        Text("\(distance.formatted()) км").font(.title2.bold())
                    }
                }
                Spacer()
                CarArt(image: car.photo, studioMode: true, cutout: car.studioCutout == true, lights: car.headlights ?? [])
                    .frame(maxWidth: 215, maxHeight: 100)
            }
        }
        .foregroundStyle(.white).padding(20)
        .background {
            LinearGradient(colors: [.indigo, .blue, .cyan], startPoint: .bottomLeading, endPoint: .topTrailing)
                .overlay(alignment: .trailing) {
                    ForEach(0..<5) { index in
                        Circle().stroke(.white.opacity(0.15), lineWidth: 2)
                            .scaleEffect(1.05 + Double(index) * 0.24)
                    }
                }
        }.clipShape(.rect(cornerRadius: 18))
        .animation(reduced ? nil : .easeInOut(duration: 0.3), value: year.year)
    }
}
