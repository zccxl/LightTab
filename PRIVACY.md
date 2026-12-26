# Privacy in LightTab

[简体中文](#简体中文)

LightTab 1.6.2 runs on your Mac. The app makes no network requests and sends
no analytics, crash reports or usage data to the project. macOS handles its
own security checks and diagnostic settings.

## During a switch

- **Keyboard.** A system event tap receives key-down, key-up and modifier
  events while interception is enabled. LightTab checks key codes, modifiers
  and repeat flags. It passes unrelated shortcuts through when idle. While
  switching, it consumes selection keys and suppresses other keystrokes so
  they do not reach the previous app. It keeps the key codes needed to pair
  intercepted presses and releases in memory. It never builds a transcript
  of typed text or saves keystrokes to disk.
- **Windows.** LightTab reads app names, icons, identifiers and paths, plus
  window numbers, dimensions, visibility, Space membership and minimized
  state. It uses these to filter background helpers and raise the chosen
  window. The switcher uses app names and full-screen labels. It does not
  capture screen pixels or collect document or browser tab titles.
- **Pointer.** The pointer position determines the display and the hovered
  item. During a switch, clicking outside the panel cancels it.

## Permissions and storage

**Accessibility** lets LightTab intercept ⌘Tab, interact with Dock items
and bring windows forward. If the shortcut is still unavailable, the setup
window may request **Input Monitoring**. These macOS permissions are broad.
The app works without Full Disk Access or Screen Recording.

Recent switch targets and window query results stay in process memory.
LightTab saves two preferences, `LightTab.interceptEnabled` and
`LightTab.panelScale`, under `com.zxl.LightTab`. macOS manages the optional
login item and permission grants. On launch, LightTab removes obsolete
window identifiers and a legacy trace file left by early builds.

To stop interception, turn off **替换系统 ⌘Tab 切换器** in the LightTab menu.
To remove the app, turn off **登录时自动启动**, quit LightTab, remove its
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

LightTab 1.6.2 在本机运行。应用没有网络请求，也不会向项目发送统计、
崩溃报告或使用记录。macOS 自行管理系统安全检查和诊断设置。

- **键盘**　启用接管时，LightTab 会收到全局按键按下、松开和修饰键变化事件，
  检查键码、修饰键和重复标记。平时放行无关按键。切换期间会处理选择操作，
  并拦住其他按键以免误输入到原应用。用于匹配按下和松开的键码只暂存在内存中。
  应用不会拼接输入的文字或把按键写入文件。
- **窗口**　读取应用名称、图标、标识、路径，以及窗口编号、尺寸、可见性、
  所在桌面和最小化状态，用于筛选并定位目标。面板显示应用名和全屏标记，
  不截取屏幕画面，也不收集文档或浏览器标签页标题。
- **鼠标**　指针位置决定面板出现在哪块屏幕、选中哪个图标。切换期间点到
  面板外会取消切换。
- **权限**　「辅助功能」用于接管 ⌘Tab、操作程序坞图标和置前窗口。
  如果仍无法接管，引导窗口会提示开启「输入监控」。这两项权限覆盖面较广。
  日常使用无需「完全磁盘访问权限」和「屏幕录制」。
- **本地数据**　切换顺序和窗口查询缓存保存在进程内存中。替换开关和面板大小
  保存在 `com.zxl.LightTab` 的偏好设置里。登录项和授权由系统管理。启动时会清理
  早期版本留下的窗口标记和旧日志。
- **停用与移除**　在菜单中关闭「替换系统 ⌘Tab 切换器」即可停用。卸载时先
  取消「登录时自动启动」，退出 LightTab，到「系统设置 → 隐私与安全性」撤销权限，
  再把应用移到废纸篓。退出后可选用 `defaults delete com.zxl.LightTab` 清除偏好。
- **开发和反馈**　调试版的 `--axdiag` 可以输出窗口标题，`--jump` 会在用户临时目录
  写入 `lighttab_jump.txt`，调试日志进入 macOS 统一日志。正式版编译时排除了这些
  诊断代码。单独运行截图测试时需要屏幕录制权限。分享日志和截图前请检查隐私信息。
