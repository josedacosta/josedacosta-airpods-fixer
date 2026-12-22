# airpods-fixer

A tiny macOS background agent that fixes the AirPods annoyances Apple never fixed:
playback that suddenly turns muffled and mono, the wrong volume after every
reconnection, Apple Music opening on its own, and no way to know which app broke
the sound.

No UI, no dependencies, a single Swift file. It reacts to CoreAudio events only,
so it uses no CPU between device changes.

## Why this exists

If you listen to music or videos on AirPods connected to a Mac, you have probably
heard this: the sound abruptly becomes flat, mono and "phone-like", as if the
music were playing through a phone call. It stays that way until you fiddle with
the input and output devices in System Settings, or put the AirPods back in their
case. Apple has never offered a setting to prevent it.

The volume is the second annoyance: each time the AirPods reconnect, macOS and the
AirPods firmware restore an arbitrary previous level, sometimes a second or two
after the connection, so setting it once is not enough.

This project fixes both from the Mac side, and tells you which app is responsible
when the sound degrades.

## Why the sound breaks

Classic Bluetooth audio cannot carry high-quality stereo to the earbuds and the
microphone signal back at the same time. The AirPods therefore use two profiles:

| Profile | Used for | Quality |
|---|---|---|
| **A2DP** | Listening | Stereo AAC, 48 kHz |
| **HFP** (hands-free) | Listening **and** the mic | Mono, 16 to 24 kHz |

The link switches to HFP as soon as **any** app opens the AirPods microphone.
The trap is that macOS makes the AirPods the **default input** every time they
connect, and offers no way to opt out. So the first app that opens "the default
mic" switches your music to call quality, even when you never meant to use the
AirPods mic:

- a messaging or call app idling with the mic open;
- a dictation or voice notes app;
- even the System Settings *Sound* pane: its input level meter opens the selected
  mic, so going to Settings to fix the problem makes it worse.

Measured on a real Mac through the unified log (`coreaudiod`, category `BTAudio`):
connecting alone keeps A2DP; the switch to the HFP profile (`tsco`) happens only
when a process opens the default input.

A second, rarer bug: macOS sometimes keeps the HFP session after the app has
released the mic. The sound then stays muffled for good. Switching the output away
and back does not help; only a Bluetooth reconnection does.

## What it fixes

| Problem | Fix |
|---|---|
| Playback suddenly sounds muffled, mono, "phone-like" | **Mic guard**: whenever a Bluetooth mic becomes the default input, the built-in mic is put back as the default input. The AirPods stay in A2DP. |
| Wrong volume when the AirPods come back | **Connect levels**: when the AirPods become the output, the output volume is set to 95 % with the balance centered, and the default (built-in) mic to 100 %. These levels are re-asserted over about 6 seconds, because macOS and the firmware apply their own a moment later. |
| AirPods connected, but the sound still plays on the speakers | A Bluetooth output that appears becomes the default output. |
| Apple Music opens by itself | **Music guard**: Music is quit at launch if a Bluetooth output is connected and you did not click or press a key in the second before. Open it yourself and it stays open. |
| "Which app did this?" | **Call-mode watchdog**: a notification names the app the moment it opens the AirPods mic. |
| Sound stays muffled after the app stopped | The watchdog detects it after 10 seconds and tells you to put the AirPods in the case for 10 seconds, the only reliable reset. |

Apps that select a microphone **by name** (in Zoom, Teams or a messaging app's
settings) are not affected: only the system **default** input is changed, so if
you explicitly choose the AirPods mic for a call, it still works.

## Requirements

- macOS 14 Sonoma or later (the watchdog relies on CoreAudio process objects).
- The Xcode command line tools, for `swiftc`: `xcode-select --install`.

## Install

```sh
git clone https://github.com/josedacosta/josedacosta-airpods-fixer.git
cd josedacosta-airpods-fixer
scripts/install.sh               # output 95 %, balance centered, input 100 %, mic guard on
scripts/install.sh --volume 80   # any agent option can be passed through
```

