# Contributing to PANO

Thanks for helping. PANO moves other apps' windows and rearranges monitors, so it has to stay predictable: it never acts on a half-connected set of monitors, never steals focus and never touches anything it wasn't asked to. The rules below keep it that way.

You can write issues, pull requests and commit messages in English or Russian.

## Set up

- macOS 26 on an Apple Silicon Mac, Xcode 26, `brew install xcodegen`.
- Clone the whole history (no `--depth`): the build number is the commit count.
- Pick a signing mode (details in the [README](README.md#build-from-source)):
  - `MONITOR_SIGNING=team MONITOR_TEAM_ID=<your team>` — the most comfortable for development: the Accessibility permission survives rebuilds;
  - `MONITOR_SIGNING=adhoc` — no Apple account; re-grant the Accessibility permission after every rebuild.

## Before you open a pull request

Run the gate and check that its last line is `TRUE_EXIT=0`:

```sh
MONITOR_SIGNING=adhoc bash mac/scripts/gate.sh
```

It runs lint, the package tests, the state sheets, the Debug and Release builds with a signature check, and read-only self-checks on your real monitors and windows. A self-check that can't run on your Mac (no permission, no user session) is reported as skipped — exit code 75 — not as a failure. CI runs the same steps, except the live self-checks.

Every script ends with `TRUE_EXIT=<code>`. Heavy scripts share one lock (`/tmp/monitor-gate.lock`), so parallel runs wait for each other.

| Command | What it does |
|---|---|
| `bash mac/scripts/lint.sh` | the rules below that can be checked in code |
| `bash mac/scripts/test.sh [--filter <suite>]` | package tests, no signing needed |
| `bash mac/scripts/snapshots.sh` | state sheets → `.context/design/*.png` |
| `bash mac/scripts/build.sh` | Debug build (`CONFIGURATION=Release` for Release) + signature check |

## Rules

Enforced by `mac/scripts/lint.sh` where possible:

- **Never steal focus.** `activate` and bringing a window to front happen only in the click handler (`MonitorFeatures/OwnerAction.swift`) and in the dimming overlay (`MonitorMac/Dimming/`), which ignores the mouse and never takes focus.
- **Writes live in one place each.** Other apps' windows are moved only in `MonitorMac/Windows/`, monitors are rearranged only in `MonitorMac/Displays/`, pointer speed is written only in `MonitorMac/Pointer/`. Everything else — including tests — can only read.
- **No new private API.** The single exception is three read-only SkyLight calls in `MonitorMac/Windows/SkyLightSpaces.swift`; nothing that writes.
- **Privacy.** Window titles come only through Accessibility, never from the window server (`kCGWindowName` would trigger the Screen Recording prompt). The event log never contains app names, window titles or profile names.
- **Tests never touch the real screen.** Windows in tests are hidden off-screen (`HiddenWindow`); every button gets a test with a real click.
- **Design:** flat colors only — no gradients anywhere; system switches, sliders, pop-ups and glass only through the wrappers in `MonitorDesign` (state sheets can't draw the system ones).
- **Words in the UI** are short and plain: a status in two to four words, details only when something failed, and an action that helps instead of a pointer to the log.

The full set of project rules and the traps found so far are in [`CLAUDE.md`](CLAUDE.md) and [`mac/README.md`](mac/README.md) (both in Russian).

## Commit messages and pull requests

Say what changes for the person using PANO and, for a fix, what the root cause was. Keep pull requests focused; history is never rewritten (`main` doesn't accept force-pushes), and pull requests are squash-merged.

## По-русски

Задачи, описания изменений и комментарии можно писать по-русски. Перед запросом на слияние — `gate.sh` с последней строкой `TRUE_EXIT=0`. Правила проекта подробно — в `CLAUDE.md` и `mac/README.md`.
