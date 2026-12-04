import AppKit
import ApplicationServices

let usageText = """
Usage: dvdaemon [option]
	(no option)	Run in the foreground (Ctrl+C stops it)
	--verbose	Run and log decisions
	--init-config	Create the config file if missing, then exit
	--check-config	Validate the config file and print effective values
	--help		Show this help
"""

let arguments = Array(CommandLine.arguments.dropFirst())
let validOptions = ["--verbose", "--init-config", "--check-config", "--help"]
if arguments.count > 1 || arguments.contains(where: { !validOptions.contains($0) }) {
	fputs(usageText + "\n", stderr)
	exit(2)
}
let option = arguments.first

// Root would use the wrong home directory and leave root-owned files behind.
if geteuid() == 0 {
	log("do not run as root or with sudo")
	exit(1)
}

switch option {
case "--help":
	print(usageText)
	exit(0)
case "--init-config":
	exit(createConfigIfMissing() ? 0 : 1)
case "--check-config":
	do {
		let result = try loadConfigFile()
		result.warnings.forEach { log("warning: config: \($0)") }
		print("valid: \(configPath)")
		print(result.config.summary)
		exit(0)
	} catch {
		log("invalid config \(configPath): \((error as? ConfigError)?.reason ?? error.localizedDescription)")
		exit(1)
	}
default:
	break
}
verbose = option == "--verbose"

// Register new handlers here.
let router = EventRouter(handlers: [HotkeyHandler(), ZoomHandler()])

// Load before the permission check so the file exists even on a failed first run.
createConfigIfMissing()
let watcher = ConfigWatcher { router.apply($0) }
watcher.start()

// SIGTERM and Ctrl+C exit with status 0, so launchd does not treat them as a crash.
let signalSources: [DispatchSourceSignal] = [SIGTERM, SIGINT].map { number in
	signal(number, SIG_IGN)
	let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
	source.setEventHandler { exit(0) }
	source.resume()
	return source
}

// Only an interactive run may show permission prompts; launchd runs have no TTY.
let interactive = isatty(STDIN_FILENO) != 0
if interactive {
	// A suspended process holding an active tap would stall input.
	signal(SIGTSTP, SIG_IGN)
}
let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
let trusted = AXIsProcessTrustedWithOptions([promptKey: interactive] as CFDictionary)
if !CGPreflightListenEventAccess() {
	// Also adds dvdaemon to the Input Monitoring list.
	log("Input Monitoring \(CGRequestListenEventAccess() ? "granted" : "not granted yet")")
}

// A failure exit lets KeepAlive retry with a fresh process after ThrottleInterval.
if !trusted {
	log("Accessibility permission is missing (System Settings > Privacy & Security); exiting")
	exit(1)
}
if !router.start() {
	log("cannot create the event tap; enable Accessibility and Input Monitoring; exiting")
	exit(1)
}

// A real AppKit run loop keeps NSWorkspace.frontmostApplication current.
let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
log(interactive ? "running; press Ctrl+C to stop" : "running")
application.run()
