import DVDaemonShared
import AppKit
import CoreGraphics

struct ZoomConfig {
	var enabled = true
	// Points of continuous (trackpad style) scrolling needed for one zoom step.
	var pointsPerStep = 12.0
	// Minimum gap between emitted steps.
	var debounceMs = 50
	// Idle time after which a partial accumulation is discarded.
	var idleResetMs = 200
	// Key pairs sent per notch of a notched wheel.
	var stepsPerNotch = 1
	var directionMode = "physical"
	var invertDirection = false
	// Apps that receive Control+scroll untouched. REAPER has its own bindings.
	var excludedBundleIDs: Set<String> = ["com.cockos.reaper"]

	// Ordered, as written to a new config file.
	static let fileDefaults: [(String, Any)] = [
		("enabled", true), ("pointsPerStep", 12), ("debounceMs", 50), ("idleResetMs", 200),
		("stepsPerNotch", 1), ("directionMode", "physical"), ("invertDirection", false),
		("excludedBundleIDs", ["com.cockos.reaper"])
	]

	var summary: String {
		let excluded = excludedBundleIDs.sorted().joined(separator: ", ")
		return "enabled=\(enabled) pointsPerStep=\(pointsPerStep) debounceMs=\(debounceMs)"
			+ " idleResetMs=\(idleResetMs) stepsPerNotch=\(stepsPerNotch)"
			+ " directionMode=\(directionMode) invertDirection=\(invertDirection)"
			+ " excludedBundleIDs=[\(excluded)]"
	}

	// Every field is optional so that a missing (or null) key means "use the default".
	private struct Raw: Decodable {
		var enabled: Bool?
		var pointsPerStep: Double?
		var debounceMs: Int?
		var idleResetMs: Int?
		var stepsPerNotch: Int?
		var directionMode: String?
		var invertDirection: Bool?
		var excludedBundleIDs: [String]?
	}

	static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> ZoomConfig {
		warnUnknownKeys(object, known: Set(fileDefaults.map { $0.0 }), in: "zoom.", &warnings)
		for key in ["debounceMs", "idleResetMs", "stepsPerNotch"] {
			if let number = object[key] as? NSNumber, number.doubleValue != number.doubleValue.rounded() {
				throw ConfigError(reason: "\(key) must be a whole number")
			}
		}
		let raw = try decodeSection(Raw.self, object, "zoom")
		var config = ZoomConfig()
		if let value = raw.enabled {
			config.enabled = value
		}
		if let value = raw.pointsPerStep {
			guard value >= 1, value <= 500 else {
				throw ConfigError(reason: "pointsPerStep must be 1 to 500")
			}
			config.pointsPerStep = value
		}
		if let value = raw.debounceMs {
			guard (10...1000).contains(value) else {
				throw ConfigError(reason: "debounceMs must be 10 to 1000")
			}
			config.debounceMs = value
		}
		if let value = raw.idleResetMs {
			guard (50...5000).contains(value) else {
				throw ConfigError(reason: "idleResetMs must be 50 to 5000")
			}
			config.idleResetMs = value
		}
		if let value = raw.stepsPerNotch {
			guard (1...5).contains(value) else {
				throw ConfigError(reason: "stepsPerNotch must be 1 to 5")
			}
			config.stepsPerNotch = value
		}
		if let value = raw.directionMode {
			guard value == "physical" || value == "system" else {
				throw ConfigError(reason: "directionMode must be \"physical\" or \"system\"")
			}
			config.directionMode = value
		}
		if let value = raw.invertDirection {
			config.invertDirection = value
		}
		if let value = raw.excludedBundleIDs {
			guard value.count <= 100, !value.contains(where: { $0.isEmpty }) else {
				throw ConfigError(reason: "excludedBundleIDs must hold 0 to 100 non-empty strings")
			}
			config.excludedBundleIDs = Set(value)
			if value.isEmpty {
				warnings.append("excludedBundleIDs is empty, so no app is excluded")
			}
		}
		return config
	}
}

