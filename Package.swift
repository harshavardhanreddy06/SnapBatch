// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [.library(name: "SnapBatchCore", targets: ["SnapBatchCore"])]
var targets: [Target] = [
    .target(name: "SnapBatchCore"),
    .testTarget(name: "SnapBatchCoreTests", dependencies: ["SnapBatchCore"])
]
#if os(macOS)
products.append(.executable(name: "SnapBatch", targets: ["SnapBatch"]))
targets.append(.executableTarget(name: "SnapBatch", dependencies: ["SnapBatchCore"]))
#endif

let package = Package(name: "SnapBatch", platforms: [.macOS(.v14)], products: products, targets: targets)
