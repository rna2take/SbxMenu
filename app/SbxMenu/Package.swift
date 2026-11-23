// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SbxMenu",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SbxMenu",
            path: "Sources/SbxMenu"
        )
    ]
)
