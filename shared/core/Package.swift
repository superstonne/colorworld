// swift-tools-version: 6.0
import PackageDescription

// 三边共用的规则。先跑 gather.py 把 Sources/Core 抄出来，再编译。
let package = Package(
    name: "ColorWorldCore",
    products: [.library(name: "colorworld", type: .dynamic, targets: ["Bridge"])],      // 安卓装的 libcolorworld.so
    targets: [
        .target(name: "simd"),
        .target(name: "RealityKit", dependencies: ["simd"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "Core", dependencies: ["simd", "RealityKit"], swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-enable-testing"])]),
        .target(name: "CBridge"),
        .target(name: "Bridge", dependencies: ["Core", "CBridge", "RealityKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Check", dependencies: ["Core", "simd", "RealityKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
