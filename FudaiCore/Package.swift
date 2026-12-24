// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "FudaiCore",
    platforms: [.iOS(.v15)],
    products: [.library(name: "FudaiCore", targets: ["FudaiCore"])],
    targets: [
        .target(name: "FudaiCore", path: "Sources/FudaiCore")
    ]
)
