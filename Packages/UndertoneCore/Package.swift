// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "UndertoneCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "UndertoneCore", targets: ["UndertoneCore"])],
    targets: [
        .target(name: "UndertoneCore"),
        .testTarget(name: "UndertoneCoreTests", dependencies: ["UndertoneCore"]),
    ]
)
