// swift-tools-version: 6.0
// DAW Magic Input — turns an Apple Magic Trackpad into a MIDI controller for a DAW.
// The name lives here (productName = executable / module name, no spaces), in build.sh
// (APP_NAME, EXEC_NAME) and in Sources/DAWMagicInput/AppInfo.swift (shown name).
import PackageDescription

let productName = "DAWMagicInput"

let package = Package(
    name: productName,
    defaultLocalization: "en",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: productName, targets: [productName]),
    ],
    targets: [
        // The only place that touches the private MultitouchSupport.framework.
        .target(name: "CMultitouch", path: "Sources/CMultitouch"),
        // Also the device profiles (JSON data in Profiles/).
        .target(name: "TouchInput", dependencies: ["CMultitouch"], resources: [.copy("Profiles")]),
        // Layouts: zones on the surface, saved as JSON. Pure data.
        .target(name: "LayoutModel"),
        // Built-in layouts (later also user presets and hotkeys).
        .target(name: "Presets", dependencies: ["LayoutModel"]),
        // Pure, hardware-free logic: touches + layout in, MIDI events out.
        .target(name: "Engine", dependencies: ["TouchInput", "LayoutModel"]),
        .target(name: "MidiOut", dependencies: ["Engine"]),
        // N-finger tap detection (pure) and the event tap that blocks the cursor.
        .target(name: "Activation", dependencies: ["TouchInput"]),
        .executableTarget(
            name: productName,
            dependencies: ["TouchInput", "LayoutModel", "Presets", "Engine", "MidiOut", "Activation"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "EngineTests", dependencies: ["Engine", "TouchInput", "LayoutModel"]),
        .testTarget(name: "LayoutModelTests", dependencies: ["LayoutModel", "Presets"]),
        .testTarget(name: "ActivationTests", dependencies: ["Activation", "TouchInput"]),
        .testTarget(name: "TouchInputTests", dependencies: ["TouchInput"]),
    ]
)
