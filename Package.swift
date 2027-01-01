// swift-tools-version: 5.9
import PackageDescription
import Foundation

// Set CIRCUITMAKER_APPKIT_EDITOR=1 to build without fetching CodeEdit.
let useCodeEdit = ProcessInfo.processInfo.environment["CIRCUITMAKER_APPKIT_EDITOR"] != "1"
let editorPackages: [Package.Dependency] = useCodeEdit ? [
    .package(url: "https://github.com/CodeEditApp/CodeEditSourceEditor.git", exact: "0.14.0"),
    .package(url: "https://github.com/CodeEditApp/CodeEditLanguages.git", from: "0.1.0")
] : []
let editorProducts: [Target.Dependency] = useCodeEdit ? [
    .product(name: "CodeEditSourceEditor", package: "CodeEditSourceEditor"),
    .product(name: "CodeEditLanguages", package: "CodeEditLanguages")
] : []

let package = Package(
    name: "CircuitMaker",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "CircuitMaker", targets: ["CircuitMaker"])],
    dependencies: editorPackages,
    targets: [
        .systemLibrary(name: "CZlib"),
        .target(name: "ECADCore"),
        .target(name: "ECADManufacturing", dependencies: ["ECADCore"]),
        .executableTarget(name: "CircuitMaker", dependencies: editorProducts + ["CZlib", "ECADCore", "ECADManufacturing"],
                          resources: [.copy("Resources/avr-bridge.js"),
                                      .copy("Resources/Arduino_UNO_R3_WithMountingHoles.kicad_mod"),
                                      .copy("Resources/KiCad-Library-License.md")],
                          swiftSettings: useCodeEdit ? [.define("USE_CODEEDIT")] : []),
        .testTarget(name: "CircuitMakerTests", dependencies: ["CircuitMaker", "ECADCore"]),
        .testTarget(name: "ECADCoreTests", dependencies: ["ECADCore", "ECADManufacturing"])
    ]
)
