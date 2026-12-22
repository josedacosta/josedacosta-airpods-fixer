#!/bin/sh
# Builds airpods-fixer and installs it as a per-user LaunchAgent (starts at login,
# restarted if it ever exits). Usage: scripts/install.sh [agent arguments...]
# Example: scripts/install.sh --volume 80
set -eu
cd "$(dirname "$0")/.."

# --- Paths --------------------------------------------------------------------

LABEL="info.josedacosta.airpods-fixer"
DOMAIN="gui/$(id -u)"
BUILD="build/airpods-fixer"
BIN_DIR="$HOME/Library/Application Support/airpods-fixer"
BIN="$BIN_DIR/airpods-fixer"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/airpods-fixer.log"

# --- Arguments ----------------------------------------------------------------

# These print and exit, so launchd would restart the agent forever.
for arg in "$@"; do
  case "$arg" in
    --status | -h | --help)
      echo "install.sh: $arg cannot be used for the background agent" >&2
      exit 2
      ;;
  esac
done

# --- Build --------------------------------------------------------------------

mkdir -p build "$BIN_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
if [ ! -x "$BUILD" ] || [ -n "$(find Sources/main.swift scripts/install.sh -newer "$BUILD")" ]; then
  swiftc -O -o "$BUILD" Sources/main.swift
fi

# Reject bad arguments before touching the installed agent. Only known options and
# numbers pass, so the arguments need no XML escaping below.
"$BUILD" "$@" --status > /dev/null

# --- Install ------------------------------------------------------------------

# Rename instead of overwriting: macOS kills a running binary changed in place.
cp "$BUILD" "$BIN.new"
mv -f "$BIN.new" "$BIN"

ARGS=""
for arg in "$@"; do ARGS="$ARGS    <string>$arg</string>
"; done

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BIN</string>
$ARGS  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLIST

# --- Start --------------------------------------------------------------------

# bootout can return before the old agent is gone; bootstrap fails until then.
launchctl bootout "$DOMAIN/$LABEL" 2> /dev/null || true
tries=0
until launchctl bootstrap "$DOMAIN" "$PLIST" 2> /dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -ge 20 ]; then
    echo "install.sh: launchd refused to start the agent" >&2
    launchctl bootstrap "$DOMAIN" "$PLIST"
    exit 1
  fi
  sleep 0.25
done
echo "Installed. Log: $LOG"
