import SwiftUI
import GarageCore
import ImageIO

extension Color {
    init(studio rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct GaragePalette {
    private let dark: Bool

    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    var canvas: Color { Color(studio: dark ? 0x07090d : 0xeef2f8) }
    var surface: Color { Color(studio: dark ? 0x11151e : 0xffffff) }
    var ink: Color { Color(studio: dark ? 0xf3f7fb : 0x092f43) }
    var secondary: Color { Color(studio: dark ? 0xb4c5da : 0x485e72) }
    var action: Color { Color(studio: dark ? 0x38bdf8 : 0x005bc5) }
    var onAction: Color { Color(studio: dark ? 0x092137 : 0xffffff) }
}

extension View {
    @ViewBuilder func garageGlass(radius: CGFloat = 22) -> some View {
        modifier(GaragePanel(radius: radius))
    }

    func garageCanvas(_ scheme: ColorScheme) -> some View {
        background(GaragePalette(scheme).canvas.ignoresSafeArea())
    }
}

private struct GaragePanel: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        let fill = GaragePalette(scheme).surface
        let panel = content
            .background(fill.opacity(opaque ? 1 : 0.94), in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.075)) }
        if opaque {
            panel
        } else if #available(macOS 26, iOS 26, *) {
            panel.background { shape.fill(.clear).glassEffect(.regular, in: shape) }
        } else {
            panel.background(.regularMaterial, in: shape)
        }
    }
}

struct CarArt: View {
    @AppStorage("headlights") private var lit = true
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    var image: Data? = nil
    var studioMode = false
    var cutout = false
    var lights: [CGPoint] = []
    var place: ((CGPoint) -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    #if SWIFT_PACKAGE
    static let bundle = Bundle.module
    #else
    static let bundle = Bundle.main
    #endif
    static let logo: CGImage? = {
        guard let url = bundle.url(forResource: "CheckIn", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()
    static let car: CGImage? = {
        guard let url = bundle.url(forResource: "bmw-g30-studio", withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image, let source = CGImageSourceCreateWithData(image as CFData, nil),
               let photo = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                VehiclePortrait(image: photo, cutout: cutout, lights: lights, lit: lit || place != nil, place: place)
            } else if let car = Self.car {
                Image(decorative: car, scale: 2)
                    .resizable().scaledToFit()
                    .background {
                        GeometryReader { proxy in
                            #if os(macOS)
                            let light = scheme == .light
                            let w = proxy.size.width, h = proxy.size.height
                            StudioGlow(tint: light ? Color(studio: 0x6e8ab7).opacity(0.65) : Color(studio: 0x88ccff).opacity(0.46))
                                .frame(width: w * 1.14, height: h * 0.34).rotationEffect(.degrees(-3))
                                .position(x: w / 2, y: h * 0.87)
                            StudioGlow(tint: .black.opacity(light ? 0.65 : 0.96))
                                .frame(width: w * 1.02, height: h * 0.19).rotationEffect(.degrees(-3))
                                .position(x: w / 2 - 7, y: h * 0.88)
                            #else
                            Ellipse().fill(.blue.opacity(0.14)).blur(radius: 12)
                                .frame(width: proxy.size.width * 0.86, height: proxy.size.height * 0.12)
                                .rotationEffect(.degrees(-3))
                                .position(x: proxy.size.width / 2, y: proxy.size.height * 0.87)
                            #endif
                        }
                    }
                    .overlay {
                        Canvas { context, size in
                            context.scaleBy(x: size.width / 1220, y: size.height / 555)
                            for p in [CGPoint(x: 76, y: 291), CGPoint(x: 391, y: 294), CGPoint(x: 469, y: 288)] {
                                let color = Color(red: 0.36, green: 0.75, blue: 1)
                                let bounds = CGRect(x: p.x - 77, y: p.y - 77, width: 154, height: 154)
                                context.fill(Path(ellipseIn: bounds), with: .radialGradient(
                                    Gradient(colors: [.white, color.opacity(0.65), color.opacity(0.18), .clear]),
                                    center: p, startRadius: 4, endRadius: 76))
                                context.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 8, width: 20, height: 16)), with: .color(.white))
                            }
                            var line = Path()
                            line.move(to: CGPoint(x: 336, y: 285))
                            line.addLine(to: CGPoint(x: 524, y: 266))
                            line.move(to: CGPoint(x: 66, y: 268))
                            line.addLine(to: CGPoint(x: 91, y: 279))
                            context.stroke(line, with: .color(.cyan.opacity(0.85)), lineWidth: 6)
                        }.opacity(lit ? 1 : 0)
                    }
            }
            if !studioMode && (image == nil || !lights.isEmpty) {
                    Button {
                        withAnimation(reducedMotion ? nil : .easeOut(duration: 0.18)) { lit.toggle() }
                    } label: {
                        Image(systemName: "headlight.high.beam").font(.title3)
                            .foregroundStyle(lit ? Color.accentColor : .secondary).frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(lit ? "Turn headlights off" : "Turn headlights on")
            }
        }.aspectRatio(1220.0/555.0, contentMode: .fit)
    }
}

