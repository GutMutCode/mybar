// swift-tools-version:5.10
import PackageDescription

let package = Package(
  name: "MyBar",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(
      name: "MyBar",
      path: "Sources/MyBar",
      linkerSettings: [
        .linkedFramework("CoreAudio"),
        .linkedFramework("IOKit"),
        .linkedFramework("CoreWLAN"),
      ]
    )
  ]
)
