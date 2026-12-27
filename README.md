# LightTab

[Website](https://zccxl.github.io/LightTab/en/) · [Download for Mac](https://github.com/zccxl/LightTab/releases/latest) · [简体中文](README.zh-CN.md) · [Privacy](PRIVACY.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md)

LightTab is a free, open-source **macOS window switcher**. Press **Command-Tab (⌘Tab)** to switch apps or jump directly to a full-screen window on another Space. Regular windows stay grouped by app.

![LightTab moving the selection between Chrome’s first and second full-screen windows and its regular windows](docs/images/switching.gif)

With two full-screen Chrome windows and one regular window, the switcher shows three Chrome icons. Hold ⌘, press Tab to select one and release ⌘ to switch. The animation shows the numbering and orange dots in 1.7.

**Choose a regular window in 1.9.0.** Hold ⌘, select an app and press ↓. Use Tab, Shift-Tab or the arrow keys to choose a window. Press ↑ to return to the app list, or release ⌘ to switch. LightTab requests the window list only on ↓. Visible windows come first and show their size. Numbers apply to this list only. A dash marks a minimized window.

**Space indicators** use the current Space on the display showing the panel as the starting point. On a full-screen icon, `‹1` means one Space left and `2›` means two Spaces right. Both halves of Split View count as one Space. A small monitor means another display, a gray ring means a hidden app and a gray dash means all windows in the group are minimized.

On small icons, an orange dot saves space. Select the icon to see the direction when available. An orange dot also marks an out-of-view target with an unknown location. With VoiceOver enabled, pause on an item to hear its name, available location or state, and position in the list.

[Try the full-screen window demo](https://zccxl.github.io/LightTab/en/guides/full-screen-windows/) · [Switch across Spaces](https://zccxl.github.io/LightTab/en/guides/spaces/) · [Install and grant permissions](https://zccxl.github.io/LightTab/en/guides/install/)

**Apple silicon · macOS 13 or later · Swift and AppKit**

Starting with 1.7.0, LightTab follows your Mac’s preferred language and supports English and Simplified Chinese. Use **Language** (语言) to switch immediately or return to the system default.

## Install

1. Open the [latest release](https://github.com/zccxl/LightTab/releases/latest). Under **Assets**, download the `.dmg` and `SHA256SUMS.txt`. In Terminal, run `shasum -a 256 -c SHA256SUMS.txt` in the folder containing both files. Check that the DMG filename matches and the result is `OK`.
2. Open the DMG, drag **LightTab** into **Applications**, then launch it from there.
3. This build is self-signed and has no Apple notarization. If macOS cannot verify the developer and you trust the download, try opening the app once, then choose **System Settings → Privacy & Security → Open Anyway** for LightTab. Confirm the prompt. If macOS reports malware or damage, stop and check the download. [Apple’s guide](https://support.apple.com/en-us/102445)
4. In **Privacy & Security**, select LightTab under **System & App Protection Override** on macOS 27.3 or later. “Choose Apps” restricts access to selected apps. Global switching requires permission to control all apps. On earlier releases, follow the system prompt for Accessibility or Device Control and Data Access.
5. Hold ⌘ and press Tab to verify the shortcut. Press Esc to cancel. Enable **Input Monitoring** only if the setup window requests it. [How LightTab handles input](PRIVACY.md)

## Switch windows

| Action | Result |
| --- | --- |
| Tap ⌘Tab | Jump to the previous target without showing the panel. |
| Hold ⌘ and press Tab | Show the switcher on the display under the pointer. Press Tab again to advance. |
| ⇧Tab or ← / → while holding ⌘ | Move backward or step in either direction. |
| ↓ / ↑ | Show the selected app’s regular windows or return to the app list. Releasing ⌘ while the list loads cancels the switch. |
| Release ⌘ or press Return | Switch to the selection and restore a minimized or hidden target. |
| Hover or click | Select a target or switch immediately. |
| Esc | Cancel. |
| ⌘Q or ⌘H in the app list | Quit or hide the **entire app**, including its full-screen windows. Finder is protected from quitting. These shortcuts pause in the window list. Press ↑ to return. |

Click the menu bar icon or **open LightTab again** to bring up its menu next to the pointer. This also works when macOS hides the icon.

| Menu label | What it does |
| --- | --- |
| Panel Size | Drag to preview 60%–180%. The slider snaps to the default near 100%. The panel fits on one row and remembers your setting. |
| Replace the System ⌘Tab Switcher | Toggle interception. A dash means the switch is on but interception is unavailable. |
| Open at Login | Start at login. |
| Permissions… | Review permissions. |
| Memory Usage | Check current memory use. |
| Quit LightTab | Quit and restore system switching. |

## Update or remove

**Check for Updates…** checks the latest stable GitHub release, including a version you previously skipped. **Check Automatically** is off by default. If enabled, it checks at most once every 24 hours. An available update adds a menu entry and a dot next to the menu bar icon. You can read the notes, skip that version, or hide its reminder for 24 hours. [Update privacy](PRIVACY.md#update-checks)

To update, quit LightTab, replace the copy in Applications and reopen it. If the system switcher still appears, check the toggle and permissions. After a signing change, quit LightTab, review its permissions in Privacy & Security, then reopen the installed copy and follow the setup prompt.

To uninstall, turn off start at login, quit LightTab and remove its grants in **Privacy & Security**. Move the app to the Trash. [Reset saved preferences](PRIVACY.md#permissions-and-storage)

## Build from source

Install Xcode or Command Line Tools with Swift 5.9 or later. From the project root, run the following in a native Apple silicon terminal.

```sh
./scripts/make_app.sh
```

This creates `dist/LightTab.app` with a local ad hoc signature in a fresh checkout. It leaves Applications alone. To create a DMG and checksum, run `./scripts/make_dmg.sh`. To build, replace the copy in Applications and launch it, run `./scripts/install.sh`. See [build and test instructions](CONTRIBUTING.md).

## Compatibility

LightTab takes a window snapshot when you invoke the switcher. Apps with no usable windows drop out of the list. The app uses system notifications for recent activity and checks shortcut interception every 30 seconds.

Exact Space and full-screen targeting relies on private macOS interfaces. If a lookup fails, LightTab can fall back to switching at the app level. During a Space transition, macOS may ignore a second rapid switch. Include your macOS version and display setup when reporting a problem.

## License

[MIT](LICENSE) © 2026 LightTab contributors.
