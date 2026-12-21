#if os(macOS)
import SwiftUI
import ImageIO

struct ContinuityReceipt: NSViewRepresentable {
    let capture: QuickCaptureSession

    func makeNSView(context: Context) -> CameraButton {
        let button = CameraButton(image: NSImage(systemSymbolName: "iphone", accessibilityDescription: "Чек с iPhone") ?? NSImage(),
                                  target: nil, action: #selector(CameraButton.chooseDevice))
        button.target = button
        button.isBordered = false
        button.toolTip = "Снять чек на iPhone или iPad. Для PDF используется первая страница."
        return button
    }

    func updateNSView(_ button: CameraButton, context: Context) {
        button.capture = capture
        button.isEnabled = !capture.isBusy
    }

    final class CameraButton: NSButton, @MainActor NSServicesMenuRequestor {
        weak var capture: QuickCaptureSession?
        override var acceptsFirstResponder: Bool { true }

        @objc func chooseDevice() {
            guard window?.makeFirstResponder(self) == true else { return }
            let menu = NSMenu()
            let camera = NSMenuItem(title: "Импортировать с iPhone или iPad", action: nil, keyEquivalent: "")
            camera.identifier = NSMenuItem.importFromDeviceIdentifier
            menu.addItem(camera)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
        }

        override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                     returnType: NSPasteboard.PasteboardType?) -> Any? {
            if sendType == nil, let returnType, NSImage.imageTypes.contains(returnType.rawValue), isEnabled {
                return self
            }
            return super.validRequestor(forSendType: sendType, returnType: returnType)
        }

        func readSelection(from pboard: NSPasteboard) -> Bool {
            guard window != nil, let capture, !capture.isBusy else { return false }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2450
            ]
            for type in pboard.types ?? [] where NSImage.imageTypes.contains(type.rawValue) {
                guard let data = pboard.data(forType: type), data.count <= 50_000_000,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let jpg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.84]) else { continue }
                capture.readReceipt(jpg)
                return true
            }
            capture.error = "Снимите чек ещё раз или перетащите изображение в форму."
            return false
        }
    }
}
#endif
