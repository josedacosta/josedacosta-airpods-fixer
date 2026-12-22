# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- Mic guard: keeps the built-in mic as the default input so the AirPods stay in
  high-quality A2DP playback.
- Connect levels: output 95 %, balance centered and input 100 % when the AirPods
  become the output, re-asserted over about 6 seconds.
- A Bluetooth output that appears becomes the default output.
- Call-mode watchdog: names the app that opens the AirPods mic and detects a
  stuck hands-free session.
- Music guard: quits Apple Music when the AirPods open it. `--no-music-guard` turns
  it off.
- `--status`, `--dry-run`, `--volume`, `--input-volume`, `--no-volume` and
  `--no-mic-guard` options.
- Install and uninstall scripts for a per-user LaunchAgent.

### Changed

- Repeated log lines are written once per 10 seconds.
- `install.sh` skips the build when nothing changed, rejects invalid options before
  touching the installed agent, and replaces the running binary safely.

### Security

- App names shown in notifications are passed to `osascript` as data, never as
  part of the script.