struct Studio: View {
    @Environment(\.colorScheme) private var scheme
    let car: Car
    let rows: [Entry]
    let edit: (Kind) -> Void
    let analytics: () -> Void
    let changePhoto: () -> Void
    @State private var wide = false
    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 18))
        layout {
            artwork.frame(maxWidth: .infinity)
            controls.frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 690 } action: { wide = $0 }
    }
    private var artwork: some View {
        CarArt(image: car.photo, cutout: car.studioCutout == true, lights: car.headlights ?? []).overlay(alignment: .topTrailing) {
            Button("Change car picture", systemImage: "camera", action: changePhoto)
                .labelStyle(.iconOnly).buttonStyle(.borderless).padding(10)
        }
    }

    private var controls: some View {
        let calendar = Calendar.current
        let current = rows.filter { calendar.isDate($0.date, equalTo: .now, toGranularity: .month) }
        let total = current.reduce(Int64.zero) { $0 + $1.kopecks }
        let last = rows.first { $0.kind == .fuel && ($0.milliliters ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                Button(action: analytics) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Text(Date.now.formatted(.dateTime.month(.wide).year()))
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.blue)
                        }.foregroundStyle(.secondary)
                        Text(money(total)).font(.system(size: 34, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.55).monospacedDigit()
                    }
                }.buttonStyle(.plain)
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text("Last price / L").foregroundStyle(.secondary)
                    if let last, let ml = last.milliliters {
                        Text(money(Int64((Double(last.kopecks) * 1000 / Double(ml)).rounded()))).font(.headline)
                    } else { Text("—").font(.headline) }
                }
            }
            HStack(spacing: 0) {
                ForEach(Kind.allCases, id: \.self) { kind in
                    Button { edit(kind) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: kind.icon).symbolRenderingMode(.monochrome).font(.title2).foregroundStyle(kind.color)
                            Text(kind.label).foregroundStyle(scheme == .dark ? Color.white : Color.black).font(.callout).lineLimit(1).minimumScaleFactor(0.7)
                        }.frame(maxWidth: .infinity, minHeight: 66).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }.padding(4).garageGlass(radius: 20)
        }
    }
}

struct ServiceGrid: View {
    @Environment(\.colorScheme) private var scheme
    let report: Report
    let add: (String) -> Void
    private let systems = [("Engine","engine.combustion"), ("Drivetrain","gearshape.2"), ("Suspension","car.side.front.open"),
                           ("Steering","steeringwheel"), ("Brakes","brakesignal"), ("Wheels","tire"), ("Body","car.side"),
                           ("Electrical","battery.100")]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Service schedule").font(.headline).foregroundStyle(scheme == .dark ? Color.white : Color.black)
            Text("Select a system to log work or set its next service mileage.").foregroundStyle(scheme == .dark ? Color.white.opacity(0.72) : Color.black.opacity(0.7))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(systems, id: \.0) { name, icon in
                    let due = report.services.first { $0.category == name }?.dueKM
                    Button { add(name) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: icon).symbolRenderingMode(.monochrome).font(.title3)
                            Text(LocalizedStringKey(name)).lineLimit(1).minimumScaleFactor(0.65)
                            if let due {
                                Text(due <= report.currentKM ? "Due now" : "\(due) km").foregroundStyle(.orange)
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(scheme == .dark ? Color(red: 0.77, green: 0.81, blue: 0.89) : Color(red: 0.27, green: 0.31, blue: 0.38))
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .background((scheme == .dark ? Color.white : Color.black).opacity(0.045), in: .rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke((scheme == .dark ? Color.white : Color.black).opacity(0.12), style: StrokeStyle(dash: [3,3])) }
                    }.buttonStyle(.plain)
                }
            }
        }.padding(16).garageGlass()
    }
}
