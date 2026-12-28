// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "stoke",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "stoke", targets: ["stoke"])
    ],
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
                .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
            ]
        ),
        .executableTarget(
            name: "stoke",
            dependencies: ["StokeCore"],
            // The loader is compiled for the simulator at `stoke start`, so its source travels inside the binary.
            resources: [.embedInCode("Loader/StokeLoader.m"), .embedInCode("Loader/StokeTree.m")]
        ),
        .testTarget(name: "StokeCoreTests", dependencies: ["StokeCore"], resources: [.copy("Readings")]),
        // Runs the built `stoke` binary, which `swift test` builds with every other target.
        .testTarget(name: "E2E"),
    ]
)
