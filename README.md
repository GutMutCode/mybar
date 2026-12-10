<p align="center">
  <img src="Resources/icon/icon_1024.png" width="160" alt="MyBar icon">
</p>

<h1 align="center">MyBar</h1>

A native SwiftUI status bar for macOS, built to work with
[yabai](https://github.com/koekeishiya/yabai) and [skhd](https://github.com/koekeishiya/skhd).
It replaces the menu bar area with floating "islands", spring animations, and frosted popups.

![Bar](docs/bar.png)

*Hovering the status island unfolds every value:*

![Bar with the status island hovered](docs/bar-hover.png)

<p>
  <img src="docs/volume.png" width="320" alt="Volume popup">
  <img src="docs/calendar.png" width="260" alt="Calendar popup">
</p>

## Features

| Widget | On the bar | Popup |
|---|---|---|
| Apple | logo | System Settings, Activity Monitor, lock, sleep, reload / quit MyBar |
| Spaces | yabai spaces per display with real app icons; active space highlight slides between spaces | right-click: layout (BSP / Stack / Float), balance, create / destroy space |
| Layout | current yabai layout, `n/m` position in a stack; expands on hover | click cycles bsp → stack → float |
| Front app | icon + name, animated on switch | unfolds into the app's menus (Island popups, hover to switch, submenus, shortcuts) |
| Secure input | 🔒 chip naming the app holding Secure Input (shortcuts blocked), only while it lasts | why shortcuts fail, switch to / quit that app |
| Media | now playing + equalizer animation (centered, only while something plays) | artwork, progress bar, previous / −15 s / play-pause / +15 s / next |
| CPU | sparkline + usage | larger graph, top processes |
| Wi-Fi | signal-strength symbol + SSID | IP, router, RSSI |
| Bluetooth | lowest battery of connected devices | connect / disconnect devices, power toggle |
| Volume | output device symbol + level, scroll to change | slider, mute, output device picker; fixed-volume outputs (HDMI) are detected |
| Battery | level with color states | time remaining, charge bar |
| Clock | `Fri. 04 Dec.  14:56` | month calendar |

Status values (CPU %, SSID, Bluetooth / volume / battery levels) stay folded behind their icons and
unfold when something happens — a volume or network change, a device connecting, the charger being
plugged in — or while low / under load; hover the status island to see them all.

Volume and battery are event-driven (CoreAudio / IOKit listeners), CPU uses `host_processor_info`,
and yabai state is fetched as one consistent snapshot per (debounced) event.
Idle cost is roughly 0.5 % CPU and ~35 MB RAM.

## Requirements

- macOS 14 Sonoma or later, Apple Silicon (Homebrew in `/opt/homebrew`)
- Swift 5.10+ — the Xcode Command Line Tools are enough (`xcode-select --install`)
- [yabai](https://github.com/koekeishiya/yabai) — spaces and layouts (focusing spaces needs the scripting addition)
- `brew install blueutil nowplaying-cli` — Bluetooth and media widgets
- Optional: to show the Wi-Fi SSID without granting location access, run `sudo ipconfig setverbose 1` once

## Install

```sh
git clone https://github.com/GutMutCode/mybar.git
cd mybar
./install.sh
```

`install.sh` builds a release binary, wraps it in `~/Applications/MyBar.app`, links the
`mybar` CLI into `/opt/homebrew/bin`, and installs a LaunchAgent
(`~/Library/LaunchAgents/com.gutmutcode.mybar.plist`) so MyBar starts at login and is
restarted if it crashes. Run it again after changing the code.

Previous / next on YouTube in Chrome go through the page itself (YouTube ignores the system
commands on a single video), which needs Chrome's **View → Developer → Allow JavaScript from
Apple Events** (per profile) and, on first use, allowing MyBar to control Google Chrome.

The app menu reads the front app's menus through the Accessibility API, so the first click
asks for permission (System Settings → Privacy & Security → Accessibility → MyBar).
`install.sh` signs with your Apple Development identity when one is in the keychain, so the
grant survives rebuilds; with an ad-hoc signature macOS forgets it after every build.

## CLI

```text
mybar --layout [cycle|bsp|stack|float] [space]   change a yabai space layout
mybar --trigger <event>   refresh widgets (yabai, media, volume, bluetooth, wifi, all)
mybar --toggle            show / hide MyBar
mybar --reload            restart MyBar
mybar --quit              quit MyBar
```

`--layout` works even when the app isn't running; the others talk to the running app via
distributed notifications.

## yabai / skhd integration

Add to `yabairc` so window changes update the bar immediately (space and app switches are
picked up automatically):

```sh
for ev in window_focused window_created window_destroyed window_minimized window_deminimized application_hidden application_visible; do
  yabai -m signal --add label="mybar_$ev" event=$ev action="/opt/homebrew/bin/mybar --trigger yabai"
done
```

Example `skhdrc` bindings:

```sh
ctrl + alt - tab    : /opt/homebrew/bin/mybar --layout cycle
shift + alt - space : /opt/homebrew/bin/mybar --toggle
```

## Uninstall

```sh
launchctl bootout gui/$(id -u)/com.gutmutcode.mybar
rm ~/Library/LaunchAgents/com.gutmutcode.mybar.plist /opt/homebrew/bin/mybar
rm -r ~/Applications/MyBar.app
```

## Notes

- Popups stretch out of the clicked item ("Island") and glide between items; the Apple menu switches to the "Grow" style.
- The colour palette is Catppuccin Mocha with a pink accent; see `Theme` in `Sources/MyBar/Core.swift`.
- The app icon is drawn in SwiftUI by `Resources/icon/make_icon.swift`
  (`swift Resources/icon/make_icon.swift Resources/icon/icon_1024.png`, then rebuild `Resources/AppIcon.icns` with `sips` + `iconutil`).
- MyBar sits above the native menu bar; turning on "Automatically hide and show the menu bar" is optional.
- A fixed-volume output is labelled `고정` ("fixed") — change it in `RightWidgets.swift` if you prefer another word.

## License

[MIT](LICENSE)
