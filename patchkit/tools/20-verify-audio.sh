#!/bin/sh
# 20-verify-audio.sh — 重启后验证：声卡注册、PCM 设备、HDMI sink 能力、实播自检。
# 用法： ./20-verify-audio.sh            # 只做静态检查
#        ./20-verify-audio.sh --tone     # 额外播 2 秒 440Hz 测试音（需在机器本地执行）
set -u
TONE=0
[ "${1:-}" = "--tone" ] && TONE=1

pass() { printf '\033[1;32m✓ %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31m✗ %s\033[0m\n' "$*"; RC=1; }
RC=0

echo "--- 1) /proc/asound/cards ---"
cat /proc/asound/cards
if grep -qi onecloud /proc/asound/cards; then pass "card 0 [OneCloud] 已注册"; else fail "没有 OneCloud 声卡（DT model 未生效？）"; fi

echo
echo "--- 2) aplay -l ---"
aplay -l 2>&1 | sed 's/^/    /'
if aplay -l 2>/dev/null | grep -q '^card 0'; then pass "有可播放的 PCM 设备"; else fail "无 PCM 播放设备"; fi

echo
echo "--- 3) dmesg 里的声卡相关行 ---"
dmesg 2>/dev/null | grep -iE 'gx-sound-card|meson-card|snd_soc|asoc' | tail -15 | sed 's/^/    /'
if dmesg 2>/dev/null | grep -q 'gx-sound-card.*probe with driver.*failed'; then
  fail "gx-sound-card 仍然 probe 失败"
  M=$(fdtget /boot/dtb/meson8b-onecloud.dtb /sound model 2>/dev/null || true)
  if [ -n "$M" ]; then
    echo "        ⚠ DTB 里已经有 model=\"$M\"，但本次启动仍报 -22 → 说明改完还没重启，"
    echo "          重启后即可生效： sudo reboot && ./20-verify-audio.sh"
  else
    echo "        → DTB 缺 model，跑 10-fix-dt-model.sh 修好再重启"
  fi
fi

echo
echo "--- 4) HDMI sink 音频能力 (ELD) ---"
FOUND=0
for e in /proc/asound/card0/eld#*; do
  [ -r "$e" ] || continue
  FOUND=1
  v=$(grep -m1 eld_valid "$e" | awk '{print $3}')
  sads=$(grep -c 'sad[0-9]_len.*[1-9]' "$e" 2>/dev/null)
  mp=$(grep -m1 monitor_present "$e" | awk '{print $3}')
  echo "    $e  monitor_present=$mp eld_valid=$v 有效SAD块=$sads"
  if [ "$v" = "1" ] && [ "$sads" -gt 0 ]; then
    pass "sink 报告了音频能力，链路可以出声"
  else
    fail "sink 没有报告音频能力 → 这台显示器/电视的 HDMI 口不支持音频输入"
    echo "        解决：换电视 / 加 HDMI 音频分离器 / 插 USB 声卡，改 DT 无用"
  fi
done
[ "$FOUND" = 1 ] || echo "    （没有 eld 文件，可能完全没接显示设备）"

echo
echo "--- 5) 时钟 / 时间 ---"
date '+    %F %T %Z'
echo

if [ "$TONE" = 1 ]; then
  echo "--- 6) 播放 2 秒 440Hz 测试音 ---"
  TMP=$(mktemp -d)
  python3 - "$TMP/tone.wav" <<'EOF'
import sys, wave, math, struct
p=sys.argv[1]; r=48000; d=2.0
w=wave.open(p,'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(r)
buf=bytearray()
for i in range(int(r*d)):
    v=int(12000*math.sin(2*math.pi*440*i/r))
    buf+=struct.pack('<hh',v,v)
w.writeframes(bytes(buf)); w.close()
EOF
  timeout 15 aplay -q "$TMP/tone.wav"; echo "    aplay 返回码: $?"
  rm -rf "$TMP"
  echo "    （underrun!!! 刷屏是本机型已知误报，不影响出声）"
fi

echo
[ "$RC" = 0 ] && echo "验证通过 ✅" || echo "存在问题 ❌（见上面 ✗ 行）"
exit "$RC"