// Control + scroll wheel -> Cmd + Plus / Cmd + Minus for the frontmost app.
final class ZoomHandler: EventHandler {
	let eventTypes: [CGEventType] = [.scrollWheel]

	// Virtual key codes are physical positions on the US ANSI layout.
	private let keyEqual: CGKeyCode = 24
	private let keyMinus: CGKeyCode = 27
	private var config = ZoomConfig()
	private var accumulator = 0.0
	private var lastScrollNanos: UInt64 = 0
	private var lastEmitNanos: UInt64 = 0

	func apply(_ appConfig: AppConfig) {
		config = appConfig.zoom
		reset()
	}

	// lastEmitNanos is kept so the debounce cannot be bypassed.
	func reset() {
		accumulator = 0
		lastScrollNanos = 0
	}

	private func postZoomKey(_ keyCode: CGKeyCode) {
		let source = CGEventSource(stateID: .privateState)
		// Create both halves first so a key is never left stuck down.
		guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
			let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
			log("warning: could not create keyboard events")
			return
		}
		// Assign (do not insert) the flags: this drops the physically held Control
		// key, so the app sees Cmd + key and not Ctrl + Cmd + key.
		down.flags = .maskCommand
		up.flags = .maskCommand
		down.post(tap: .cgAnnotatedSessionEventTap)
		up.post(tap: .cgAnnotatedSessionEventTap)
	}

	// true swallows the event; false passes it on.
	func handle(type: CGEventType, event: CGEvent) -> Bool {
		if !config.enabled {
			reset()
			return false
		}

		// Require Control without Command or Option. Test individual bits, because
		// flags also carries device-specific bits. Shift, Caps Lock and Fn are ignored.
		let flags = event.flags
		if !flags.contains(.maskControl) || flags.contains(.maskCommand) || flags.contains(.maskAlternate) {
			reset()
			return false
		}

		// Excluded apps (REAPER by default) get the original event untouched.
		let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
		if let id = bundleID, config.excludedBundleIDs.contains(id) {
			if verbose {
				log("pass: excluded app \(id)")
			}
			reset()
			return false
		}

		// From here on every path swallows, so the page never scrolls under Control.

		// Inertial (momentum) events never zoom.
		if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
			return true
		}

		let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
		var line = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
		var point = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)

		// "physical" undoes Natural Scrolling so that wheel forward zooms in.
		var sign = 1.0
		if config.directionMode == "physical",
			NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == true {
			sign = -sign
		}
		if config.invertDirection {
			sign = -sign
		}
		line *= sign
		point *= sign

		let now = DispatchTime.now().uptimeNanoseconds
		if now - lastScrollNanos > UInt64(config.idleResetMs) * 1_000_000 {
			accumulator = 0
		}
		lastScrollNanos = now

		func trace(_ action: String) {
			if verbose {
				log("app=\(bundleID ?? "unknown") continuous=\(continuous) line=\(line)"
					+ " point=\(point) accumulator=\(accumulator) -> \(action)")
			}
		}

		let zoomIn: Bool
		var count = 1
		if !continuous && line != 0 {
			// Notched wheel: one event is one step. Acceleration size is ignored.
			zoomIn = line > 0
			accumulator = 0
			count = config.stepsPerNotch
		} else {
			// Continuous device (or no line delta): add up points to the threshold.
			if point == 0 {
				trace("zero delta, swallowed")
				return true
			}
			if accumulator != 0 && (point > 0) != (accumulator > 0) {
				accumulator = 0
			}
			accumulator += point
			if abs(accumulator) < config.pointsPerStep {
				trace("accumulating")
				return true
			}
			zoomIn = accumulator > 0
		}

		// Debounce: excess input is dropped, never queued.
		if now - lastEmitNanos < UInt64(config.debounceMs) * 1_000_000 {
			trace("debounced")
			accumulator = 0
			return true
		}

		trace("\(zoomIn ? "zoom in" : "zoom out") x\(count)")
		for _ in 0..<count {
			postZoomKey(zoomIn ? keyEqual : keyMinus)
		}
		lastEmitNanos = now
		accumulator = 0
		return true
	}
}
