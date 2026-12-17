// swift-tools-version: 6.2
import PackageDescription

// Local static build of the unchanged macOS targets from lantos1618/oneshot-ui-swift.
// Upstream revision 60bcfb356d5e4601b05c10b917e981ddf611430a
let package = Package(
    name: "OneShotUI", defaultLocalization: "en", platforms: [.macOS(.v14)],
    products: [.library(name: "OneShotUI", type: .static, targets: ["OneShotUI", "OneShotUIMetal", "OneShotUIAppKit"])],
    targets: [.target(name: "OneShotUI", resources: [.process("Resources")]),
        .target(name:"OneShotUIMetal", dependencies:["OneShotUI"]),
        .target(name:"OneShotUIAppKit",dependencies:["OneShotUI","OneShotUIMetal"])]
)
