import Foundation

let configDirectory = NSHomeDirectory() + "/.config/dvdaemon"
let configPath = configDirectory + "/config.json"
let legacyConfigPath = NSHomeDirectory() + "/.config/winzoom/config.json"
let maxConfigBytes = 64 * 1024

// One property per handler section.
struct AppConfig {
	var zoom = ZoomConfig()
	var hotkeys = HotkeyConfig()

	var summary: String {
		"zoom: \(zoom.summary)\nhotkeys: \(hotkeys.summary)"
	}
}

struct ConfigError: Error {
	let reason: String
}

func warnUnknownKeys(_ object: [String: Any], known: Set<String>, in section: String, _ warnings: inout [String]) {
	for key in object.keys.sorted() where !known.contains(key) {
		warnings.append("unknown key \"\(section)\(key)\" ignored")
	}
}

func decodeSection<T: Decodable>(_ type: T.Type, _ object: [String: Any], _ name: String) throws -> T {
	do {
		let data = try JSONSerialization.data(withJSONObject: object)
		return try JSONDecoder().decode(type, from: data)
	} catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context),
		let DecodingError.dataCorrupted(context) {
		let field = context.codingPath.map { $0.stringValue }.joined(separator: ".")
		throw ConfigError(reason: "invalid value at \(name).\(field)")
	}
}

private func section(_ root: [String: Any], _ name: String) throws -> [String: Any]? {
	guard let value = root[name], !(value is NSNull) else { return nil }
	guard let object = value as? [String: Any] else {
		throw ConfigError(reason: "\(name) must be an object")
	}
	return object
}

// The whole file is accepted or rejected. Nothing is clamped or partly applied.
func parseConfig(_ data: Data) throws -> (config: AppConfig, warnings: [String]) {
	guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
		throw ConfigError(reason: "malformed JSON or not an object")
	}
	var config = AppConfig()
	var warnings: [String] = []
	warnUnknownKeys(root, known: ["version", "zoom", "hotkeys"], in: "", &warnings)
	if let version = root["version"], (version as? NSNumber)?.doubleValue != 1 {
		throw ConfigError(reason: "version must be 1")
	}
	if let object = try section(root, "zoom") {
		config.zoom = try ZoomConfig.parse(object, &warnings)
	}
	if let object = try section(root, "hotkeys") {
		config.hotkeys = try HotkeyConfig.parse(object, &warnings)
	}
	return (config, warnings)
}

func loadConfigFile() throws -> (config: AppConfig, warnings: [String]) {
	var info = stat()
	guard stat(configPath, &info) == 0 else {
		throw ConfigError(reason: "file is missing or unreadable")
	}
	// Check the type before opening: reading a FIFO would block the event tap.
	guard (info.st_mode & S_IFMT) == S_IFREG else {
		throw ConfigError(reason: "not a regular file")
	}
	guard info.st_size <= off_t(maxConfigBytes) else {
		throw ConfigError(reason: "file is larger than 64 KB")
	}
	guard let data = FileManager.default.contents(atPath: configPath) else {
		throw ConfigError(reason: "file is unreadable")
	}
	return try parseConfig(data)
}

private func jsonLiteral(_ value: Any) -> String {
	let data = try! JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
	return String(decoding: data, as: UTF8.self)
}

// Default file text. Values found in a legacy WinZoom config replace the defaults.
func initialConfigText(legacy: [String: Any]) -> String {
	let zoom = ZoomConfig.fileDefaults.map { key, fallback in
		"\t\t\(jsonLiteral(key)): \(jsonLiteral(legacy[key] ?? fallback))"
	}.joined(separator: ",\n")
	return """
	{
		"version": 1,
		"zoom": {
	\(zoom)
		},
		"hotkeys": {
			"openSystemSettings": { "enabled": true, "keyCode": 1, "modifiers": ["control", "option", "command"] },
			"quitAllApps": { "enabled": true, "keyCode": 12, "modifiers": ["control", "option", "command"] }
		}
	}

	"""
}

// Creates the file only if nothing is there. Never overwrites.
@discardableResult
func createConfigIfMissing() -> Bool {
	var info = stat()
	if lstat(configPath, &info) == 0 {
		return true
	}
	var legacy: [String: Any] = [:]
	if let data = FileManager.default.contents(atPath: legacyConfigPath) {
		if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
			(try? ZoomConfig.parse(object.filter { $0.key != "version" }, &[String].discard)) != nil {
			legacy = object
			log("migrating zoom settings from \(legacyConfigPath)")
		} else {
			log("warning: \(legacyConfigPath) is invalid; using defaults")
		}
	}
	do {
		try FileManager.default.createDirectory(atPath: configDirectory, withIntermediateDirectories: true)
		try Data(initialConfigText(legacy: legacy).utf8)
			.write(to: URL(fileURLWithPath: configPath), options: .withoutOverwriting)
		log("created config at \(configPath)")
		return true
	} catch {
		log("warning: cannot create \(configPath): \(error.localizedDescription)")
		return false
	}
}

private extension Array where Element == String {
	static var discard: [String] {
		get { [] }
		set {}
	}
}
