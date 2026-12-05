# DVDaemon

macOS background utility (`dvdaemon`). Replaces WinZoom.

- **ZoomHandler**: Control + scroll sends Cmd +/-. Apps in `excludedBundleIDs` (REAPER) are untouched.
- **HotkeyHandler**: Ctrl+Opt+Cmd+S opens System Settings; Ctrl+Opt+Cmd+Q quits all regular apps except Finder.

## Install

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

## Adding a handler

See `Sources/dvdaemon/Core/EventHandler.swift`.
