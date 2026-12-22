import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Derive the macOS and watchOS icons from the full-bleed iOS artwork.
let root = URL(filePath: FileManager.default.currentDirectoryPath)
let directory = root.appending(path: "Resources/Brand.xcassets/AppIcon.appiconset")
let mobile = directory.appending(path: "mobile.png")
guard let source = CGImageSourceCreateWithURL(mobile as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      image.width == 1024, image.height == 1024,
      [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
else { fatalError("Expected an opaque 1024×1024 PNG at \(mobile.path)") }

var icons = [[String: String]]()
func writeIcon(to url: URL, size: Int, macOS: Bool) throws {
    let alphaInfo: CGImageAlphaInfo = macOS ? .premultipliedLast : .noneSkipLast
    guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil),
          let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace, bitmapInfo: alphaInfo.rawValue)
    else { fatalError("Icon creation failed") }

    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let margin = bounds.width * (macOS ? 0.09 : 0.07)
    let artwork = bounds.insetBy(dx: margin, dy: margin)
    if macOS {
        context.clear(bounds)
        let radius = artwork.width * 0.22
        context.addPath(CGPath(roundedRect: artwork, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
    } else {
        // The watch applies a circular mask to this edge-to-edge yellow field.
        context.setFillColor(red: 1, green: 226.0 / 255, blue: 138.0 / 255, alpha: 1)
        context.fill(bounds)
    }
    context.interpolationQuality = .high
    context.draw(image, in: artwork)
    guard let raster = context.makeImage() else { fatalError("Missing icon") }
    CGImageDestinationAddImage(output, raster, nil)
    guard CGImageDestinationFinalize(output) else { fatalError("Cannot write icon") }
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "mac-\(size)@\(scale)x.png"
        try writeIcon(to: directory.appending(path: name), size: size * scale, macOS: true)
        icons.append(["idiom":"mac", "size":"\(size)x\(size)", "scale":"\(scale)x", "filename":name])
    }
}
icons.append(["idiom":"universal", "size":"1024x1024", "platform":"ios", "filename":"mobile.png"])
let info: [String: Any] = ["author":"xcode", "version":1]
let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys]
try JSONSerialization.data(withJSONObject: ["info":info], options: options)
    .write(to: directory.deletingLastPathComponent().appending(path: "Contents.json"))
try JSONSerialization.data(withJSONObject: ["info":info, "images":icons], options: options)
    .write(to: directory.appending(path: "Contents.json"))

let watch = root.appending(path: "Watch/Brand.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
try writeIcon(to: watch.appending(path: "watch.png"), size: 1024, macOS: false)
let watchIcon = ["idiom": "universal", "platform": "watchos", "size": "1024x1024", "filename": "watch.png"]
try JSONSerialization.data(withJSONObject: ["info": info], options: options)
    .write(to: watch.deletingLastPathComponent().appending(path: "Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": info, "images": [watchIcon]], options: options)
    .write(to: watch.appending(path: "Contents.json"))
