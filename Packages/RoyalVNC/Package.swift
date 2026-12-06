// swift-tools-version: 6.0

import PackageDescription

let swiftLanguageMode = SwiftLanguageMode.v5
let zTarget: Target

#if os(Windows)
let disableDeprecatedDeclarationsWarning = "-Wno-deprecated-declarations"

zTarget = Target.target(name: "Z", path: "Sources/zlib-1.3.1", cSettings: [
    .define("STDC"),
    .define("HAVE_STDARG_H"),
    .define("HAVE_HIDDEN"),

    .unsafeFlags([
        disableDeprecatedDeclarationsWarning,
    ])
])
#else
zTarget = Target.target(name: "Z", linkerSettings: [
    .linkedLibrary("z")
])
#endif

let d3desTarget = Target.target(name: "d3des")

let package = Package(
    name: "RoyalVNCKit",

    platforms: [
        .macOS(.v11),
        .iOS(.v15),
        .macCatalyst(.v15),
        .tvOS(.v15),
        .visionOS(.v1)
    ],

    products: [
        .library(
            name: "RoyalVNCKit",
            targets: [ "RoyalVNCKit" ]
        )
    ],
    
    dependencies: [
        // TODO: Switch back to main repo once our FoundationEssentials changes are merged upstream
//        .package(url: "https://github.com/krzyzanowskim/CryptoSwift.git", from: "1.9.0")
        // A commit on the fork's foundationessentials branch, not the branch, so a push to it can't change the build.
        .package(url: "https://github.com/royalapplications/CryptoSwift.git", revision: "a59b4d91ebb22011656c830f874fe7152e183a57"),
        
        .package(url: "https://github.com/troughton/Cstb", from: "1.0.6"),
        // Swarm: BoringSSL's big-number math for the key exchange (see BigNum.swift).
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.12.3")
    ],

    targets: [
        .target(
            name: "RoyalVNCKitC"
        ),

        .target(
            name: "RoyalVNCKit",

            dependencies: [
                "RoyalVNCKitC",
                .byName(name: d3desTarget.name),
                .byName(name: zTarget.name),
                .byName(name: "CryptoSwift"),
                .product(name: "_CryptoExtras", package: "swift-crypto"),
                .product(name: "stb_image", package: "Cstb", condition: .when(platforms: [ .linux, .windows, .android ]))
            ],

            swiftSettings: [
                .swiftLanguageMode(swiftLanguageMode),
                
                .unsafeFlags([
                    "-enable-library-evolution"
                ])
            ]
        ),

        d3desTarget,
        zTarget
    ]
)
