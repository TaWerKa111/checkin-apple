// swift-tools-version: 6.3
import Foundation
import PackageDescription

let coreOnly = ProcessInfo.processInfo.environment["CHECKIN_CORE_ONLY"] == "1"

var products: [Product] = [.library(name: "GarageCore", targets: ["GarageCore"])]
var targets: [Target] = [
    .target(
        name: "GarageCore",
        dependencies: [
            .product(name: "DADGBrand", package: "dadg-brand"),
            .product(name: "DADGID", package: "dadg-id-swift"),
        ]
    ),
    .testTarget(name: "GarageCoreTests", dependencies: ["GarageCore"]),
]
if !coreOnly {
    products.append(.executable(name: "CheckIn", targets: ["CheckIn"]))
    targets.append(.executableTarget(name: "CheckIn", dependencies: ["GarageCore"], resources: [.process("Media")]))
}

let package = Package(
    name: "CheckIn",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: products,
    dependencies: [
        .package(url: "https://github.com/dadg-tech/dadg-brand.git", from: "0.1.0"),
        .package(url: "https://github.com/dadg-tech/dadg-id-swift.git", from: "0.1.0"),
    ],
    targets: targets
)
