// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DalinplugBilling",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "DalinplugBilling", targets: ["DalinplugBilling"])],
    targets: [
        .target(name: "DalinplugBilling"),
        .testTarget(name: "DalinplugBillingTests", dependencies: ["DalinplugBilling"]),
    ]
)
