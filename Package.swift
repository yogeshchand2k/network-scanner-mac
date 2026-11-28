// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetworkScanner",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "NetworkScanner",
            path: "Sources/NetworkScanner",
            linkerSettings: [
                // Embeds Info.plist so the bare executable also identifies as a menu-bar (LSUIElement) app.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        )
    ]
)
