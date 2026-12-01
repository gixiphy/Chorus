// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MenuBarTidyKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MenuBarTidyKit", targets: ["MenuBarTidyKit"]),
    ],
    targets: [
        .target(
            name: "MenuBarPrivate",
            publicHeadersPath: "include"
        ),
        .target(
            name: "MenuBarTidyKit",
            dependencies: ["MenuBarPrivate"],
            path: "Sources/MenuBarTidyCore"
        ),
        .testTarget(
            name: "MenuBarTidyKitTests",
            dependencies: ["MenuBarTidyKit"],
            path: "Tests/MenuBarTidyCoreTests"
        ),
    ]
)