The script builds the agent with `swiftc`, copies the binary to
`~/Library/Application Support/airpods-fixer/` and registers the per-user
LaunchAgent `info.josedacosta.airpods-fixer`, which starts at login and is
restarted if it ever exits. Run it again after pulling changes, or to change the
options.

```sh
tail -f ~/Library/Logs/airpods-fixer.log   # changes made, repeats within 10 s omitted
scripts/uninstall.sh                       # stop and remove it (the log is kept)
```

## Options

```
--volume <0-100>        Output volume applied when the AirPods become the output (default 95)
--input-volume <0-100>  Input volume of the default (non-Bluetooth) mic on connect (default 100)
--no-volume             Do not touch output volume, balance or input volume
--no-mic-guard          Let a Bluetooth mic stay the default input
--no-music-guard        Let the AirPods open Apple Music
--dry-run               Log what would change without changing anything
--status                Print the current audio devices and exit
```

## How it works

- **Event-driven.** The agent registers CoreAudio property listeners on the device
  list, the default input and the default output, plus, for each Bluetooth device,
  "is the mic in use" and the nominal sample rate. Then it sleeps; nothing is
  polled.
- **Call mode detection.** A Bluetooth output below 44.1 kHz is on HFP: AirPods drop
  to 24 kHz (AAC-ELD) or 16 kHz (mSBC) in call mode.
- **Naming the culprit.** CoreAudio process objects tell, live, which process
  records from which device, so the agent can name the app instead of making you
  dig through the unified log.
- **Music guard.** The AirPods can send "Play" on their own. `bluetoothd` passes it to
  `mediaremoted`, which opens Apple Music when no other player is active. macOS has no
  setting for this, and disabling `rcd`, the usual advice, targets a service that is not
  involved (checked on macOS 27.2). The agent reads only how long ago the last click or
  key press was, never its content, so it needs no permission.
- **Re-assert window.** Input and levels are re-applied at 0, 0.5, 1.5, 3 and 6
  seconds after a connection. After that window, your own adjustments are left
  alone until the next connection.

## Troubleshooting

`airpods-fixer --status` shows the default devices, each device's sample rate,
whether the AirPods are in call mode, and which process records from each mic:

```sh
~/Library/Application\ Support/airpods-fixer/airpods-fixer --status
```

For past events, the unified log records which process opened the AirPods mic:

```sh
/usr/bin/log show --last 1d --style compact \
  --predicate 'process == "coreaudiod" AND category == "BTAudio" AND eventMessage CONTAINS "isInput Input"'
```

Look at the `PID=` of the `StartIO: triggered` lines around those timestamps.
In zsh, use `/usr/bin/log`: the bare `log` is a shell builtin.

## Known limitations

- Calls in apps left on "default mic" use the Mac's mic instead of the AirPods mic.
  Select the AirPods mic explicitly in that app if you want it.
- A manual volume change within about 6 seconds of connecting is overridden once.
- Putting the AirPods back in your ears without a reconnection fires no event, so
  the levels are only applied on connection or output switch.
- With AirPods connected, Apple Music opened by Siri, a script or a shortcut that needs
  no click or key press is quit too. If you happen to click or type at the very moment
  the AirPods send "Play", Music opens. Use `--no-music-guard` to turn the guard off.
- A stuck HFP session cannot be reset reliably from software: the agent tells you
  what to do instead of disconnecting the AirPods behind your back.

## Roadmap

Other known AirPods issues that can be fixed from the Mac:

- Remember the volume per device instead of a fixed value.
- Keep the AirPods on the Mac while audio is playing (automatic switching to an
  iPhone steals them mid-playback).
- Restore the previous output when the AirPods disconnect.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). To report a vulnerability, see
[SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 José DA COSTA
