import SwiftUI
import AppKit

struct Concepts: View {
    @State var entry: Bool
    @State var lights = true
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        ZStack {
            if entry {
                QuickEntryConcept(lit:$lights) { entry = false }
                    .environment(\.colorScheme,.light)
            } else {
                GarageConcept(lit:$lights) { entry = true }
                    .environment(\.colorScheme,.dark)
            }
        }.frame(width:1200,height:776)
            .clipShape(.rect(cornerRadius:26))
            .animation(reduced ? nil : .easeOut(duration:0.16),value:entry)
            .animation(reduced ? nil : .easeOut(duration:0.12),value:lights)
    }
}

@main
struct Render {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--live") {
            app.setActivationPolicy(.regular)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:776),styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Concepts(entry:false))
            let observer = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { _ in
                Task { @MainActor in NSApp.terminate(nil) }
            }
            let menu = NSMenu()
            let item = menu.addItem(withTitle:"Concepts",action:nil,keyEquivalent:"")
            let submenu = NSMenu()
            submenu.addItem(withTitle:"Quit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            item.submenu = submenu
            app.mainMenu = menu
            window.center()
            window.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps:true)
            withExtendedLifetime(observer) { app.run() }
        } else {
            for entry in [false,true] {
                let view = NSHostingView(rootView:Concepts(entry:entry))
                view.frame = NSRect(x:0,y:0,width:1200,height:776)
                let window = NSWindow(contentRect:view.frame,styleMask:.borderless,backing:.buffered,defer:false)
                window.appearance = NSAppearance(named:entry ? .aqua : .darkAqua)
                window.contentView = view
                view.layoutSubtreeIfNeeded()
                for scale in [1,2] {
                    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1200*scale,pixelsHigh:776*scale,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { fatalError() }
                    bitmap.size = view.bounds.size
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    let name = (scale == 1 ? "../../.build/" : "") + (entry ? "QuickEntry" : "Garage") + ".png"
                    try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name))
                }
            }
        }
    }
}
