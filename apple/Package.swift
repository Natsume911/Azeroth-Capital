// swift-tools-version: 5.9
//
// Azeroth Capital — native macOS app.
//
// The Rust engine is linked as a static XCFramework produced by
// `scripts/build-macos.sh`, which also generates `Generated/CapitalCore.swift`
// (UniFFI bindings). Run that script once before opening this package in
// Xcode or calling `swift build`.

import PackageDescription

let package = Package(
    name: "AzerothCapital",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AzerothCapital", targets: ["AzerothCapital"]),
    ],
    targets: [
        .binaryTarget(
            name: "CapitalCoreFFI",
            path: "Frameworks/CapitalCoreFFI.xcframework"
        ),
        .target(
            name: "CapitalCore",
            dependencies: ["CapitalCoreFFI"],
            path: "Generated"
        ),
        .executableTarget(
            name: "AzerothCapital",
            dependencies: ["CapitalCore"],
            path: "Sources/AzerothCapital",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("resolv"),
            ]
        ),
    ]
)
