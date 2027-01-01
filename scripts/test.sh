#!/bin/bash
# 回归测试：用真实进程的假应用检查切换逻辑，不碰你正在用的应用。
#   ./scripts/test.sh            常规测试，会启动测试应用并短暂接管 ⌘Tab
#   ./scripts/test.sh --full     再加真实跳转、跨桌面跳转，以及已安装版本的端到端检查
#                                （等你停手几秒才跑，会短暂抢焦点、动一下鼠标、切换几次内建屏的桌面）
#   ./scripts/test.sh shots      把面板和权限窗口的各种状态截成图，肉眼检查样式
#   ./scripts/test.sh hang jump  只跑指定的组：switching actions size detection app memory hang jump spaces live shots
#   ./scripts/test.sh logic      纯逻辑测试，其余组需要终端有控制其他应用的权限
set -uo pipefail
cd "$(dirname "$0")/.."

OUT="$PWD/.build/regression"
TOGETHER="" # 互不影响，同时跑
ALONE=""    # 会拖慢别人或要抢焦点，挨个跑
[ $# -eq 0 ] && set -- switching actions size detection app memory hang
[ "$1" = "--full" ] && set -- switching actions size detection app memory hang jump spaces live
for group in "$@"; do
	case "$group" in
		logic | switching | actions | size | detection | app | memory) TOGETHER="$TOGETHER $group" ;;
		hang | jump | spaces | live | shots) ALONE="$ALONE $group" ;;
		*) sed -n '2,8s/^# \{0,1\}//p' "$0"; exit 64 ;;
	esac
done

cleanup() {
	pkill -9 -f "$OUT/apps/" 2>/dev/null
	local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
	find "$OUT/apps" -maxdepth 2 -name '*.app' -exec "$lsregister" -u {} \; 2>/dev/null
	rm -rf "$OUT/apps"
	defaults delete lighttab-tests 2>/dev/null
	rm -f "$HOME/Library/Preferences/lighttab-tests.plist"
}
if [[ $# -ne 1 || "$1" != logic ]]; then
	trap cleanup EXIT
fi
trap 'exit 130' INT TERM

echo "编译测试……"
mkdir -p "$OUT/logs"
cp -R Sources/LightTab/Localization/*.lproj "$OUT/" || exit 1
SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done < <(find Sources/LightTab -name '*.swift' ! -name main.swift)
TARGET="$(uname -m)-apple-macosx13.0" # 与 Package.swift 一致，否则控件的样式和正式版不同
swiftc -O -target "$TARGET" Tests/DummyApp/main.swift -o "$OUT/dummy" & dummy=$!
swiftc -Osize -whole-module-optimization -lto=llvm-full -swift-version 5 -target "$TARGET" -D TESTING \
    -Xfrontend -disable-reflection-metadata -Xfrontend -disable-reflection-names \
    "${SOURCES[@]}" Tests/*.swift -o "$OUT/lighttab-tests" & tests=$!
wait $dummy && wait $tests || { echo "❌ 编译失败"; exit 1; }

FAILED=""
SKIPPED=""
run() { "$OUT/lighttab-tests" "$1" >"$OUT/logs/$1.log" 2>&1; }
report() { # 组名 退出码
	echo "▸ $1"
	cat "$OUT/logs/$1.log"
	case "$2" in
		0) ;;
		77) SKIPPED="$SKIPPED $1" ;;
		*) FAILED="$FAILED $1"; [ "$2" -gt 128 ] && echo "  ✗ 测试进程崩溃（信号 $(($2 - 128))）" ;;
	esac
}

PIDS=()
for group in $TOGETHER; do run "$group" & PIDS+=($!); done
i=0
for group in $TOGETHER; do
	wait "${PIDS[$i]}"
	report "$group" $?
	i=$((i + 1))
done
for group in $ALONE; do
	run "$group"
	report "$group" $?
done

echo
[ -n "$SKIPPED" ] && echo "– 没有测：$SKIPPED"
if [ -n "$FAILED" ]; then echo "❌ 有失败：$FAILED"; exit 1; fi
PASSED=0
for group in $TOGETHER $ALONE; do
	PASSED=$((PASSED + $(grep -c '✓' "$OUT/logs/$group.log")))
done
if [ -n "$SKIPPED" ]; then
	echo "已通过 $PASSED 项，部分测试跳过"
else
	echo "✅ 全部通过（$PASSED 项）"
fi
