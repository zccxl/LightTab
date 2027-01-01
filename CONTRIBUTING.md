# Contributing to LightTab

Reports and pull requests are welcome in English or Chinese. Include the
LightTab version, macOS version, chip, number of displays and a short sequence
of steps. For a switching issue, specify the initial app, window states,
Spaces and expected target. Remove private titles and paths from attachments.

## Local builds

Use a native Apple silicon shell and Xcode or Command Line Tools with Swift
5.9 or newer. Run these commands from the project root. The app has no
third-party dependencies. The release scripts compile the single module
directly with `swiftc`. Release and regression builds both use `-Osize`,
whole-module optimization and full LLVM link-time optimization. SwiftPM
is used for the debug commands.

| Command | Output or effect |
| --- | --- |
| `swift build -c debug` | Development executable with diagnostic commands |
| `./scripts/make_app.sh` | Signed `dist/LightTab.app` |
| `./scripts/make_dmg.sh` | App, versioned DMG, `dist/SHA256SUMS.txt` and `dist/update.json` |
| `./scripts/install.sh` | Build, replace the copy in Applications and launch it |

Run `swift scripts/make_icon.swift` to regenerate the iconset and write
the optimized `Resources/AppIcon.icns`. It uses the system Swift toolchain,
`iconutil` and zlib, not an extra package. Small sizes keep the native
iconutil encoding. At 128 pixels and up it renders at 16 bits per channel,
smooths flat regions and encodes the gradient as a 256-color PNG with alpha.
Check all ten sizes before committing the generator and final ICNS together:

```sh
work=$(mktemp -d)
iconutil -c iconset Resources/AppIcon.icns -o "$work/decoded.iconset"
ls -l "$work/decoded.iconset"
```

A clean checkout uses ad hoc signing. To choose a signing identity you own,
set `LIGHTTAB_SIGN_IDENTITY` for the build, or use the local Git setting
`lighttab.signIdentity`. The environment variable takes precedence.
`LIGHTTAB_SIGN_IDENTITY=- ./scripts/make_dmg.sh` explicitly selects ad hoc
signing. Keep private keys outside the repository. A signature change can
require granting permissions again.

The installer stages and verifies a signed copy on the destination volume
before asking the previous instance to quit. It uses an atomic swap on
upgrade. If opening fails or the new process exits during the initial check,
it attempts to restore the previous bundle and reopen it if it was running.
If another copy is running elsewhere, quit it first.

## Tests

| Command | Requirements and effects |
| --- | --- |
| `./scripts/test.sh logic` | Window filtering, regular window expansion and cancellation, Space indicators, Split View, VoiceOver message timing, switch timing, cache behavior, localized resources and offline updates. Runs without a desktop or Accessibility. |
| `./scripts/test.sh` | Interactive Mac and a terminal allowed to control other apps. Launches test apps, briefly installs an event tap and exercises the panel. |
| `./scripts/test.sh --full` | Also changes focus and Spaces, sends shortcuts and moves the pointer. Run while idle with the intended build installed and running. |
| `./scripts/test.sh shots` | Also needs Screen Recording. Writes sample screenshots under `.build/regression/shots/`. |

The default suite runs the snapshot checks within the detection group. For a
specific group, use e.g. `./scripts/test.sh detection`. Check the summary for
skipped groups. An unavailable permission or display can skip an interactive
test. Review any logs and images before sharing them.

CI runs the debug build, snapshot checks, installer type checking and an ad
hoc release build on macOS. Test actual switching on an interactive Mac. A
change to window detection should cover ordinary and full-screen windows
from the same app, a hidden or minimized app, and a missing Space snapshot.

## Where to look

- [HotkeyTap](Sources/LightTab/HotkeyTap.swift) forwards key and modifier
  events to [SwitcherController](Sources/LightTab/SwitcherController.swift).
  Keep cross-process work off the keyboard callback. A quick release can
  commit a pending selection before the window snapshot arrives.
- [AppEnumerator](Sources/LightTab/AppEnumerator.swift) groups normal windows
  by process and assigns each full-screen window its own recent-use entry.
  Each scan reads fresh window and Space data. A bounded cache reuses up to
  32 running app references, checking process identity and termination on lookup.
  [SpaceProbe](Sources/LightTab/SpaceProbe.swift) uses dynamically resolved
  macOS symbols. [StowedWindows](Sources/LightTab/StowedWindows.swift) checks
  ambiguous windows through Accessibility. Cold and expired queries share a
  40 ms deadline. Valid cached answers return immediately and refresh in the
  background. The Down-arrow expansion runs separately. A newer selection
  cancels the previous request between reads and before delivery. Up to four
  reads may be in flight; when all slots are busy only the latest request
  waits. The UI still gives up after 500 ms.
- [DockActivator](Sources/LightTab/DockActivator.swift) activates visible
  ordinary apps directly and resolves Dock items by bundle path for restoration
  and Space changes. [WindowAccess](Sources/LightTab/WindowAccess.swift) resolves
  specific targets across Spaces. Check the app-level fallback after macOS
  upgrades.

### Diagnostics

Run `swift run -c debug LightTab --list` to inspect the switch targets.
The debug executable also accepts `--axdiag`, `--jump`, `--show` and
`--stress`. These commands can reveal window details or affect focus. Read
[Privacy](PRIVACY.md#development-and-feedback) before sharing results.

## Before a release

1. Update the version and build number in `scripts/make_app.sh` and the
   version fallback for unbundled builds in `UpdateController.swift`.
   Update the installation notes, [privacy notice](PRIVACY.md),
   [release notes](docs/ReleaseNotes.md) and [changelog](CHANGELOG.md).
   Separate the English and Chinese release notes with a line containing `---`.
2. Test a fresh checkout with `./scripts/test.sh logic` and
   `LIGHTTAB_SIGN_IDENTITY=- ./scripts/make_dmg.sh`. Run the interactive
   suite on a Mac with the intended release build.
3. Build the release with the intended local identity. In `dist/`, run
   `shasum -a 256 -c SHA256SUMS.txt`. Verify the app inside the image with
   `codesign --verify --strict` and check its version and signing identity.
4. On a Mac with default security settings, download the image through a
   browser. Check first launch, permission setup, switching and upgrading
   from the previous build. Record any prompts or reauthorization.
5. Use `docs/ReleaseNotes.md` for the release body. Attach the DMG, its
   matching checksum and `dist/update.json` together. Verify the tag and
   both languages in the attachment before marking the release Latest.
   Keep build outputs out of Git.

## 中文开发说明

欢迎用中文提交问题和改动。请说明系统、版本、显示器、窗口状态和复现步骤，
提交截图或日志前请隐去私密信息。编译方法见[中文首页](README.zh-CN.md)。

先跑 `./scripts/test.sh logic` 检查窗口筛选、展开与取消、全屏排序、分屏和跨屏方位、旁白播报时机、快切时序、缓存、语言资源和更新逻辑。常规测试
`./scripts/test.sh` 需要终端有控制其他应用的权限，会启动测试应用并短时接管快捷键。
`--full` 会切换桌面、发送按键、移动鼠标并测试正在运行的版本，请在空闲时运行。
`shots` 还需要屏幕录制权限。检查输出中是否有跳过的组。
提交改动时请注明跑过的测试和环境。
