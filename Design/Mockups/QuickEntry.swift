import SwiftUI

struct QuickEntryConcept: View {
    @Binding var lit: Bool
    let back: () -> Void
    @State private var amount = "2 878,40"
    @State private var liters = "40,00"
    @State private var distance = "84 312"
    @State private var full = true
    @State private var grade = "АИ-95"

    var body: some View {
        ZStack(alignment:.topLeading) {
            LinearGradient(colors: [Color(0xfdfdfd),Color(0xe6edf8),Color(0xc6d8ee)],startPoint:.topLeading,endPoint:.bottomTrailing)
            Glow(color:Color(0x88abdb).opacity(0.65)).frame(width:1460,height:680).offset(x:-320,y:70)
            Glow(color:.white.opacity(0.98)).frame(width:1340,height:314).offset(x:-300,y:410)
            VStack(spacing:0) {
                HStack(spacing:24) {
                    Lights().padding(.trailing,12)
                    Identity(light:true)
                    Spacer()
                    HStack(spacing:0) {
                        ForEach(["Гараж","Журнал","Аналитика","Сервис"],id:\.self) { title in
                            Text(title).type(15,title == "Гараж" ? .semibold : .medium,title == "Гараж" ? .ink : .steel)
                                .padding(.horizontal,21).frame(height:36)
                                .background(.white.opacity(title == "Гараж" ? 0.98 : 0),in:.capsule)
                                .shadow(color:.black.opacity(title == "Гараж" ? 0.12 : 0),radius:4,y:2)
                        }
                    }.padding(4).background(Color(0x394b69).opacity(0.075),in:.capsule)
                    Spacer()
                    IconBubble(name:"magnifyingglass",light:true)
                    IconBubble(name:"gearshape",light:true)
                }.padding(.horizontal,28).frame(height:84)
                HStack(spacing:26) {
                    vehicle
                    editor.frame(width:420)
                }.padding(.horizontal,26).padding(.bottom,25)
            }.frame(width:1200,height:776)
        }.frame(width:1200,height:776,alignment:.topLeading).clipped()
    }

