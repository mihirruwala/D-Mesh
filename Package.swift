// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DMesh",
    platforms: [
        .macOS(.v13),
        .iOS(.v16)
    ],
    products: [
        .library(name: "DMeshCore", targets: ["DMeshCore"]),
        .library(name: "DMeshTransport", targets: ["DMeshTransport"]),
        .library(name: "DMeshMesh", targets: ["DMeshMesh"]),
        .library(name: "DMeshPersistence", targets: ["DMeshPersistence"]),
        .library(name: "DMeshSecurity", targets: ["DMeshSecurity"]),
        .library(name: "DMeshUI", targets: ["DMeshUI"]),
        .executable(name: "dmesh-cli", targets: ["DMeshCLI"])
    ],
    dependencies: [],
    targets: [
        // 1. Shared Models, Contracts & Protocols
        .target(
            name: "DMeshCore",
            dependencies: [],
            path: "Sources/DMeshCore"
        ),
        
        // 2. Transport Layer (MultipeerConnectivity)
        .target(
            name: "DMeshTransport",
            dependencies: ["DMeshCore"],
            path: "Sources/DMeshTransport"
        ),
        
        // 3. Mesh Engine (Routing, Forwarding, Store-and-Forward, TTL, Duplicate Detection)
        .target(
            name: "DMeshMesh",
            dependencies: ["DMeshCore", "DMeshPersistence", "DMeshTransport"],
            path: "Sources/DMeshMesh"
        ),
        
        // 4. Persistence Layer (Local storage, Delivery log, Node cache)
        .target(
            name: "DMeshPersistence",
            dependencies: ["DMeshCore"],
            path: "Sources/DMeshPersistence"
        ),
        
        // 5. Security Layer (Message integrity, Signatures, Threat modeling)
        .target(
            name: "DMeshSecurity",
            dependencies: ["DMeshCore"],
            path: "Sources/DMeshSecurity"
        ),
        
        // 6. Presentation & SwiftUI Components (iOS App & macOS Rescue Dashboard)
        .target(
            name: "DMeshUI",
            dependencies: ["DMeshCore", "DMeshTransport", "DMeshMesh", "DMeshPersistence"],
            path: "Sources/DMeshUI"
        ),
        
        // 7. Real-Device Verification Harness & Rescue Station CLI for macOS
        .executableTarget(
            name: "DMeshCLI",
            dependencies: ["DMeshCore", "DMeshTransport", "DMeshMesh", "DMeshPersistence", "DMeshSecurity"],
            path: "Sources/DMeshCLI"
        ),
        
        // 7. Automated Test Suite
        .testTarget(
            name: "DMeshTests",
            dependencies: ["DMeshCore", "DMeshTransport", "DMeshMesh", "DMeshPersistence", "DMeshSecurity", "DMeshUI"],
            path: "Tests/DMeshTests"
        )
    ]
)
