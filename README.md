<p align="center">
  <img src="mac/App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png" width="112" height="112" alt="PANO icon">
</p>

<h1 align="center">PANO</h1>

<p align="center">
  <b>Puts your monitors and windows back where they were — after sleep, a restart or a reconnected cable.</b><br>
  A menu-bar app for macOS 26.
</p>

<p align="center">
  <a href="https://github.com/grigoryux/pano/actions/workflows/ci.yml"><img src="https://github.com/grigoryux/pano/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26+">
</p>

<p align="center">English · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.png">
    <img src="docs/images/window-light.png" width="800" alt="PANO window: status, profiles, a live model of the desk — monitors with their wallpapers and windows — and the desktops, resolution and brightness of each monitor">
  </picture>
</p>

> [!NOTE]
> The interface is in Russian for now. This page explains what every button does.

## Why

macOS remembers a display arrangement for each exact set of connected displays. That breaks down easily:

- identical monitors — say, the three panels of a portable triple monitor — differ only by the name in their EDID, so after sleep they can swap places;
- a monitor connected through DisplayLink gets a new ID on every connect and shows up seconds after the others;
- a half-connected set is a different set, so macOS applies some other arrangement, resets resolutions and drops every window onto the laptop screen.

Then you put it all back by hand. PANO does it for you.

## How it works

1. **Recognizes each monitor** by the name in its EDID plus vendor, model and serial, and remembers its place — left, middle, right. A name ending in `-L`, `-M` or `-R` is taken as a hint for the place.
2. **Waits for the whole set.** It never acts on a half-connected set: a monitor behind DisplayLink is waited for by name — up to 45 seconds by default, adjustable.
3. **Restores position and resolution** of every monitor in one step, checks the result 1.5 seconds later and retries once.
4. **Moves the windows back** through Accessibility, according to the profile you saved for this set of monitors.

## Features

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
  <img align="right" src="docs/images/menu-light.png" width="300" alt="PANO menu-bar panel: status, a small model of the desk, profiles, Remember and Restore, Restore after sleep, brightness">
</picture>

- **A live model of your desk.** Your monitors with your own wallpapers, and your windows where they stand right now. Hover over *Restore* and the windows on the model show where they will go.
- **Profiles** — several window layouts for one set of monitors ("Work", "Evening"). One click puts the monitors and the windows of a profile in place.
- **Remember / Restore / Undo.** *Remember* («Запомнить») saves how everything stands now; *Restore* («Вернуть») puts it back; right after a restore, *Undo* («Отменить») appears next to the time.
- **Honest results:** a list of the windows PANO couldn't put back, each with the reason.
- **Restore after sleep** («Возвращать после сна») — automatic, once you switch it on. Until then PANO only writes to its log what it would have done.
- **Spaces-aware.** Every monitor shows its desktops as small pictures; windows on a desktop that isn't open yet wait and are placed when you switch to it.
- **Resolution** picker for every monitor, remembered together with the arrangement.
- **Dimming** as "brightness" for monitors without hardware brightness control: a software overlay that ignores clicks and focus, down to 30 %.
- **DisplayLink helpers:** shows how each monitor is connected (directly or through DisplayLink), starts DisplayLink Manager when it isn't running, and on a new Mac downloads the official installer and opens it.
- **The invisible second input.** Some multi-panel monitors show one panel to macOS twice (a direct cable plus DisplayLink); PANO can hide the extra one by mirroring it, so windows don't get lost on a screen nobody sees.
- **Pointer speed above the macOS maximum** — optional, +5 to +100 %.
- Launch at login, one copy at a time, never steals focus.

<br clear="right">

## Requirements

- macOS 26 or later.
- An Apple Silicon Mac to build it.
- The **Accessibility** permission, to move other apps' windows. PANO asks for nothing else.

## Install