    var vehicle: some View {
        VStack(spacing:0) {
            HStack(spacing:14) {
                VStack(alignment:.leading,spacing:5) {
                    HStack { Text("BMW 530i").tracking(-1.3).type(35,.semibold,.ink); Glyph("chevron.down",14,.steel) }
                    Text("G30   ·   2020   ·   xDrive").type(15,.medium,.steel)
                }
                Spacer()
                Button { lit.toggle() } label: { IconBubble(name:"headlight.high.beam",light:true,tint:lit ? Color(0x096ae7) : .steel) }
                    .buttonStyle(.plain)
                IconBubble(name:"camera",light:true)
            }.padding(.horizontal,18).padding(.top,23)
            ZStack {
                Text("530i").tracking(-15).font(.system(size:256,weight:.bold,design:.rounded))
                    .foregroundStyle(LinearGradient(colors:[.white.opacity(0.85),.white.opacity(0.05)],startPoint:.top,endPoint:.bottom))
                    .offset(y:-83)
                StudioCar(width:672,light:true,lit:lit).offset(y:48)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            HStack(spacing:0) {
                readout("gauge.with.dots.needle.50percent","Пробег","84 312","км")
                divider
                readout("fuelpump","Расход","8,4","л/100 км")
                divider
                readout("wrench.and.screwdriver","До ТО","5 688","км")
            }.frame(height:111).pane(26,light:true).padding(.bottom,1)
        }
    }
    var divider: some View { Rectangle().fill(Color.ink.opacity(0.11)).frame(width:1,height:54) }
    func readout(_ icon:String,_ title:String,_ value:String,_ unit:String) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack { Glyph(icon,15,.steel); Text(title).type(14,.medium,.steel) }
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(value).type(24,.semibold,.ink)
                Text(unit).type(14,.medium,.steel)
            }
        }.frame(maxWidth:.infinity)
    }
    var editor: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Glyph("fuelpump.fill",17,Color(0x096be5)).frame(width:39,height:39).background(Color(0x1573ff).opacity(0.1),in:.circle)
                Text("Заправка").type(23,.semibold,.ink)
                Spacer()
                Button(action:back) { Glyph("xmark",14,.steel).frame(width:31,height:31).background(.black.opacity(0.05),in:.circle) }.buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
            }
            HStack { Text("Сегодня, 09:41").type(14,.medium,.steel); Glyph("chevron.down",10,.steel) }.padding(.top,22)
            HStack(alignment:.firstTextBaseline,spacing:6) {
                TextField("0",text:$amount).textFieldStyle(.plain).type(48,.semibold,.ink).fixedSize()
                Text("₽").type(34,.medium,.steel)
            }.padding(.top,3)
            HStack(spacing:4) {
                ForEach(["АИ-92","АИ-95","АИ-98","ДТ"],id:\.self) { label in
                    Button { grade = label } label: {
                    Text(label).type(14,.semibold,label == grade ? Color(0x0864da) : .steel)
                        .frame(maxWidth:.infinity).frame(height:34)
                        .background(.white.opacity(label == grade ? 1 : 0),in:.capsule)
                        .shadow(color: .black.opacity(label == grade ? 0.1 : 0),radius:3,y:2)
                    }.buttonStyle(.plain)
                }
            }.padding(4).background(.black.opacity(0.054),in:.capsule).padding(.vertical,22)
            field("drop","Объём",$liters,"л")
            rule
            HStack {
                Glyph("rublesign.circle",17,.steel).frame(width:24)
                Text("Цена за литр").type(15,.regular,.steel)
                Spacer()
                Text(price).type(16,.medium,.steel)
            }.frame(height:51)
            rule
            field("speedometer","Пробег",$distance,"км")
            rule
            HStack {
                Glyph("fuelpump",17,.steel).frame(width:24)
                Text("Полный бак").type(15,.medium,.ink)
                Spacer()
                Button { full.toggle() } label: {
                    Capsule().fill(full ? Color(0x287efa) : .gray).frame(width:38,height:23)
                        .overlay(alignment:full ? .trailing : .leading) { Circle().fill(.white).frame(width:19,height:19).padding(2) }
                }.buttonStyle(.plain)
            }.frame(height:54)
            rule
            HStack {
                Glyph("doc.viewfinder",17,Color(0x0c68da)).frame(width:24)
                Text("Прикрепить чек").type(15,.medium,Color(0x0c68da))
                Spacer()
                Glyph("plus",15,Color(0x0c68da))
            }.frame(height:54)
            Spacer(minLength:12)
            Button(action:back) {
                HStack {
                    Spacer()
                    Text("Сохранить")
                    Text("⌘ ↩").type(12,.medium).padding(.horizontal,6).padding(.vertical,3).background(.white.opacity(0.16),in:.rect(cornerRadius:6))
                    Spacer()
                }.primaryAction()
            }.buttonStyle(.plain).keyboardShortcut(.return,modifiers:.command)
        }.padding(28).pane(31,light:true)
    }
    var rule: some View { Rectangle().fill(Color.ink.opacity(0.095)).frame(height:1) }
    var price: String {
        func parse(_ s:String) -> Double { Double(s.replacingOccurrences(of:" ",with:"").replacingOccurrences(of:",",with:".")) ?? 0 }
        guard parse(liters)>0 else { return "—" }
        return String(format:"%.2f ₽",parse(amount)/parse(liters)).replacingOccurrences(of:".",with:",")
    }
    func field(_ icon:String,_ label:String,_ value:Binding<String>,_ unit:String) -> some View {
        HStack {
            Glyph(icon,17,.steel).frame(width:24)
            Text(label).type(15,.medium,.ink)
            Spacer()
            TextField("",text:value).textFieldStyle(.plain).multilineTextAlignment(.trailing).type(17,.semibold,.ink).frame(width:134)
            Text(unit).type(15,.regular,.steel)
        }.frame(height:53)
    }
}
