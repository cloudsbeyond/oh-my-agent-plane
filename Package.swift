// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OhMyAgentPlane",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AgentPlaneCore", targets: ["AgentPlaneCore"]),
        .executable(name: "OhMyAgentPlane", targets: ["OhMyAgentPlane"]),
        .executable(name: "AgentPlaneCoreCheck", targets: ["AgentPlaneCoreCheck"]),
    ],
    targets: [
        .target(
            name: "AgentPlaneCore",
            path: "Sources/AgentPlaneCore"
        ),
        .executableTarget(
            name: "OhMyAgentPlane",
            dependencies: ["AgentPlaneCore"],
            path: "Sources/OhMyAgentPlane"
        ),
        .executableTarget(
            name: "AgentPlaneCoreCheck",
            dependencies: ["AgentPlaneCore"],
            path: "Checks/AgentPlaneCoreCheck"
        ),
    ]
)
