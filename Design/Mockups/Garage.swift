import SwiftUI

struct GarageConcept: View {
    @Binding var lit: Bool
    let add: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(0x16283f), Color(0x0b1423),Color(0x080d16)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Glow(color:Color(0x699ad2).opacity(0.54)).frame(width:1150,height:670).offset(x:340,y:-100)
            Glow(color:Color(0x95cdff).opacity(0.29)).frame(width:1050,height:150).offset(x:400,y:276)
            HStack(spacing: 0) {
                Rail().frame(width:218).padding(10)
                VStack(spacing: 0) {
                    HStack(spacing: 13) {
                        Text("Гараж").type(19,.semibold)
                        Spacer()
                        IconBubble(name:"magnifyingglass")
                        Button(action:add) {
                            HStack(spacing: 7) { Glyph("plus",14); Text("Добавить") }.primaryAction()
                        }.buttonStyle(.plain).keyboardShortcut("n")
                    }.frame(height: 81)
                    ZStack(alignment:.topLeading) {
                        StudioCar(width: 692,lit:lit).offset(x:217,y:50)
                        VStack(alignment:.leading,spacing: 0) {
                            HStack(spacing: 12) {
                                Text("BMW 530i").tracking(-2.2).type(49,.semibold)
                                Glyph("chevron.down",16,.quiet)
                            }
                            Text("G30   ·   2020   ·   xDrive").type(16,.medium,.quiet).padding(.top,3)
                            metric("Пробег","84 312","км").padding(.top,42)
                            metric("Расход топлива","8,4","л/100 км").padding(.top,24)
                            metric("До следующего ТО","5 688","км").padding(.top,24)
                        }.padding(.top,23)
                        HStack(spacing:10) {
                            Spacer()
                            Button { lit.toggle() } label: {
                                IconBubble(name:"headlight.high.beam",tint:lit ? .sky : .quiet)
                            }.buttonStyle(.plain)
                            IconBubble(name:"camera")
                        }.padding(.top,20)
                    }.frame(maxWidth:.infinity,minHeight:386,maxHeight:386,alignment:.topLeading)
                    HStack(spacing:18) {
                        CostPanel()
                        ActivityPanel()
                    }.frame(height:275)
                    Spacer()
                }.padding(.leading,24).padding(.trailing,32)
            }.frame(width:1200,height:776)
        }.frame(width:1200,height:776,alignment:.topLeading).clipped()
    }

    func metric(_ caption: String,_ value: String,_ unit: String) -> some View {
        VStack(alignment:.leading,spacing: 4) {
            Text(caption).type(14,.regular,.quiet)
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(value).tracking(-0.6).type(26,.semibold)
                Text(unit).type(15,.medium,.quiet)
            }
        }
    }
}

private struct Rail: View {
    var body: some View {
        VStack(alignment:.leading,spacing: 0) {
            Lights().padding(.top,17).padding(.leading,14)
            Identity().padding(.top,33).padding(.leading,11)
            VStack(spacing: 5) {
                nav("car.side.fill","Гараж",true)
                nav("book.closed","Журнал")
                nav("chart.xyaxis.line","Аналитика")
                nav("wrench.and.screwdriver","Обслуживание")
                nav("doc.text","Документы")
            }.padding(.top,31)
            Spacer()
            HStack(spacing: 9) {
                Glyph("checkmark.icloud",18,.quiet)
                Text("Синхронизировано").type(13,.regular,.quiet)
            }.padding(.leading,13).padding(.bottom,19)
            Rectangle().fill(.white.opacity(0.10)).frame(height:1).padding(.horizontal,9)
            nav("gearshape","Настройки").padding(.top,10)
        }.padding(.horizontal,11).padding(.bottom,11)
            .background(Color(0x0d1728).opacity(0.46),in:.rect(cornerRadius:24)).pane(24,fill:0.047)
    }
    func nav(_ symbol:String,_ label:String,_ active:Bool = false) -> some View {
        HStack(spacing: 11) {
            Glyph(symbol,17,active ? .sky : Color(0xc1ccdd)).frame(width:24)
            Text(label).type(15,active ? .semibold : .regular,active ? .white : Color(0xe2e8f3))
            Spacer()
        }.padding(.horizontal,12).frame(height:42)
            .background(.white.opacity(active ? 0.115 : 0),in:.rect(cornerRadius:13))
    }
}

