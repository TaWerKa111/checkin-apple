import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Derive the iOS, macOS, and watchOS icons from the standard Check-in BMW silhouette artwork.
let root = URL(filePath: FileManager.default.currentDirectoryPath)
let logo = root.appending(path: "Sources/CheckIn/Media/CheckIn.png")
guard let source = CGImageSourceCreateWithURL(logo as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { fatalError("Missing application mark at \(logo.path)") }

let directory = root.appending(path: "Resources/Brand.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

var icons = [[String: String]]()
func writeIcon(to url: URL, size: Int, macOS: Bool, inset: CGFloat = 0) throws {
    let alphaInfo: CGImageAlphaInfo = macOS ? .premultipliedLast : .noneSkipLast
    guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil),
          let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace, bitmapInfo: alphaInfo.rawValue)
    else { fatalError("Icon creation failed") }

    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    let margin = bounds.width * inset
    let artwork = bounds.insetBy(dx: margin, dy: margin)
    if macOS {
        context.clear(bounds)
    } else {
        context.setFillColor(red: 0.04, green: 0.08, blue: 0.14, alpha: 1)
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
        try writeIcon(to: directory.appending(path: name), size: size * scale, macOS: true, inset: 0.09)
        icons.append(["idiom":"mac", "size":"\(size)x\(size)", "scale":"\(scale)x", "filename":name])
    }
}
try writeIcon(to: directory.appending(path: "mobile.png"), size: 1024, macOS: false)
icons.append(["idiom":"universal", "size":"1024x1024", "platform":"ios", "filename":"mobile.png"])
let info: [String: Any] = ["author":"xcode", "version":1]
let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys]
try JSONSerialization.data(withJSONObject: ["info":info], options: options)
    .write(to: directory.deletingLastPathComponent().appending(path: "Contents.json"))
try JSONSerialization.data(withJSONObject: ["info":info, "images":icons], options: options)
    .write(to: directory.appending(path: "Contents.json"))

let watch = root.appending(path: "Watch/Brand.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
try writeIcon(to: watch.appending(path: "watch.png"), size: 1024, macOS: false, inset: 0.07)
let watchIcon = ["idiom": "universal", "platform": "watchos", "size": "1024x1024", "filename": "watch.png"]
try JSONSerialization.data(withJSONObject: ["info": info], options: options)
    .write(to: watch.deletingLastPathComponent().appending(path: "Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": info, "images": [watchIcon]], options: options)
    .write(to: watch.appending(path: "Contents.json"))
