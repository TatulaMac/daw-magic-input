// swift-tools-version: 6.0
// M0 spike: throwaway command-line tools that prove the risky parts of DAW Magic Input
// on real hardware. Not part of the app. See CLAUDE.md, "Milestones / M0".
import PackageDescription

let package = Package(
    name: "M0Touch",
    platforms: [.macOS("27.0")],
    targets: [
        // Minimal C bridge to the private MultitouchSupport.framework, loaded at
        // runtime with dlopen/dlsym (the SDK ships no headers or .tbd for it).
        .target(name: "CMultitouch"),
        .executableTarget(name: "m0-touch", dependencies: ["CMultitouch"]),
    ]
)
