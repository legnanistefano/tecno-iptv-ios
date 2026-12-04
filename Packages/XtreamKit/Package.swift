// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "XtreamKit",
    platforms: [.iOS(.v15), .tvOS(.v15), .macOS(.v12)],
    products: [.library(name: "XtreamKit", targets: ["XtreamKit"])],
    targets: [.target(name: "XtreamKit", path: "Sources/XtreamKit")]
)
