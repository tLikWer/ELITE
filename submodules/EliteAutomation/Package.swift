// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "EliteAutomation", products: [.library(name: "EliteAutomation", targets: ["EliteAutomation"])], targets: [.target(name: "EliteAutomation", path: "Sources"), .testTarget(name: "EliteAutomationTests", dependencies: ["EliteAutomation"], path: "Tests")])
