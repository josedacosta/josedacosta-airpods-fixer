## What and why

<!-- The problem this solves and how it was observed. -->

## How it was tested

- [ ] `swiftc -O -o build/airpods-fixer Sources/main.swift` builds with no warning
- [ ] `./build/airpods-fixer --status` runs
- [ ] The changed scenario was exercised on a real Mac with AirPods (macOS version, AirPods model):

## Checklist

- [ ] No new dependency, no polling
- [ ] Every new action is logged
- [ ] README and CHANGELOG updated if behavior changed
