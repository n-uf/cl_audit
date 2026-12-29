// swift-tools-version: 6.0
// cl_ui as a SwiftPM package: the same sources scripts/modules.sh builds with swiftc.
//
//   CLUITokens   the look as values (faces, scales, level colours, stripes). No SwiftUI, so a Dock tile plug-in can link it alone
//   CLUI         the look as SwiftUI views, over CLUITokens (which it re-exports)
//   cl_ui        nothing of its own: the name the apps already import, re-exporting CLUI
//
// No target has `unsafeFlags` (a package with them can't be a dependency by version). That both libraries are safe for an app
// extension is proved from outside: scripts/check-package.sh builds them with -application-extension.
import PackageDescription

let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]

let package = Package(
    name: "cl_ui",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "CLUITokens", targets: ["CLUITokens"]),
        .library(name: "CLUI", targets: ["CLUI"]),
        .library(name: "cl_ui", targets: ["cl_ui"]),
    ],
    targets: [
        .target(name: "CLUITokens", path: "Sources/CLUITokens", swiftSettings: strict),
        .target(name: "CLUI", dependencies: ["CLUITokens"], path: "Sources/CLUI", swiftSettings: strict),
        .target(name: "cl_ui", dependencies: ["CLUI"], path: "Sources/cl_ui", swiftSettings: strict),
        // every control in every state, and what must hold for each; drawn by Gallery/Bench and asserted by Tests
        .target(name: "CLUIAudit", dependencies: ["cl_ui"], path: "Gallery/Audit", swiftSettings: strict),
        .testTarget(name: "CLUITests", dependencies: ["CLUIAudit", "cl_ui"], path: "Tests/CLUITests", swiftSettings: strict),
    ],
    swiftLanguageModes: [.v6]
)
