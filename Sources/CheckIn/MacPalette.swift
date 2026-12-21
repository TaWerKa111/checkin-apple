#if os(macOS)
import SwiftUI

extension Color {
    init(studio rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct MacPalette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }
    var ink: Color { Color(studio: dark ? 0xf2f6ff : 0x172236) }
    var steel: Color { Color(studio: dark ? 0xb1c2dc : 0x5e6d85) }
    var blue: Color { Color(studio: dark ? 0x78c7ff : 0x096be5) }
    var line: Color { ink.opacity(dark ? 0.14 : 0.095) }
    var selected: Color { dark ? .white.opacity(0.16) : .white.opacity(0.98) }
    var well: Color { dark ? .black.opacity(0.22) : Color(studio: 0x394b69).opacity(0.075) }
}

extension View {
    func macPanel(radius: CGFloat) -> some View {
        modifier(MacPanel(radius: radius))
    }
    func macPrimaryButton() -> some View {
        font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 19).frame(maxWidth: .infinity).frame(height: 43)
            .background(LinearGradient(colors: [Color(studio: 0x288cff), Color(studio: 0x0064e5)],
                                       startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.35)))
            .shadow(color: Color(studio: 0x167aff).opacity(0.26), radius: 9, y: 5)
            .contentShape(Capsule())
    }
}

private struct MacPanel: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let radius: CGFloat

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let colors = dark ? [Color(studio: 0x314159).opacity(0.87), Color(studio: 0x182335).opacity(0.82)] :
            [Color.white.opacity(0.88), Color.white.opacity(0.56)]
        content.background {
            shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .background {
                    if opaque { shape.fill(dark ? Color(studio: 0x192538) : .white) }
                    else if #available(macOS 26, *) { shape.fill(.clear).glassEffect(.clear, in: shape) }
                    else { shape.fill(.ultraThinMaterial) }
                }
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.26 : 1),
                                                                      .white.opacity(dark ? 0.055 : 0.65),
                                                                      .white.opacity(dark ? 0.14 : 0.95)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: Color(studio: 0x0b1e40).opacity(dark ? 0.16 : 0.09), radius: 14, y: 7)
        }
    }
}

struct StudioGlow: View {
    let tint: Color
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 2, y: size.height / 2)
            let path = Path(ellipseIn: CGRect(x: 0, y: 0, width: 2, height: 2))
            context.fill(path, with: .radialGradient(
                Gradient(colors: [tint, tint.opacity(0.64), tint.opacity(0.28), .clear]),
                center: CGPoint(x: 1, y: 1), startRadius: 0, endRadius: 1))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct StudioBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        TimelineView(.periodic(from: .now, by: 900)) { clock in
            scene(at: clock.date)
        }
    }

    private func scene(at date: Date) -> some View {
        let dark = scheme == .dark
        let hour = Calendar.current.component(.hour, from: date)
        let dusk = (6...8).contains(hour) || (17...19).contains(hour)
        let night = hour >= 20 || hour < 6
        let accent = dusk ? (dark ? 0xb2778f : 0xf4b88b) : (dark ? 0x588fcf : 0x88abdb)
        let colors = dark ? [0x16283f, 0x0b1423, 0x080d16] : [0xfdfdfd, 0xe6edf8, 0xc6d8ee]
        return GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack {
                LinearGradient(colors: colors.map { Color(studio: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
                StudioGlow(tint: Color(studio: accent).opacity(night ? 0.30 : dark ? 0.48 : 0.65))
                    .frame(width: w * 1.22, height: h * 0.88).position(x: w * 0.34, y: h * 0.53)
                StudioGlow(tint: dark ? Color(studio: 0x94c8ff).opacity(0.22) : .white.opacity(0.98))
                    .frame(width: w * 1.12, height: h * 0.40).position(x: w * 0.31, y: h * 0.73)
            }.frame(width: w, height: h).clipped()
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

struct MacRoundButton: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let icon: String
    var tint: Color?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint ?? MacPalette(scheme).ink)
                .frame(width: 42, height: 42).macPanel(radius: 25).contentShape(.circle)
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}
#endif
