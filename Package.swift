// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Neptune",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Neptune", path: "Sources/Neptune")
    ]
)
