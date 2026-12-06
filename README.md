# DVDaemon

macOS background utility (`dvdaemon`). Replaces WinZoom.

- **ZoomHandler**: Control + scroll sends Cmd +/-. Apps in `excludedBundleIDs` (REAPER) are untouched.
- **HotkeyHandler**: Ctrl+Opt+Cmd+S opens System Settings; Ctrl+Opt+Cmd+Q quits all regular apps except Finder.
- **Finder menu**: extra items when you right-click empty space in a Finder window.

## Install

Needs macOS 13 or later and the Command Line Tools.

```bash
./install.sh
```

Then enable `/usr/local/bin/dvdaemon` under Accessibility and Input Monitoring.
After a rebuild, remove and re-add both entries.

`./install.sh --disable` / `--enable` stops or starts the agent.
It restarts after a failure, not after a clean exit.

## Config

`~/.config/dvdaemon/config.json`, reloaded on save. Invalid files are rejected
as a whole. Check with `dvdaemon --check-config`. Each hotkey has `enabled`,
`keyCode`, and `modifiers` (`control`, `option`, `command`, `shift`).

### Custom hotkeys

Add entries to `hotkeys.custom`. All five fields are required:

```json
"custom": [
	{ "name": "New Terminal Window", "enabled": true, "keyCode": 17,
		"modifiers": ["control", "option", "command"], "command": "open -na Terminal" }
]
```

Commands run with `/bin/zsh -c` from your home folder, with the LaunchAgent's
limited `PATH` (use full paths for Homebrew tools). Invalid entries are skipped
and logged. Restarting the agent may stop commands that are still running.

## Finder menu

`./install.sh` also installs `/Applications/DVDaemonFinder.app`, which carries a
sandboxed Finder Sync extension. You never need to open it. The extension sends
actions to the dvdaemon agent over XPC; launchd starts the agent if needed.

- **New File**: txt, md, rtf, sh, lua, swift, empty zip, and every regular file in
  `~/.config/dvdaemon/templates/` (for example .docx or .xlsx; 50 MB at most).
- **Open Here**: Terminal, Visual Studio Code, Xcode (installed ones only), plus your own apps.
- **Copy Path**: plain, shell-escaped, or a `cd` command.
- **Paste Clipboard as File**: a timestamped .png or .txt.
- **Paste as Symlink / Alias** (when files are copied) and **New Link**.
- **Toggle Hidden Files**: sends Finder its own Cmd+Shift+. shortcut.

The optional `finder` section of the config (all keys optional):

```json
"finder": {
	"enabled": true,
	"newFile": { "enabled": true, "types": ["txt", "md", "rtf", "sh", "lua", "swift", "zip"],
		"renameAfterCreate": true, "executableScripts": true },
	"openHere": { "enabled": true, "terminalBundleID": "com.apple.Terminal",
		"apps": ["terminal", "vscode", "xcode"] },
	"copyPath": true, "pasteAsFile": true, "links": true, "toggleHiddenFiles": true
}
```

`openHere.apps` is the menu, in order. Each entry is a shorthand (`"terminal"`,
`"vscode"`, `"xcode"`) or a custom object:

```json
"apps": ["terminal", "vscode", "xcode", { "label": "Claude", "app": "Claude" }]
```

`label` is the menu title. `app` is an application name, a bundle identifier
(`com.anthropic.claudefordesktop`) or a full `.app` path. The folder is opened
with that app, like `open -a`; what it does with it is up to the app. Entries
whose app is not installed are left out.

### Finder hotkeys

Off by default. They act on the front Finder window and beep if Finder is not in
front. To turn one on, add it under `hotkeys`:

```json
"newTextFile": { "enabled": true, "keyCode": 45, "modifiers": ["control", "option", "command"] }
```

| Name | Default keys (Ctrl+Opt+Cmd) |
|---|---|
| `newTextFile` | N |
| `openTerminalHere` | O |
| `copyFolderPath` | C |
| `toggleHiddenFiles` | H |

### Permissions and limits

- Accessibility is needed to start renaming and to toggle hidden files.
- macOS may ask once to let dvdaemon use Desktop, Documents, Downloads or other
  volumes, and (for hotkeys) to control Finder.
- With ad-hoc signing these grants reset on every rebuild. With a certificate:
  `DVD_SIGN_IDENTITY="Apple Development: …" ./install.sh`
- `config.json` and templates must be real files inside `~/.config/dvdaemon`;
  the sandbox cannot follow a symlink that leads elsewhere.
- No menu in places without a folder (Recents, AirDrop, search results).
- Extension log: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.dveca.dvdaemon"'`
- If the menu is missing, check System Settings > General > Login Items &
  Extensions, then run `killall Finder`.

## Adding a handler

See `Sources/dvdaemon/Core/EventHandler.swift`.
