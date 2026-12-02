// swift-tools-version: 5.10
//
// Prove SDK (FrameOnboarding): One-time registry setup may be required for resolution:
//   swift package-registry set --global "https://prove.jfrog.io/artifactory/api/swift/libs-public-swift"
//   swift package-registry login "https://prove.jfrog.io/artifactory/api/swift/libs-public-swift"  # Press Enter for public registry

import PackageDescription

let package = Package(
    name: "Frame-iOS",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "Frame-iOS", targets: ["Frame"]),
        .library(
            name: "Frame-Onboarding", targets: ["FrameOnboarding"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/evervault/evervault-ios.git", from: "1.3.0"),
        .package(url: "https://github.com/SiftScience/sift-ios.git", from: "2.2.5"),
        .package(id: "swift.proveauth", from: "6.10.2"),
        .package(url: "https://github.com/fingerprintjs/fingerprint-ios", from: "4.2.0"),
        .package(url: "https://github.com/plaid/plaid-ios", from: "5.6.0"),
        .package(url: "https://github.com/quiltt/quiltt-sdks", from: "6.3.0"),
        .package(url: "https://github.com/marmelroy/PhoneNumberKit.git", from: "4.0.0"),
        // Persona Inquiry SDK v2 (dynamic-flow). Used by FrameOnboarding for government-ID
        // identity verification when the applicant has no SSN. SPM product is
        // `PersonaInquirySDK2`; the importable module is `Persona2`.
        .package(url: "https://github.com/persona-id/inquiry-ios-2.git", .upToNextMajor(from: "2.51.1"))
    ],
    targets: [
        .target(
            name: "Frame",
            dependencies: [
                .product(name: "EvervaultCore", package: "evervault-ios", condition: .when(platforms: [.iOS])),
                .product(name: "EvervaultInputs", package: "evervault-ios", condition: .when(platforms: [.iOS])),
                .product(name: "sift-ios", package: "sift-ios", condition: .when(platforms: [.iOS])),
                .product(name: "Fingerprint", package: "fingerprint-ios", condition: .when(platforms: [.iOS])),
                .product(name: "PhoneNumberKit", package: "PhoneNumberKit", condition: .when(platforms: [.iOS]))
            ],
            resources: [.process("Resources")],
            swiftSettings: [
                .define("EXCLUDE_MACOS", .when(platforms: [.macOS]))
            ]
        ),
        .target(name: "FrameOnboarding",
                dependencies: [
                    .target(name: "Frame"),
                    .product(name: "ProveAuth", package: "swift.proveauth", condition: .when(platforms: [.iOS])),
                    .product(name: "LinkKit", package: "plaid-ios", condition: .when(platforms: [.iOS])),
                    .product(name: "QuilttConnector", package: "quiltt-sdks", condition: .when(platforms: [.iOS])),
                    .product(name: "PersonaInquirySDK2", package: "inquiry-ios-2", condition: .when(platforms: [.iOS]))
                ],
                swiftSettings: [
                    .define("EXCLUDE_MACOS", .when(platforms: [.macOS]))
                ]
        ),
        .testTarget(
            name: "Frame-iOSTests",
            dependencies: ["Frame", "FrameOnboarding"]
        ),
    ]
)
