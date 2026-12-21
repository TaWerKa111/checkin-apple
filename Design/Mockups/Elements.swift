import SwiftUI
import AppKit

extension Color {
    init(_ rgb: Int) {
        self.init(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let sky = Color(0x75c9ff)
    static let quiet = Color(0xa6b5cb)
    static let ink = Color(0x172236)
    static let steel = Color(0x5e6d85)
}

extension View {
    func type(_ size: CGFloat, _ weight: Font.Weight = .regular, _ color: Color = .white) -> some View {
        font(.system(size: size, weight: weight)).foregroundStyle(color)
    }

    func pane(_ radius: CGFloat, light: Bool = false, fill: Double = 0.065) -> some View {
        let rect = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            rect.fill(LinearGradient(colors:[.white.opacity(light ? 0.88 : fill+0.06),.white.opacity(light ? 0.56 : fill*0.70)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(rect.strokeBorder(LinearGradient(colors: [.white.opacity(light ? 1 : 0.23),
                                                                      .white.opacity(light ? 0.65 : 0.055),
                                                                      .white.opacity(light ? 0.95 : 0.12)],
                                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .shadow(color: Color(0x0b1e40).opacity(light ? 0.09 : 0.16), radius: 14, y: 7)
        }
    }

    func primaryAction() -> some View {
        type(15, .semibold).padding(.horizontal, 19).frame(height: 43)
            .background(LinearGradient(colors: [Color(0x288cff),Color(0x0064e5)], startPoint: .top, endPoint: .bottom), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.35)))
            .shadow(color: Color(0x167aff).opacity(0.26), radius: 9, y: 5)
    }
}

struct Glow: View {
    let color: Color
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x:size.width/2,y:size.height/2)
            let path = Path(ellipseIn:CGRect(x:0,y:0,width:2,height:2))
            context.fill(path,with:.radialGradient(Gradient(colors:[color,color.opacity(0.64),color.opacity(0.28),.clear]),center:CGPoint(x:1,y:1), startRadius:0,endRadius:1))
        }.allowsHitTesting(false)
    }
}

struct Lights: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach([0xff5e57,0xffbd2e,0x28c840], id: \.self) { color in
                Circle().fill(Color(color)).frame(width: 13,height: 13)
                    .overlay(Circle().strokeBorder(.black.opacity(0.09)))
            }
        }.opacity(CommandLine.arguments.contains("--live") ? 0 : 1)
    }
}

struct Glyph: View {
    let icon: String
    let size: CGFloat
    let tint: Color
    init(_ name: String, _ size: CGFloat = 17, _ tint: Color = .white) {
        icon = name
        self.size = size
        self.tint = tint
    }
    var body: some View {
        Image(systemName: icon).symbolRenderingMode(.monochrome).type(size,.medium,tint)
    }
}

@MainActor
enum Artwork {
    static func asset(_ name: String) -> CGImage {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let path = folder.appending(path: "../../Sources/CheckIn/Media/" + name)
        guard let source = CGImageSourceCreateWithURL(path as CFURL,nil),
              let image = CGImageSourceCreateImageAtIndex(source,0,nil) else { fatalError("Run from Design/Mockups") }
        return image
    }
    static let car = asset("bmw-g30-studio.webp")
    static let logo = asset("CheckIn.png")
}

struct Identity: View {
    var light = false
    var body: some View {
        HStack(spacing: 11) {
            Image(decorative: Artwork.logo, scale: 2).resizable().frame(width: 39,height: 39)
                .clipShape(.rect(cornerRadius: 11))
            Text("Чек-ин").tracking(-0.7).type(23,.bold,light ? .ink : .white)
        }
    }
}

struct StudioCar: View {
    let width: CGFloat
    var light = false
    var lit = true
    var body: some View {
        let height = width * 555 / 1220
        ZStack {
            Glow(color:light ? Color(0x6e8ab7).opacity(0.65) : Color(0x88ccff).opacity(0.46))
                .frame(width: width * 1.14, height: height * 0.34)
                .rotationEffect(.degrees(-3)).offset(y: height * 0.37)
            Glow(color:Color.black.opacity(light ? 0.65 : 0.96))
                .frame(width: width * 1.02, height: height * 0.19)
                .rotationEffect(.degrees(-3)).offset(x: -7,y: height * 0.38)
            Image(decorative: Artwork.car, scale: 1).resizable()
                .frame(width: width,height: height)
                .overlay {
                    Canvas { c, _ in
                        c.scaleBy(x: width / 1220, y: width / 1220)
                        for (x,y,r) in [(76.0,291.0,58.0),(391,294,70),(469,288,72)] {
                            let center = CGPoint(x: x,y: y)
                            let rect = CGRect(x: x-r,y: y-r,width: r*2,height: r*2)
                            c.fill(Path(ellipseIn: rect),with: .radialGradient(Gradient(colors: [Color(0xe7fcff), Color(0x62cbff).opacity(0.67),Color(0x3fafff).opacity(0.19), .clear]),center:center,startRadius:4,endRadius:r))
                            c.fill(Path(ellipseIn: CGRect(x:x-10,y:y-8,width:20,height:16)),with:.color(.white))
                        }
                        var p = Path()
                        p.move(to: CGPoint(x:337,y:285))
                        p.addLine(to: CGPoint(x:522,y:266))
                        p.move(to: CGPoint(x:67,y:268))
                        p.addLine(to: CGPoint(x:91,y:279))
                        c.stroke(p,with:.color(Color(0xc1efff)),lineWidth:5)
                    }.opacity(lit ? 1 : 0)
                }
        }.frame(width: width,height: height)
    }
}

struct IconBubble: View {
    let name: String
    var light = false
    var tint: Color?
    var body: some View {
        Glyph(name,17,tint ?? (light ? .ink : .white))
            .frame(width: 42,height: 42).pane(25,light:light,fill:0.10)
    }
}
