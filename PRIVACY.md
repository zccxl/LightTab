# Privacy in LightTab

[简体中文](#简体中文)

LightTab 1.9.1 switches windows locally. Network access is limited to update
checks you request or enable. LightTab sends no analytics, crash reports or
usage data to the project. macOS manages its own security checks and diagnostics.

## Update checks

**Check for Updates…** requests the latest stable release from GitHub over
HTTPS. **Check Automatically** is off by default. When enabled, it checks
at most once every 24 hours. If the API is unavailable, LightTab can read
the release’s `update.json` attachment or the destination of the latest
release link. GitHub and its delivery servers receive connection data
such as your IP address and a LightTab user agent. The request contains
no keystrokes, window or app lists, device identifiers or account credentials.
The update session uses no saved cookies. Opening a release in your browser
uses your browser’s settings. Downloads and installation are manual.

## During a switch

- **Keyboard.** A system event tap receives key-down, key-up and modifier
  events while interception is enabled. LightTab checks key codes, modifiers
  and repeat flags. It passes unrelated shortcuts through when idle. While
  switching, it consumes selection keys and suppresses other keystrokes so
  they do not reach the previous app. It keeps the key codes needed to pair
  intercepted presses and releases in memory. It never builds a transcript
  of typed text or saves keystrokes to disk.
- **Windows.** LightTab reads app names, icons, identifiers and paths, plus
  window numbers, dimensions, visibility, Space membership, focus and
  minimized state. It uses these to filter background helpers and raise the chosen
  window. Display identifiers and Space order are processed in memory to
  show relative positions. They stay on your Mac. Pressing ↓ requests
  the selected app’s regular windows. The panel uses temporary numbers,
  dimensions and window state to distinguish them. During a Space change
  LightTab checks time since input before attempting to restore focus.
  When VoiceOver is on,
  LightTab sends the selected app name, available location or state and list
  position to macOS for speech. LightTab does not capture screen pixels
  or collect document or browser tab titles.
- **Pointer.** The pointer position determines the display and the hovered
  item. During a switch, clicking outside the panel cancels it.

## Permissions and storage

LightTab uses macOS accessibility APIs to intercept ⌘Tab, interact with Dock
items and bring windows forward. On macOS 27.3 and later, LightTab checks
**System & App Protection Override** for all apps before enabling global
switching. Choosing specific apps limits which apps LightTab can control.
The setup window keeps a single in-memory flag indicating whether the
current event tap received ⌘Tab. If interception is unavailable, the setup
window may request **Input Monitoring**. These macOS permissions are broad.
The app works without Full Disk Access or Screen Recording.

Recent switch targets, window query results and bounded caches of running app
references and recently matched Dock items stay in process memory.
LightTab saves switcher settings, panel size, language and update preferences
under `com.zxl.LightTab`. These can include the last check attempt, a skipped
version, a reminder date and available release notes. macOS manages the optional
login item and permission grants. On launch, LightTab removes obsolete
window identifiers and a legacy trace file left by early builds.

To stop interception, turn off **Replace the System ⌘Tab Switcher** in the LightTab menu.
To remove the app, turn off **Open at Login**, quit LightTab, remove its
grants in **System Settings → Privacy & Security**, and move the app to
the Trash. After quitting, `defaults delete com.zxl.LightTab` optionally
resets the saved preferences.

## Development and feedback

Debug builds have opt-in diagnostic commands. In particular, `--axdiag`
prints window titles and `--jump` writes local diagnostics to
`lighttab_jump.txt` in the user's temporary directory. Debug logging goes
to the macOS unified log. These diagnostics are compiled out of release
builds. The separate screenshot test uses Screen Recording. Review any
output before sharing a bug report.

## 简体中文

LightTab 1.9.1 在本机处理窗口切换。只有你主动检查更新或开启自动检查时才联网。
应用不会向项目发送统计、崩溃报告或使用记录。macOS 自行管理系统安全检查和诊断设置。

- **检查更新**　通过 HTTPS 向 GitHub 查询最新正式版。自动检查默认关闭，开启后每
  24 小时最多检查一次。接口不可用时，可能读取发布附件 `update.json` 或最新发布页的
  跳转地址。GitHub 及其分发服务器会收到 IP 地址、LightTab 客户端名称等连接信息。
  请求不携带按键、窗口和应用列表、设备标识、账户凭据或已保存的 Cookie。
  前往发布页时使用浏览器自身的设置，由你手动下载安装。

- **键盘**　启用接管时，LightTab 会收到全局按键按下、松开和修饰键变化事件，
  检查键码、修饰键和重复标记。平时放行无关按键。切换期间会处理选择操作，
  并拦住其他按键以免误输入到原应用。用于匹配按下和松开的键码只暂存在内存中。
  应用不会拼接输入的文字或把按键写入文件。
- **窗口**　读取应用名称、图标、标识、路径，以及窗口编号、尺寸、可见性、
  所在桌面、焦点和最小化状态，用于筛选并定位目标。显示器标识和空间顺序仅在
  本机内存中用于计算相对方位。按 ↓ 时查询选中应用的普通窗口，用本次的临时
  编号、尺寸和状态区分窗口。跨空间后尝试恢复焦点之前会检查距上次输入的时间。
  开启旁白时，LightTab 会将选中项的应用名、
  已知方位或状态及序号交给 macOS 播报。应用不截取屏幕画面，也不收集文档或
  浏览器标签页标题。
- **鼠标**　指针位置决定面板出现在哪块屏幕、选中哪个图标。切换期间点到
  面板外会取消切换。
- **权限**　LightTab 使用辅助功能接口接管 ⌘Tab、操作程序坞图标和置前窗口。
  macOS 27.3 及以上通过「系统与App保护覆盖」授权。「选取App」只允许控制指定应用，
  LightTab 确认取得所有应用的权限后才会开启全局切换。验证快捷键时，内存中只记录
  本次开启拦截后是否收到过 ⌘Tab。
  如果仍无法接管，引导窗口会提示开启「输入监控」。这两项权限覆盖面较广。
  日常使用无需「完全磁盘访问权限」和「屏幕录制」。
- **本地数据**　切换顺序、窗口查询结果，以及带上限的运行中应用和最近匹配的程序坞图标引用仅保存在进程内存中。
  替换开关、面板大小、语言、自动检查开关、上次检查时间、跳过的版本、提醒日期和
  可用新版说明保存在 `com.zxl.LightTab` 的偏好设置里。登录项和授权由系统管理。
  启动时会清理早期版本留下的窗口标记和旧日志。
- **停用与移除**　在菜单中关闭「替换系统 ⌘Tab 切换器」即可停用。卸载时先
  取消「登录时自动启动」，退出 LightTab，到「系统设置 → 隐私与安全性」撤销权限，
  再把应用移到废纸篓。退出后可选用 `defaults delete com.zxl.LightTab` 清除偏好。
- **开发和反馈**　调试版的 `--axdiag` 可以输出窗口标题，`--jump` 会在用户临时目录
  写入 `lighttab_jump.txt`，调试日志进入 macOS 统一日志。正式版编译时排除了这些
  诊断代码。单独运行截图测试时需要屏幕录制权限。分享日志和截图前请检查隐私信息。
