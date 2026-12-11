#!/bin/sh
# 00-selftest.sh — 只读自检，不改系统。用来判断这台机器处于什么状态。
# 适用：Xunlei OneCloud (Amlogic S805, meson8b) + Armbian 6.12.x 内核
set -u

ok()   { printf '  [ OK ] %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; }
bad()  { printf '  [FAIL] %s\n' "$*"; }

echo "=== 1. 机器与内核 ==="
. /etc/os-release 2>/dev/null || true
echo "  发行版: ${PRETTY_NAME:-unknown}"
echo "  内核  : $(uname -r)  架构: $(uname -m)"
[ "$(uname -m)" = "armv7l" ] && ok "armv7l (预期)" || warn "架构不是 armv7l，可能不是 S805 机型"

echo
echo "=== 2. 声卡是否注册 ==="
if grep -qi onecloud /proc/asound/cards 2>/dev/null; then
  ok "card 0 已注册: $(grep -i onecloud /proc/asound/cards | tr -s ' ')"
else
  bad "没有 gx-sound-card 声卡"
  echo "       → 典型原因: DT /sound 缺 model 属性，跑 10-fix-dt-model.sh"
  echo "       → 证据: dmesg | grep gx-sound-card"
  dmesg 2>/dev/null | grep -i -m3 'gx-sound-card\|sound' | sed 's/^/       /'
fi

echo
echo "=== 3. PCM 设备 ==="
if aplay -l 2>/dev/null | grep -q '^card 0'; then
  aplay -l 2>/dev/null | grep -A1 '^card 0' | sed 's/^/  /'
  ok "aplay 能看到播放设备"
else
  bad "aplay -l 没有 card 0 设备"
fi

echo
echo "=== 4. 播放链路 state（有播放时才准） ==="
S=/proc/asound/card0/pcm0p/sub0/status
if [ -r "$S" ]; then
  grep -E '^(state|hw_ptr|appl_ptr)' "$S" | sed 's/^/  /'
  echo "  注: 本机型 hw_ptr 增速看起来只有 ~330 帧/秒（应 48000），是驱动状态上报的假象，实际出声正常。"
else
  warn "读不到 $S"
fi

echo
echo "=== 5. 必备工具 ==="
for t in fdtput fdtget dtc mpg123 aplay aplaymidi; do
  if command -v "$t" >/dev/null 2>&1; then ok "$t: $(command -v $t)"; else warn "$t: 未安装$( [ $t = mpg123 ] && echo '（apt install mpg123）' )"; fi
done

echo
echo "=== 6. DTB 位置与 model 属性 ==="
DTB=""
for c in /boot/dtb/meson8b-onecloud.dtb /boot/dtb-$(uname -r)/meson8b-onecloud.dtb; do
  [ -f "$c" ] && { DTB="$c"; break; }
done
if [ -n "$DTB" ]; then
  ok "启动用的 DTB: $DTB"
  if command -v fdtget >/dev/null 2>&1; then
    M=$(fdtget "$DTB" /sound model 2>/dev/null || true)
    if [ -n "$M" ]; then ok "/sound model = \"$M\""; else bad "/sound 里没有 model 属性 → 声卡必定 probe -22"; fi
  fi
else
  warn "找不到 meson8b-onecloud.dtb"
fi

echo
echo "=== 7. HDMI sink 是否支持音频（决定最终能不能出声） ==="
for e in /proc/asound/card0/eld#*; do
  [ -r "$e" ] || continue
  echo "  $e:"
  grep -E 'monitor_present|eld_valid|sad[0-9]_|connection_type' "$e" 2>/dev/null | sed 's/^/    /'
done
echo "  判据: eld_valid=0 或所有 sad*_len=0 → 显示器/电视不报音频能力，HDMI 音频不可能有声。"

echo
echo "=== 8. 系统时间 ==="
echo "  $(date '+%F %T %Z')   时区: $(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null)"
echo
echo "自检结束。"
