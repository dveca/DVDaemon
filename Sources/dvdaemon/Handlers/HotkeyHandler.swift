import AppKit
import CoreGraphics

enum HotkeyAction: String, CaseIterable {
	case openSystemSettings
	case quitAllApps
}

let modifierFlags: [(name: String, flag: CGEventFlags)] = [
	("control", .maskControl), ("option", .maskAlternate),
	("command", .maskCommand), ("shift", .maskShift)
]
let allModifiers = modifierFlags.reduce(CGEventFlags()) { $0.union($1.flag) }

struct Hotkey {
	var enabled = true
	var keyCode: Int64
	var modifiers: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
}

struct HotkeyConfig {
	var bindings: [HotkeyAction: Hotkey] = [
		.openSystemSettings: Hotkey(keyCode: 1),
		.quitAllApps: Hotkey(keyCode: 12)
	]

	var summary: String {
		HotkeyAction.allCases.map { action in
			let key = bindings[action]!
			let names = modifierFlags.filter { key.modifiers.contains($0.flag) }.map { $0.name }
			return "\(action.rawValue)=" + (key.enabled ? "\(names.joined(separator: "+"))+keyCode \(key.keyCode)" : "off")
		}.joined(separator: " ")
	}

	private struct Raw: Decodable {
		var enabled: Bool?
		var keyCode: Int?
		var modifiers: [String]?
	}

	static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> HotkeyConfig {
		warnUnknownKeys(object, known: Set(HotkeyAction.allCases.map { $0.rawValue }), in: "hotkeys.", &warnings)
		var config = HotkeyConfig()
		for action in HotkeyAction.allCases {
			let name = "hotkeys.\(action.rawValue)"
			guard let value = object[action.rawValue], !(value is NSNull) else { continue }
			guard let entry = value as? [String: Any] else {
				throw ConfigError(reason: "\(name) must be an object")
			}
			warnUnknownKeys(entry, known: ["enabled", "keyCode", "modifiers"], in: name + ".", &warnings)
			let raw = try decodeSection(Raw.self, entry, name)
			var key = config.bindings[action]!
			if let enabled = raw.enabled {
				key.enabled = enabled
			}
			if let code = raw.keyCode {
				guard (0...127).contains(code) else {
					throw ConfigError(reason: "\(name).keyCode must be 0 to 127")
				}
				key.keyCode = Int64(code)
			}
			if let names = raw.modifiers {
				var flags = CGEventFlags()
				for modifier in names {
					guard let match = modifierFlags.first(where: { $0.name == modifier }) else {
						throw ConfigError(reason: "\(name): unknown modifier \"\(modifier)\"")
					}
					flags.insert(match.flag)
				}
				// A bare or Shift-only key would hijack normal typing.
				guard !flags.subtracting(.maskShift).isEmpty else {
					throw ConfigError(reason: "\(name) needs control, option or command")
				}
				key.modifiers = flags
			}
			config.bindings[action] = key
		}
		let active = config.bindings.values.filter { $0.enabled }
		if Set(active.map { "\($0.keyCode)/\($0.modifiers.rawValue)" }).count != active.count {
			throw ConfigError(reason: "two hotkeys use the same shortcut")
		}
		return config
	}
}

// Global shortcuts. The matching keyDown is swallowed.
final class HotkeyHandler: EventHandler {
	let eventTypes: [CGEventType] = [.keyDown]
	private var config = HotkeyConfig()

	func apply(_ appConfig: AppConfig) {
		config = appConfig.hotkeys
	}

	func handle(type: CGEventType, event: CGEvent) -> Bool {
		let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
		// Modifiers must match exactly; Caps Lock and Fn are ignored.
		let flags = event.flags.intersection(allModifiers)
		guard let action = config.bindings.first(where: {
			$0.value.enabled && $0.value.keyCode == keyCode && $0.value.modifiers == flags
		})?.key else {
			return false
		}
		// Holding the keys repeats: swallow, but act only once.
		if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
			if verbose {
				log("hotkey: \(action.rawValue)")
			}
			// Run outside the tap callback so input is never stalled.
			DispatchQueue.main.async { self.perform(action) }
		}
		return true
	}

	private func perform(_ action: HotkeyAction) {
		switch action {
		case .openSystemSettings:
			openSystemSettings()
		case .quitAllApps:
			quitAllApps()
		}
	}

	// Launches the app, or brings it forward if already running.
	private func openSystemSettings() {
		let id = "com.apple.systempreferences"
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
			log("warning: System Settings not found")
			return
		}
		let options = NSWorkspace.OpenConfiguration()
		options.activates = true
		NSWorkspace.shared.openApplication(at: url, configuration: options) { _, error in
			if let error = error {
				log("warning: cannot open System Settings: \(error.localizedDescription)")
			}
		}
	}

	// terminate() is a polite quit, so apps with unsaved work still prompt.
	private func quitAllApps() {
		for app in NSWorkspace.shared.runningApplications
		where app.activationPolicy == .regular
			&& app.bundleIdentifier != "com.apple.finder"
			&& app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
			if !app.terminate() {
				log("warning: could not ask \(app.bundleIdentifier ?? "unknown app") to quit")
			}
		}
	}
}
