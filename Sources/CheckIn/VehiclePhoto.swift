import CoreImage
import GarageCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct VehiclePhoto: Sendable {
    let original: Data
    let cutout: Data?

    /// Decode with the orientation applied, then encode pixels only (no EXIF or GPS).
    static func prepare(_ data: Data) throws -> Self {
        guard data.count <= 30 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary),
              let original = encode(image, type: .jpeg) else {
            throw GarageError("Выберите фотографию до 30 МБ.")
        }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        do {
            try handler.perform([request])
            guard let mask = request.results?.first, !mask.allInstances.isEmpty else {
                return Self(original: original, cutout: nil)
            }
            let pixels = try mask.generateMaskedImage(ofInstances: mask.allInstances, from: handler, croppedToInstancesExtent: true)
            let frame = CIImage(cvPixelBuffer: pixels)
            let context = CIContext()
            let scaled = frame.transformed(by: .init(scaleX: 0.7, y: 0.7))
            for candidate in [frame, scaled] {
                if let photo = context.createCGImage(candidate, from: candidate.extent),
                   let png = encode(photo, type: .png) {
                    return Self(original: original, cutout: png)
                }
            }
        } catch {
            // Vision may be unavailable, or the photo may have no distinct subject.
        }
        return Self(original: original, cutout: nil)
    }

    private static func encode(_ image: CGImage, type: UTType) -> Data? {
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(output), bytes.length <= 5_242_880 else { return nil }
        return bytes as Data
    }
}

struct VehiclePortrait: View {
    let image: CGImage
    let cutout: Bool
    var lights: [CGPoint]
    var lit: Bool
    var place: ((CGPoint) -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let photo = Image(decorative: image, scale: 2).resizable().scaledToFit()
        photo.clipShape(.rect(cornerRadius: cutout ? 0 : 18))
            .background {
                if cutout {
                    GeometryReader { geo in
                        photo.scaleEffect(x: 1, y: -1)
                            .mask(LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .clear, location: 0.24)],
                                                startPoint: .top, endPoint: .bottom))
                            .opacity(0.16).offset(y: geo.size.height * 0.96)
                        Ellipse().fill(RadialGradient(colors: [.black.opacity(scheme == .dark ? 0.92 : 0.68), .clear],
                                                     center: .center, startRadius: 0, endRadius: geo.size.width / 2))
                            .frame(width: geo.size.width, height: geo.size.width)
                            .scaleEffect(x: 1, y: 0.10)
                            .position(x: geo.size.width / 2, y: geo.size.height * 0.95)
                    }.allowsHitTesting(false)
                }
            }
            .overlay {
                GeometryReader { geo in
                    ForEach(Array(lights.prefix(2).enumerated()), id: \.offset) { _, point in
                        Circle().fill(RadialGradient(colors: [.white, .cyan.opacity(0.62), .clear],
                                                     center: .center, startRadius: 2, endRadius: geo.size.width * 0.085))
                            .frame(width: geo.size.width * 0.17)
                            .position(x: geo.size.width * point.x, y: geo.size.height * point.y)
                    }.opacity(lit ? 1 : 0)
                    if let place {
                        Color.clear.contentShape(.rect).onTapGesture { location in
                            guard geo.size.width > 0, geo.size.height > 0 else { return }
                            place(CGPoint(x: location.x / geo.size.width, y: location.y / geo.size.height))
                        }
                    }
                }
            }
    }
}

struct VehicleDrop: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            VehicleDrop(data: try readFile(file.file, limit: 30 * 1024 * 1024))
        }
        DataRepresentation(importedContentType: .image) { VehicleDrop(data: $0) }
    }
}
