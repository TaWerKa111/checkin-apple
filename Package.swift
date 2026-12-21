// swift-tools-version: 6.4
import PackageDescription
let package = Package(
    name: "CheckIn", platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "GarageCore", targets: ["GarageCore"]), .executable(name: "CheckIn", targets: ["CheckIn"])],
    targets: [
        .target(name: "GarageCore"),
        .executableTarget(name: "CheckIn", dependencies: ["GarageCore"], resources: [.process("Media")]),
        .testTarget(name: "GarageCoreTests", dependencies: ["GarageCore"])
    ]
)
