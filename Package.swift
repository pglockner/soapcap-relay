// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "soapcap-relay",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Soapcap", targets: ["Soapcap"]),
        .library(name: "SoapcapUI", targets: ["SoapcapUI"]),
    ],
    dependencies: [
        // OpenMed's on-device PII model runtime. Pinned to the version soapcap tested.
        .package(url: "https://github.com/maziyarpanahi/openmed.git", exact: "2.5.0"),
        // The tokenizer OpenMed reads with, for asking what it can read. OpenMed's own pin.
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "0.1.24"),
    ],
    targets: [
        // Pure logic with no UI, processes or frameworks beyond Foundation.
        .target(name: "SoapcapCore", path: "Sources/SoapcapCore"),
        // Audio capture and on-device transcription, producing SoapcapCore segments.
        .target(name: "SoapcapCapture", dependencies: ["SoapcapCore"], path: "Sources/SoapcapCapture",
                swiftSettings: [.swiftLanguageMode(.v5)]),
        // The text handed off: a note format's instructions around a transcript.
        .target(name: "SoapcapNote", dependencies: ["SoapcapDeidentify"], path: "Sources/SoapcapNote",
                resources: [.copy("Resources/prompts")]),
        // De-identifying: the text rules around a detector, with no model of its own.
        .target(name: "SoapcapDeidentify", dependencies: ["SoapcapCore"], path: "Sources/SoapcapDeidentify"),
        // The model behind de-identifying. The only target that pulls in OpenMedKit.
        .target(name: "SoapcapPII", dependencies: ["SoapcapDeidentify", .product(name: "OpenMedKit", package: "openmed"),
                                                   .product(name: "Transformers", package: "swift-transformers")],
                path: "Sources/SoapcapPII"),
        .executableTarget(name: "DeidentifyProbe", dependencies: ["SoapcapPII"], path: "Sources/DeidentifyProbe"),
        .executableTarget(name: "CaptureProbe", dependencies: ["SoapcapCapture"], path: "Sources/CaptureProbe"),
        // The window and session flow. A library so Xcode can render its previews.
        .target(name: "SoapcapUI", dependencies: ["SoapcapCore", "SoapcapCapture", "SoapcapNote", "SoapcapDeidentify", "SoapcapPII"],
                path: "Sources/SoapcapUI", resources: [.copy("Resources/Credits"), .copy("Resources/Help")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Soapcap", dependencies: ["SoapcapUI"], path: "Sources/Soapcap"),
        // The checks behind check.sh; see Checks/README.md.
        .testTarget(name: "RelayTests", dependencies: ["SoapcapUI", "SoapcapPII"], path: "Tests/RelayTests",
                    exclude: ["Fixtures"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SoapcapCoreTests", dependencies: ["SoapcapCore"], path: "Tests/SoapcapCoreTests"),
        .testTarget(name: "SoapcapCaptureTests", dependencies: ["SoapcapCapture"], path: "Tests/SoapcapCaptureTests",
                    swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SoapcapDeidentifyTests", dependencies: ["SoapcapDeidentify"], path: "Tests/SoapcapDeidentifyTests"),
        .testTarget(name: "SoapcapPIITests", dependencies: ["SoapcapPII"], path: "Tests/SoapcapPIITests"),
        .testTarget(name: "SoapcapUITests", dependencies: ["SoapcapUI"], path: "Tests/SoapcapUITests",
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
