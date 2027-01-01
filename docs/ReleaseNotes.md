LightTab 1.9.1 focuses on responsiveness, slow-app resilience and a much smaller download.

• Visible regular apps on the current Space activate directly, reducing switch latency and avoiding unnecessary Dock lookups.
• Expanding regular windows with ↓ now runs on a bounded concurrent queue and cancels superseded queries between reads, so an unresponsive app no longer blocks switching to another app’s windows.
• Menu items, auxiliary windows and unused icon badges load on demand, while window scanning and history sorting do less work per switch.
• Release build, icon and DMG optimizations shrink the installer by about 85% (under 200 KB) while keeping all ten icon sizes up to 1024 × 1024.

To update, quit LightTab, drag LightTab.app from the disk image into Applications, replace the previous copy and reopen it.

Apple silicon · macOS 13 or later · Self-signed, without Apple notarization. See the README for first launch and permissions.

---

LightTab 1.9.1 重点优化了切换响应、慢应用防阻塞和安装包体积。

• 当前桌面的可见普通应用改为直接激活，减少不必要的程序坞查找并缩短切换延迟。
• 按 ↓ 展开普通窗口改为有上限的并发查询，并在读取间隙及时取消过期请求，避免单个卡顿应用阻塞其他应用的窗口展开。
• 菜单项、辅助窗口和未使用的角标改为按需创建，同时精简了窗口扫描和历史排序开销。
• 通过编译、图标和镜像压缩优化，安装包缩小约 85%（不到 200 KB），仍保留至 1024 × 1024 的全部 10 种图标尺寸。

更新时请先退出 LightTab，再把安装包里的 LightTab.app 拖入「应用程序」，替换旧版后重新打开。

适用于 Apple 芯片的 Mac 和 macOS 13 及以上版本。安装包采用自签名，未经 Apple 公证，首次打开和授权方法见中文使用说明。
