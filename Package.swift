// swift-tools-version:5.9
import Foundation
import PackageDescription

// The linker needs absolute paths, wherever the build is started from.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
	name: "DVDaemon",
	platforms: [.macOS(.v13)],
	targets: [
		.target(name: "DVDaemonShared"),
		.executableTarget(
			name: "dvdaemon",
			dependencies: ["DVDaemonShared"],
			linkerSettings: [
				.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
					"-Xlinker", root + "/Bundles/dvdaemon/Info.plist"])
			]),
		// The Finder Sync extension. install.sh assembles and signs the bundle.
		.executableTarget(
			name: "DVDaemonFinderSync",
			dependencies: ["DVDaemonShared"],
			swiftSettings: [.unsafeFlags(["-application-extension"])],
			linkerSettings: [
				.linkedFramework("FinderSync"),
				.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
					"-Xlinker", "-application_extension"])
			]),
		.executableTarget(
			name: "DVDaemonFinder",
			linkerSettings: [.linkedFramework("FinderSync")])
	])
