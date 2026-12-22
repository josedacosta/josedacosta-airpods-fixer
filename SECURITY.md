# Security policy

## Supported versions

Only the latest commit on `main` is supported.

## Reporting a vulnerability

Please do not open a public issue. Report it privately through
[GitHub private vulnerability reporting](https://github.com/josedacosta/josedacosta-airpods-fixer/security/advisories/new).
You will get an answer within a week.

## Scope

The agent runs as your user (never as root), changes audio device settings through
CoreAudio, quits Apple Music when it opens by itself, and shows notifications
through `osascript`. It reads how long ago the last click or key press was, never
its content. It opens no network connection and stores nothing but its log file,
`~/Library/Logs/airpods-fixer.log`.
