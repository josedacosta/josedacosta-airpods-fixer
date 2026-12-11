# Contributing

Thanks for helping fix AirPods on macOS. Issues and pull requests are welcome.

## Ground rules

- **No dependencies.** Swift and Apple frameworks (CoreAudio, AppKit) only, built
  with a single `swiftc` call.
- **Event-driven only.** Use CoreAudio property listeners; never poll.
- **Log every action** the agent takes, so users can see what changed and why.
- **Never override an explicit choice.** Only the system *default* devices are
  changed; a mic an app selected by name must keep working.
- **Explain the why.** Non-obvious behavior gets a comment stating the problem it
  solves and how it was observed.
- Everything (code, comments, docs, commit messages) is written in American English.

## Build and test

```sh
swiftc -O -o build/airpods-fixer Sources/main.swift   # must build with no warning
./build/airpods-fixer --status                        # current devices and call mode
./build/airpods-fixer --dry-run                       # logs what it would change, changes nothing
```

Then exercise the scenario you touched on a real Mac with AirPods: force the
default input to the AirPods, switch the output away and back, reconnect them…
Selecting an input device does not open it, so this does not degrade the sound.

## Commits and pull requests

- Small, focused commits following [Conventional Commits](https://www.conventionalcommits.org/)
  (`feat:`, `fix:`, `docs:`, `refactor:`, `chore:`).
- Describe in the pull request what you observed, what you changed and how you
  tested it (macOS version, AirPods model).
- Add a line to [CHANGELOG.md](CHANGELOG.md) under *Unreleased*.
