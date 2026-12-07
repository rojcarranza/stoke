// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "stoke",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Exact: the edit check's answers depend on how this version parses Swift, so a new version is a reviewed change.
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")
    ],
    targets: [
        .target(
            name: "StokeCore",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),
        .testTarget(name: "StokeCoreTests", dependencies: ["StokeCore"]),
    ]
)
