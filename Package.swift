// swift-tools-version: 6.3
import PackageDescription
let package = Package(
    name: "CheckIn", platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "GarageCore", targets: ["GarageCore"]), .executable(name: "CheckIn", targets: ["CheckIn"])],
    dependencies: [
        .package(url: "https://github.com/dadg-tech/dadg-brand.git", from: "0.1.0"),
        .package(url: "https://github.com/dadg-tech/dadg-id-swift.git", from: "0.1.0"),
    ],
    targets: [
        .target(
            name: "GarageCore",
            dependencies: [
                .product(name: "DADGBrand", package: "dadg-brand"),
                .product(name: "DADGID", package: "dadg-id-swift"),
            ]
        ),
        .executableTarget(name: "CheckIn", dependencies: ["GarageCore"], resources: [.process("Media")]),
        .testTarget(name: "GarageCoreTests", dependencies: ["GarageCore"])
    ]
)