**Download:** a signed and notarized build will appear in [Releases](https://github.com/grigoryux/pano/releases). Until then, build it from source — it takes a few minutes.

### Build from source

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/grigoryux/pano.git
cd pano
MONITOR_SIGNING=adhoc bash mac/scripts/install.sh
```

Clone the whole history, not a shallow copy: the build number is the commit count. `install.sh` builds the Release configuration and installs `/Applications/PANO.app`.

Open PANO from Applications. It lives in the menu bar, with no Dock icon, and asks for the Accessibility permission when it first needs to move windows.

The project is signed with its maintainer's certificate by default, so choose your own signing with `MONITOR_SIGNING`:

| Signing | When to use it |
|---|---|
| `MONITOR_SIGNING=adhoc` | No Apple account needed. macOS ties the Accessibility permission to this exact build: after every rebuild, remove PANO in System Settings → Privacy & Security → Accessibility and add it again. |
| `MONITOR_SIGNING=team MONITOR_TEAM_ID=<team ID>` | Your own "Apple Development" certificate. The permission survives rebuilds and certificate renewals. The team ID is the `OU` in `security find-certificate -c "Apple Development" -p \| openssl x509 -noout -subject`. |

`install.sh` replaces `/Applications/PANO.app` only if it is PANO itself (same bundle identifier); if PANO is running, use `install.sh --now` and choose *Relaunch* («Перезапустить») in its menu.

## Privacy and what PANO touches

- **Network:** none, except one button. *Install* («Установить») in the DisplayLink setup step downloads the official DisplayLink Manager installer from synaptics.com, checks that it is signed by DisplayLink Corp and notarized by Apple, and opens it in the macOS Installer. No analytics, no crash reports, no update checks.
- **Your data stays on your Mac.** Monitor arrangements and profiles live in `~/Library/Application Support/agency.uxcode.monitor/`; profiles keep window titles and document paths so that windows can be recognized. The event log, `~/Library/Logs/Monitor/events.jsonl`, contains no app names and no window titles.
- **Permissions:** only Accessibility. PANO never reads window titles from the window server, so macOS never asks it for Screen Recording — which is also why the model shows app icons and colors instead of what's inside the windows. (DisplayLink Manager itself needs Screen Recording; PANO shows where to grant it.)
- **Wallpapers** are read to draw the model, and only from the macOS folders, the shared folders and Pictures, where macOS doesn't ask for permission. A wallpaper stored anywhere else is drawn as a plain color. They are never copied or sent anywhere.
- **Private API, read-only:** three SkyLight calls — `SLSMainConnectionID`, `SLSCopyManagedDisplaySpaces`, `SLSCopySpacesForWindows` — to know which desktop (Space) each window is on. Nothing that moves windows between desktops or writes anything. If a macOS update removes them, PANO falls back to the public `com.apple.spaces` preferences.
- **Pointer speed:** only when you switch it on, PANO adds one steeper acceleration curve through IOKit; quitting PANO puts the system's own back.
- **Not sandboxed:** Accessibility doesn't work in the App Sandbox — which is also why PANO can't be in the Mac App Store.

## Limitations

- The interface is Russian only for now.
- macOS 26 and later. Built and tested on Apple Silicon; the release build is universal, but it hasn't been tested on an Intel Mac.
- Accessibility sees windows only on the desktops that are open; windows on other desktops are placed when you open them.
- Windows are matched by app, document, title and order; two identical windows of one app may occasionally trade places.
- If a monitor comes back after a restart without a name in its EDID, neither macOS nor PANO can recognize it. Replugging its cable fixes it, and PANO says so.
- Tested mostly on one setup: a MacBook Pro with a portable triple monitor — two panels on direct cables, one through DisplayLink. Reports from other setups are very welcome.

## How it's built

Swift 6.2 and SwiftUI, no third-party dependencies. All logic lives in the local package [`mac/MonitorKit`](mac/MonitorKit); the app target in [`mac/App`](mac/App) is a thin shell.

```
MonitorFeatures    app model, menu-bar panel, window
 ├─ MonitorDisplays    monitor identity, set fingerprint, stabilizer, apply planner
 ├─ MonitorWindows     window records, matching, restore planner, desktops (Spaces)
 ├─ MonitorDesign      design tokens, state sheets
 └─ MonitorCore        atomic storage, event log, paths, clock
MonitorBridge      translators from the layers to the window's ports
MonitorMac         the real thing: CoreGraphics, Accessibility, IOKit, dimming overlay
monitor-snap       state sheets as PNG, without windows
```

The display layer and the window layer don't know about each other: the display layer announces when a set of monitors is confirmed, and only then does the window layer move anything. Every system call that changes something lives in its own folder of `MonitorMac`, and a lint script keeps it there.

Detailed architecture notes, in Russian: [`mac/README.md`](mac/README.md). PANO was developed together with AI coding agents; the working rules they follow (also in Russian) are in [`CLAUDE.md`](CLAUDE.md).

`test.sh` runs the package tests and needs no signing; `gate.sh` runs everything — lint, tests, state sheets, Debug and Release builds, self-checks:

```sh
bash mac/scripts/test.sh
MONITOR_SIGNING=adhoc bash mac/scripts/gate.sh
```

Every script ends with `TRUE_EXIT=<code>`. The self-checks only read the system; a step that can't run on your Mac is reported as skipped (exit code 75), not as a failure.

## Contributing

Issues and pull requests are welcome, in English or Russian — see [CONTRIBUTING.md](CONTRIBUTING.md). Security problems: [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © uxcode.agency
