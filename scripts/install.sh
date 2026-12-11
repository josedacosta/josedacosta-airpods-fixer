#!/bin/sh
# Builds airpods-fixer and installs it as a per-user LaunchAgent (starts at login,
# restarted if it ever exits). Usage: scripts/install.sh [agent arguments...]
# Example: scripts/install.sh --volume 80
set -eu
cd "$(dirname "$0")/.."

LABEL="info.josedacosta.airpods-fixer"
BIN_DIR="$HOME/Library/Application Support/airpods-fixer"
BIN="$BIN_DIR/airpods-fixer"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/airpods-fixer.log"

mkdir -p build "$BIN_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
swiftc -O -o build/airpods-fixer Sources/main.swift
cp build/airpods-fixer "$BIN"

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

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed. Log: $LOG"