private struct CostPanel: View {
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("Расходы").type(18,.semibold)
                Spacer()
                HStack(spacing: 6) { Text("Декабрь").type(14,.medium,.quiet); Glyph("chevron.down",10,.quiet) }
            }
            HStack(alignment:.firstTextBaseline,spacing:12) {
                Text("11 030,50 ₽").tracking(-1.1).type(33,.semibold)
                HStack(spacing:3) { Glyph("arrow.down.right",11,Color(0x6ee6bf)); Text("12%").type(14,.medium,Color(0x6ee6bf)) }
            }.padding(.top,15)
            SpendingChart().padding(.top,17)
            HStack {
                ForEach(["1 дек","5","10","15","20","25","31"],id:\.self) { item in
                    if item != "1 дек" { Spacer() }
                    Text(item).type(12,.regular,.quiet)
                }
            }.padding(.top,7)
        }.padding(23).frame(maxWidth:.infinity,maxHeight:.infinity).pane(24)
    }
}

private struct SpendingChart: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            for i in 0...3 {
                var grid = Path()
                let y = h * CGFloat(i) / 3
                grid.move(to:CGPoint(x:0,y:y))
                grid.addLine(to:CGPoint(x:w,y:y))
                context.stroke(grid,with:.color(.white.opacity(0.12)),style:StrokeStyle(lineWidth:1,dash:[3,5]))
            }
            let values: [CGFloat] = [0.03,0.12,0.12,0.25,0.26,0.48,0.48,0.51,0.7,0.72,0.91]
            var line = Path()
            var last = CGPoint(x:0,y:h)
            for (i,n) in values.enumerated() {
                let point = CGPoint(x: w * CGFloat(i) / 15, y: h * (1-n))
                if i == 0 { line.move(to:point) }
                else {
                    let mid = (last.x + point.x) / 2
                    line.addCurve(to:point,control1:CGPoint(x:mid,y:last.y),control2:CGPoint(x:mid,y:point.y))
                }
                last = point
            }
            var area = line
            area.addLine(to:CGPoint(x:last.x,y:h))
            area.addLine(to:CGPoint(x:0,y:h))
            area.closeSubpath()
            context.fill(area,with:.linearGradient(Gradient(colors:[Color(0x4caaff).opacity(0.52),.clear]),startPoint:.zero,endPoint:CGPoint(x:0,y:h)))
            context.stroke(line,with:.color(.sky),lineWidth:3)
            for (r,a) in [(10.0,0.2),(5,1.0)] {
                context.fill(Path(ellipseIn:CGRect(x:last.x-r,y:last.y-r,width:r*2,height:r*2)),with:.color(Color.sky.opacity(a)))
            }
        }
    }
}

private struct ActivityPanel: View {
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack { Text("Последние записи").type(18,.semibold); Spacer(); Text("Все").type(14,.medium,.sky); Glyph("chevron.right",11,.sky) }
            Spacer()
            line("fuelpump.fill",.sky,"Заправка","Сегодня, 09:41  ·  АИ-95","2 878,40 ₽")
            Divider().overlay(.white.opacity(0.08)).padding(.leading,56)
            line("drop.fill",Color(0x59dfd0),"Мойка","Вчера, 17:20","1 150 ₽")
            Divider().overlay(.white.opacity(0.08)).padding(.leading,56)
            line("wrench.and.screwdriver.fill",Color(0xffbc75),"Замена масла","16 дек  ·  83 940 км","5 780 ₽")
        }.padding(.horizontal,23).padding(.top,23).padding(.bottom,11).frame(maxWidth:.infinity,maxHeight:.infinity).pane(24)
    }
    func line(_ icon:String,_ color:Color,_ title:String,_ note:String,_ value:String) -> some View {
        HStack(spacing:13) {
            Glyph(icon,17,color).frame(width:41,height:41).background(color.opacity(0.13),in:.circle)
            VStack(alignment:.leading,spacing:4) { Text(title).type(15,.medium); Text(note).type(13,.regular,.quiet) }
            Spacer()
            Text(value).type(16,.semibold)
        }.frame(height:68)
    }
}
