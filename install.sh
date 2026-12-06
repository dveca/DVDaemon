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
APP="/Applications/DVDaemonFinder.app"
APPEX="$APP/Contents/PlugIns/DVDaemonFinderSync.appex"
EXT_ID="com.dveca.DVDaemonFinder.FinderSync"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# Ad-hoc by default. Set DVD_SIGN_IDENTITY to a certificate name or hash from
# "security find-identity -v -p codesigning" to keep permissions across rebuilds.
SIGN_IDENTITY="${DVD_SIGN_IDENTITY:--}"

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
	BIN_DIR="$(swift build -c release --package-path "$SRC_DIR" --show-bin-path)"
	BUILT="$BIN_DIR/dvdaemon"
}

# Assembles and signs the host app and its extension, inside first. The staging
# folder is under .build so that it is not indexed or registered.
stage_finder_app() {
	STAGE="$SRC_DIR/.build/finder-stage"
	local app="$STAGE/DVDaemonFinder.app"
	local appex="$app/Contents/PlugIns/DVDaemonFinderSync.appex"
	rm -rf "$STAGE"
	mkdir -p "$app/Contents/MacOS" "$appex/Contents/MacOS"
	cp "$SRC_DIR/Bundles/DVDaemonFinder/Info.plist" "$app/Contents/Info.plist"
	cp "$BIN_DIR/DVDaemonFinder" "$app/Contents/MacOS/"
	cp "$SRC_DIR/Bundles/DVDaemonFinderSync/Info.plist" "$appex/Contents/Info.plist"
	cp "$BIN_DIR/DVDaemonFinderSync" "$appex/Contents/MacOS/"
	codesign --force --sign "$SIGN_IDENTITY" \
		--entitlements "$SRC_DIR/Bundles/DVDaemonFinderSync/FinderSync.entitlements" "$appex"
	codesign --force --sign "$SIGN_IDENTITY" "$app"
	codesign --verify --strict "$app"
}

install_finder_app() {
	[ ! -d "$APPEX" ] || pluginkit -r "$APPEX" || true
	rm -rf "$APP"
	ditto "$STAGE/DVDaemonFinder.app" "$APP"
	rm -rf "$STAGE"
	# Every running copy, so that no old build keeps serving the menu.
	pkill -x DVDaemonFinderSync || true
	"$LSREGISTER" -f -R -trusted "$APP"
	pluginkit -a "$APPEX" || echo "warning: could not register the Finder extension" >&2
	pluginkit -e use -i "$EXT_ID" || true
}

extension_enabled() {
	for _ in 1 2 3 4 5; do
		pluginkit -m -i "$EXT_ID" | grep -q '^+' && return 0
		sleep 1
	done
	return 1
}

full_install() {
	build
	stage_finder_app
	# sudo first: if it fails, whatever is running now stays running.
	sudo mkdir -p /usr/local/bin
	stop_agent "$LABEL"
	sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	# An ad-hoc signature changes on every rebuild, so permissions must be re-added.
	# A certificate in the login keychain is not visible to root, so sign a copy.
	if [ "$SIGN_IDENTITY" = "-" ]; then
		sudo codesign --force --sign - --identifier "$LABEL" "$BIN"
	else
		codesign --force --sign "$SIGN_IDENTITY" --identifier "$LABEL" "$BUILT"
		sudo install -m 755 -o root -g wheel "$BUILT" "$BIN"
	fi
	"$BIN" --init-config
	"$BIN" --check-config || echo "warning: fix the config; defaults are used until then" >&2
	# Remove the old WinZoom agent (its source folder and config are kept).
	stop_agent "$OLD_LABEL"
	rm -f "$OLD_PLIST"
	mkdir -p "$HOME/Library/LaunchAgents"
	install -m 644 "$SRC_DIR/LaunchAgent/$LABEL.plist" "$PLIST"
	start_agent
	# After the agent is running, so a failure here does not leave it stopped.
	install_finder_app
	if extension_enabled; then
		echo "Finder extension registered and enabled."
	else
		echo "warning: enable DVDaemon in System Settings > General > Login Items & Extensions" >&2
	fi
	cat <<NEXT

Installed and started. Finish setup:
	1. System Settings > Privacy & Security > Accessibility
	2. System Settings > Privacy & Security > Input Monitoring
	Enable dvdaemon in BOTH. If it is not listed, click "+", press
	Cmd+Shift+G and enter $BIN
	3. Restart: launchctl kickstart -k $DOMAIN/$LABEL
Finder menu: right-click empty space in a Finder window.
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
		pluginkit -e use -i "$EXT_ID" || true
		;;
	--disable)
		stop_agent "$LABEL"
		launchctl disable "$DOMAIN/$LABEL"
		# Without the agent the menu items could not do anything.
		pluginkit -e ignore -i "$EXT_ID" || true
		;;
	*) echo "Usage: ./install.sh [--enable|--disable]" >&2; exit 2 ;;
esac
