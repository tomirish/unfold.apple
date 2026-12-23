// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UnfoldKit",
    platforms: [.iOS(.v26), .macOS(.v26), .tvOS(.v26)],
    products: [.library(name: "UnfoldKit", targets: ["UnfoldKit"])],
    targets: [
        .target(name: "UnfoldKit"),
        .testTarget(
            name: "UnfoldKitTests",
            dependencies: ["UnfoldKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
