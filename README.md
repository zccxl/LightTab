# LightTab

[Download for Mac](https://github.com/zccxl/LightTab/releases/latest) · [简体中文](README.zh-CN.md) · [Privacy](PRIVACY.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md)

Use **⌘Tab** to switch between apps and individual full-screen windows on macOS. LightTab groups an app’s regular windows into one entry and gives each full-screen window its own.

![LightTab moving the selection between Chrome’s first and second full-screen windows and its regular windows](docs/images/switching.gif)

In this example, Chrome has one group of regular windows and two full-screen windows. The arrows mark full screen. An orange dot means the target is out of view, including windows on another Space, minimized windows and hidden apps.

**Apple silicon · macOS 13 or later · Swift and AppKit**

The interface is currently in Simplified Chinese. The English instructions below include the menu labels.

## Install

1. Open the [latest release](https://github.com/zccxl/LightTab/releases/latest). Under **Assets**, download the `.dmg` and `SHA256SUMS.txt`. In Terminal, run `shasum -a 256 -c SHA256SUMS.txt` in the folder containing both files. Check that the DMG filename matches and the result is `OK`.
2. Open the DMG, drag **LightTab** into **Applications**, then launch it from there.
3. This build is self-signed and has no Apple notarization. If macOS cannot verify the developer and you trust the download, try opening the app once, then choose **System Settings → Privacy & Security → Open Anyway** for LightTab. Confirm the prompt. If macOS reports malware or damage, stop and check the download. [Apple’s guide](https://support.apple.com/en-us/102445)
4. Enable **Accessibility** for LightTab in **Privacy & Security**. It uses this access to handle ⌘Tab and raise windows. Enable **Input Monitoring** only if the setup window requests it. [How LightTab handles input](PRIVACY.md)

## Switch windows

| Action | Result |
| --- | --- |
| Tap ⌘Tab | Jump to the previous target without showing the panel. |
| Hold ⌘ and press Tab | Show the switcher on the display under the pointer. Press Tab again to advance. |
| ⇧Tab or ← / → while holding ⌘ | Move backward or step in either direction. |
| Release ⌘ or press Return | Switch to the selection and restore a minimized or hidden target. |
| Hover or click | Select a target or switch immediately. |
| Esc | Cancel. |
| ⌘Q or ⌘H with the panel visible | Quit or hide the **entire app**, including its full-screen windows. Finder is protected from quitting. |

Click the menu bar icon or **open LightTab again** to bring up its menu next to the pointer. This also works when macOS hides the icon.

| Menu label | What it does |
| --- | --- |
| 面板大小 | Drag to preview 60%–180%. The slider snaps to the default near 100%. The panel fits on one row and remembers your setting. |
| 替换系统 ⌘Tab 切换器 | Toggle interception. A dash means the switch is on but interception is unavailable. |
| 登录时自动启动 | Start at login. |
| 权限设置… | Review permissions. |
| 内存占用 | Check current memory use. |
| 退出 LightTab | Quit and restore system switching. |

## Update or remove

To update, quit LightTab, replace the copy in Applications and reopen it. If the system switcher still appears, check the toggle and permissions. After a signing change, quit LightTab and re-enable its Accessibility entry. If necessary, remove the old entry and add the installed copy again.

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
