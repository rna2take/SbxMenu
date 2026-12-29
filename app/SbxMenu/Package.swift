// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SbxMenu",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SbxMenu",
            path: "Sources/SbxMenu"
        ),
        // `swift test` で、動く。ロジック（検証、許可、鍵、記録、ソケット、橋渡し）の、テスト。
        // 画面（承認ウィンドウ、メニュー、通知）は、自動では、確認できない（Tests/REQUIREMENTS.md の「手動の確認」）
        .testTarget(
            name: "SbxMenuTests",
            dependencies: ["SbxMenu"],
            path: "Tests/SbxMenuTests"
        ),
    ]
)
