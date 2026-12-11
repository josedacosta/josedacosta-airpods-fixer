#!/bin/sh
# Stops and removes the LaunchAgent and the installed binary. The log is kept.
set -eu
LABEL="info.josedacosta.airpods-fixer"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Library/Application Support/airpods-fixer"
echo "Uninstalled."
