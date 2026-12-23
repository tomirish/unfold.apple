// swift-tools-version: 6.2
import PackageDescription

// The rough run's first layer. `Sources/Rough/Kit` is a link to UnfoldKit's own sources, compiled
// into this module so that `Task.sleep` in them means the one in VirtualTime.swift.
let package = Package(
    name: "Rough",
    platforms: [.macOS(.v26)],
    targets: [.executableTarget(name: "Rough")]
)
