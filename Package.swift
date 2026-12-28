// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "BlinkengraphsKit",
    platforms: [.iOS(.v18), .macOS(.v15), .tvOS(.v18)],
    products: [
        .library(name: "BlinkengraphsCore", targets: ["BlinkengraphsCore"]),
        // Sockets, HTTP and lookups both Apple apps send Probes with (ADR 0006). Builds empty on Linux.
        .library(name: "BlinkengraphsNet", targets: ["BlinkengraphsNet"]),
        // A domain's hostnames from the certificate index (ADR 0015).
        .library(name: "CertificateNames", targets: ["CertificateNames"]),
    ],
    targets: [
        // Foundation only, so it builds and runs the spec vectors on Linux CI too.
        .target(name: "BlinkengraphsCore"),
        .target(name: "BlinkengraphsNet", dependencies: ["BlinkengraphsCore"]),
        .target(name: "CertificateNames"),
        .testTarget(name: "BlinkengraphsCoreTests", dependencies: ["BlinkengraphsCore"]),
        .testTarget(name: "CertificateNamesTests", dependencies: ["CertificateNames"]),
    ]
)
