// Single-quoted for POSIX shells: safe for every character.
public func shellQuoted(_ path: String) -> String {
	"'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

// A ready-to-paste cd line. zsh and bash expand "!" inside double quotes
// interactively, so such paths use single quotes instead.
public func cdCommand(_ path: String) -> String {
	if path.contains("!") {
		return "cd " + shellQuoted(path)
	}
	var escaped = ""
	for character in path {
		if character == "\\" || character == "\"" || character == "$" || character == "`" {
			escaped.append("\\")
		}
		escaped.append(character)
	}
	return "cd \"\(escaped)\""
}
