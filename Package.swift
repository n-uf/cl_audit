// swift-tools-version: 6.0
// cl_audit's parts that stand on their own, as a SwiftPM package: for an editor (SourceKit-LSP) and for a quick typecheck after an edit
// (`swift build`, or `scripts/package.sh`, which checks this file too). It ships nothing: build.sh is what builds cl_audit.app, with its own
// flags (-Osize, -application-extension, the symbol files, the signing), and the app itself (Sources/, still the Swift 5 mode) isn't here.
//
//   audit_ui          Modules/audit_ui/: every view of the app's
//   DockTile          the Dock tile plug-in (DockTile/)
//   AuditIconHost     the program of every profile's Dock icon app (IconHost/)
//   cl_audit_widget   the widget (Widget/), only with CL_AUDIT_WIDGET=1: it starts on macOS 14, and SwiftPM has one macOS for a whole
//                     package. The others start on 13
//
// The last three share a few of the app's own files (scripts/dock-programs.sh, build.sh), and SwiftPM lets a file be in one target only. The
// Dock icon host has the files themselves; the others have links to them, in SwiftPM/<target>/. scripts/static-gates.sh package fails when a
// list here isn't the recipe's.
//
// cl_kit and cl_ui are the vendored tags (Vendor/CL_KIT and CL_UI name them), or the checkouts CL_KIT_LOCAL and CL_UI_LOCAL name, as in
// scripts/modules.sh. No target here holds agent-usage's library, so AGENT_USAGE_LOCAL is cl_kit's own manifest's to read and changes nothing
// that is built. No target has `unsafeFlags`.
import Foundation
import PackageDescription

/// Where a library is: the checkout `local` names, else the vendored tag Vendor/`pin` names.
func library(_ name: String, _ pin: String, local: String) -> Package.Dependency {
    if let path = Context.environment[local], !path.isEmpty { return .package(name: name, path: path) }
    guard let line = try? String(contentsOfFile: Context.packageDirectory + "/Vendor/" + pin, encoding: .utf8), let tag = line.split(separator: " ").first else {
        fatalError("no Vendor/\(pin): run scripts/vendor.sh")
    }
    return .package(name: name, path: "Vendor/\(name)-\(tag)")
}

func kit(_ names: String...) -> [Target.Dependency] { names.map { .product(name: $0, package: "cl_kit") } }
func ui(_ names: String...) -> [Target.Dependency] { names.map { .product(name: $0, package: "cl_ui") } }

let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]
/// A target of files that lie in several folders is one at the top of the repository: SwiftPM then looks through all of it, and asks about every
/// file there that isn't one of the target's. These are told apart here: whatever is beside `mine` (files, or whole folders), at the top and in
/// the folders `mine` has files in.
func beside(_ mine: [String]) -> [String] {
    func names(_ folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: Context.packageDirectory + "/" + folder)) ?? []).sorted() }
    func look(_ folder: String) -> [String] {
        names(folder).flatMap { name -> [String] in
            let path = folder + name
            if mine.contains(path) { return [] }
            return mine.contains { $0.hasPrefix(path + "/") } ? look(path + "/") : [path]
        }
    }
    return look("")
}

// What draws a Dock tile (tile_sources, scripts/dock-programs.sh), and what the host has besides (host_sources)
let tile = ["DockTile/TileView.swift", "Sources/PluginProfile.swift", "Sources/DockTile.swift", "Sources/DockMenu.swift", "Sources/ClQuick.swift",
            "Sources/SafeRead.swift", "Sources/Painter.swift", "Sources/IconDesigns.swift", "Sources/StatusStyles.swift", "Sources/TileCountdown.swift",
            "Sources/StatusRecord.swift", "Sources/StatusFace.swift", "Sources/ClaudeStatus.swift", "Sources/AuditIPC.swift"]
let host = ["Sources/IconHostNotes.swift", "Sources/ManagerOpen.swift", "Sources/TrashWatch.swift"]
let plugIn = ["DockTile/Plugin.swift", "SwiftPM/DockTile"], iconApp = ["IconHost"] + tile + host
let widgetFiles = ["Widget/CapacityWidgetFeed.swift", "Widget/Widget.swift", "Widget/WidgetViews.swift", "SwiftPM/cl_audit_widget"]

var targets: [Target] = [
    .target(name: "audit_ui", dependencies: ui("CLUI", "CLUITokens") + kit("ProfileCore", "AddressPrivacy", "MenuRows"), path: "Modules/audit_ui", swiftSettings: strict),
    .target(name: "DockTile", dependencies: ui("CLUITokens") + kit("ProfileCore"), path: ".", exclude: beside(plugIn), sources: plugIn,
            swiftSettings: strict),
    .executableTarget(name: "AuditIconHost", dependencies: ui("CLUITokens") + kit("ProfileCore", "AppLifecycle"), path: ".", exclude: beside(iconApp),
                      sources: iconApp, swiftSettings: strict, linkerSettings: [.linkedFramework("ServiceManagement")]),
]
let widget = Context.environment["CL_AUDIT_WIDGET"] == "1"
if widget {
    targets.append(.executableTarget(name: "cl_audit_widget", dependencies: ["audit_ui"] + kit("ProfileCore"), path: ".", exclude: beside(widgetFiles),
                                     sources: widgetFiles, swiftSettings: strict))
}

let package = Package(
    name: "cl_audit",
    platforms: [.macOS(widget ? .v14 : .v13)],
    products: [.library(name: "audit_ui", targets: ["audit_ui"]), .library(name: "DockTile", targets: ["DockTile"]), .executable(name: "AuditIconHost", targets: ["AuditIconHost"])],
    dependencies: [library("cl_kit", "CL_KIT", local: "CL_KIT_LOCAL"), library("cl_ui", "CL_UI", local: "CL_UI_LOCAL")],
    targets: targets,
    swiftLanguageModes: [.v6]
)
