import DVDaemonShared
import AppKit
import CoreGraphics

enum HotkeyAction: String, CaseIterable {
	case openSystemSettings
	case quitAllApps
	// These act on the folder of the front Finder window.
	case newTextFile
	case openTerminalHere
	case copyFolderPath
	case toggleHiddenFiles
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

// A user-defined shortcut that runs a shell command.
struct CustomHotkey {
	var name: String
	var key: Hotkey
	var command: String
}

// Two shortcuts collide when these match.
private func shortcutID(_ key: Hotkey) -> String {
	"\(key.keyCode)/\(key.modifiers.rawValue)"
}

private func describeShortcut(_ key: Hotkey) -> String {
	let names = modifierFlags.filter { key.modifiers.contains($0.flag) }.map { $0.name }
	return "\(names.joined(separator: "+"))+keyCode \(key.keyCode)"
}

private func parseKeyCode(_ code: Int, _ name: String) throws -> Int64 {
	guard (0...127).contains(code) else {
		throw ConfigError(reason: "\(name).keyCode must be 0 to 127")
	}
	return Int64(code)
}

private func parseModifiers(_ names: [String], _ name: String) throws -> CGEventFlags {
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
	return flags
}

struct HotkeyConfig {
	var bindings: [HotkeyAction: Hotkey] = [
		.openSystemSettings: Hotkey(keyCode: 1),
		.quitAllApps: Hotkey(keyCode: 12),
		.newTextFile: Hotkey(enabled: false, keyCode: 45),
		.openTerminalHere: Hotkey(enabled: false, keyCode: 31),
		.copyFolderPath: Hotkey(enabled: false, keyCode: 8),
		.toggleHiddenFiles: Hotkey(enabled: false, keyCode: 4)
	]
	var custom: [CustomHotkey] = []

	var summary: String {
		let builtIn = HotkeyAction.allCases.map { action in
			let key = bindings[action]!
			return "\(action.rawValue)=" + (key.enabled ? describeShortcut(key) : "off")
		}
		let user = custom.map {
			"custom \"\($0.name)\"=" + ($0.key.enabled ? describeShortcut($0.key) : "off")
		}
		return (builtIn + user).joined(separator: " ")
	}

	private struct Raw: Decodable {
		var enabled: Bool?
		var keyCode: Int?
		var modifiers: [String]?
	}

	// All fields are required for a custom entry.
	private struct RawCustom: Decodable {
		var name: String
		var enabled: Bool
		var keyCode: Int
		var modifiers: [String]
		var command: String
	}

	static func parse(_ object: [String: Any], _ warnings: inout [String]) throws -> HotkeyConfig {
		let known = Set(HotkeyAction.allCases.map { $0.rawValue } + ["custom"])
		warnUnknownKeys(object, known: known, in: "hotkeys.", &warnings)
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
				key.keyCode = try parseKeyCode(code, name)
			}
			if let names = raw.modifiers {
				key.modifiers = try parseModifiers(names, name)
			}
			config.bindings[action] = key
		}
		let active = config.bindings.values.filter { $0.enabled }
		if Set(active.map(shortcutID)).count != active.count {
			throw ConfigError(reason: "two hotkeys use the same shortcut")
		}
		if let value = object["custom"], !(value is NSNull) {
			config.parseCustom(value, &warnings)
		}
		return config
	}

	// A bad custom entry is skipped with a warning; everything else still applies.
	private mutating func parseCustom(_ value: Any, _ warnings: inout [String]) {
		guard let entries = value as? [Any] else {
			warnings.append("hotkeys.custom must be an array; ignored")
			return
		}
		var used = Set(bindings.values.filter { $0.enabled }.map(shortcutID))
		for (index, element) in entries.enumerated() {
			let name = "hotkeys.custom[\(index)]"
			do {
				guard let entry = element as? [String: Any] else {
					throw ConfigError(reason: "\(name) must be an object")
				}
				let fields = ["name", "enabled", "keyCode", "modifiers", "command"]
				warnUnknownKeys(entry, known: Set(fields), in: name + ".", &warnings)
				for field in fields where entry[field] == nil {
					throw ConfigError(reason: "\(name) is missing \"\(field)\"")
				}
				let raw = try decodeSection(RawCustom.self, entry, name)
				guard !raw.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
					!raw.command.contains("\0") else {
					throw ConfigError(reason: "\(name).command is empty or invalid")
				}
				let key = Hotkey(
					enabled: raw.enabled,
					keyCode: try parseKeyCode(raw.keyCode, name),
					modifiers: try parseModifiers(raw.modifiers, name))
				if key.enabled && !used.insert(shortcutID(key)).inserted {
					throw ConfigError(reason: "\(name) repeats another shortcut")
				}
				custom.append(CustomHotkey(name: raw.name, key: key, command: raw.command))
			} catch {
				let reason = (error as? ConfigError)?.reason ?? "\(name): \(error.localizedDescription)"
				warnings.append("\(reason); entry skipped")
			}
		}
	}
}

// Global shortcuts. The matching keyDown is swallowed.
final class HotkeyHandler: EventHandler {
	let eventTypes: [CGEventType] = [.keyDown]
	private var config = HotkeyConfig()
	private let finder: FinderActions

	init(finder: FinderActions) {
		self.finder = finder
	}

	func apply(_ appConfig: AppConfig) {
		config = appConfig.hotkeys
	}

	func handle(type: CGEventType, event: CGEvent) -> Bool {
		let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
		// Modifiers must match exactly; Caps Lock and Fn are ignored.
		let flags = event.flags.intersection(allModifiers)
		let matches = { (key: Hotkey) in key.enabled && key.keyCode == keyCode && key.modifiers == flags }
		let name: String
		let run: () -> Void
		if let action = config.bindings.first(where: { matches($0.value) })?.key {
			name = action.rawValue
			run = { self.perform(action) }
		} else if let entry = config.custom.first(where: { matches($0.key) }) {
			name = entry.name
			run = { self.runCommand(entry) }
		} else {
			return false
		}
		// Holding the keys repeats: swallow, but act only once.
		if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
			if verbose {
				log("hotkey: \(name)")
			}
			// Run outside the tap callback so input is never stalled.
			DispatchQueue.main.async(execute: run)
		}
		return true
	}

	// Does not wait for the command, so neither input nor reloads are blocked.
	private func runCommand(_ entry: CustomHotkey) {
		DispatchQueue.global(qos: .userInitiated).async {
			let process = Process()
			process.executableURL = URL(fileURLWithPath: "/bin/zsh")
			process.arguments = ["-c", entry.command]
			process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
			process.standardInput = FileHandle.nullDevice
			process.terminationHandler = { finished in
				if finished.terminationStatus != 0 {
					log("warning: hotkey \"\(entry.name)\" exited with status \(finished.terminationStatus)")
				}
			}
			do {
				try process.run()
			} catch {
				log("warning: hotkey \"\(entry.name)\" could not run: \(error.localizedDescription)")
			}
		}
	}

	private func perform(_ action: HotkeyAction) {
		switch action {
		case .openSystemSettings:
			openSystemSettings()
		case .quitAllApps:
			quitAllApps()
		case .newTextFile:
			finder.newTextFileHere()
		case .openTerminalHere:
			finder.openTerminalHere()
		case .copyFolderPath:
			finder.copyFolderPath()
		case .toggleHiddenFiles:
			finder.toggleHiddenFiles()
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
