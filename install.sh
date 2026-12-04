#!/bin/bash
# Build, install and control DVDaemon.
set -euo pipefail

LABEL="com.dveca.dvdaemon"
BIN="/usr/local/bin/dvdaemon"
DOMAIN="gui/$(id -u)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
OLD_LABEL="com.donveca.winzoom"
OLD_PLIST="$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"

die() { echo "error: $*" >&2; exit 1; }

# bootout can finish asynchronously, so wait until the service is gone.
stop_agent() {
	launchctl print "$DOMAIN/$1" >/dev/null 2>&1 || return 0
	launchctl bootout "$DOMAIN/$1" 2>/dev/null || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		launchctl print "$DOMAIN/$1" >/dev/null 2>&1 || return 0
		sleep 1
	done
	die "could not stop $1"
}

start_agent() {
	launchctl enable "$DOMAIN/$LABEL"
	for _ in 1 2 3 4 5; do
		launchctl bootstrap "$DOMAIN" "$PLIST" && return 0
		sleep 1
	done
	die "launchctl bootstrap failed for $PLIST"
}

build() {
	swift build -c release --package-path "$SRC_DIR"
	BUILT="$(swift build -c release --package-path "$SRC_DIR" --show-bin-path)/dvdaemon"
}

full_install() {
	build
	# sudo first: if it fails, whatever is running now stays running.
	sudo mkdir -p /usr/local/bin
	stop_agent "$LABEL"
	sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	# Ad-hoc signature. It changes on every rebuild, so permissions must be re-added.
	sudo codesign --force --sign - --identifier "$LABEL" "$BIN"
	"$BIN" --init-config
	"$BIN" --check-config || echo "warning: fix the config; defaults are used until then" >&2
	# Remove the old WinZoom agent (its source folder and config are kept).
	stop_agent "$OLD_LABEL"
	rm -f "$OLD_PLIST"
	mkdir -p "$HOME/Library/LaunchAgents"
	install -m 644 "$SRC_DIR/LaunchAgent/$LABEL.plist" "$PLIST"
	start_agent
	cat <<NEXT

Installed and started. Finish setup:
	1. System Settings > Privacy & Security > Accessibility
	2. System Settings > Privacy & Security > Input Monitoring
	Enable dvdaemon in BOTH. If it is not listed, click "+", press
	Cmd+Shift+G and enter $BIN
	3. Restart: launchctl kickstart -k $DOMAIN/$LABEL
Logs: /tmp/dvdaemon.err.log
Config: $HOME/.config/dvdaemon/config.json
NEXT
}

[ "$(id -u)" -ne 0 ] || die "run without sudo; the script asks for it when needed"

case "${1:-}" in
	"") full_install ;;
	--enable)
		[ -x "$BIN" ] && [ -f "$PLIST" ] || die "not installed; run ./install.sh first"
		stop_agent "$LABEL"
		start_agent
		;;
	--disable)
		stop_agent "$LABEL"
		launchctl disable "$DOMAIN/$LABEL"
		;;
	*) echo "Usage: ./install.sh [--enable|--disable]" >&2; exit 2 ;;
esac
