// swift-tools-version:5.9
import PackageDescription

let package = Package(
	name: "DVDaemon",
	platforms: [.macOS(.v12)],
	targets: [.executableTarget(name: "dvdaemon", path: "Sources/dvdaemon")])
