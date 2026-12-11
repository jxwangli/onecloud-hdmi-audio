#!/usr/bin/env bash
# =============================================================================
# 玩客云 Armbian HDMI 音频补丁包 - 验证脚本
# -----------------------------------------------------------------------------
# 用法:
#   模式 A (编译机上, 检查源码配置/内核模块):  ./verify.sh /path/to/armbian/build
#   模式 B (实机上, 检查声卡是否识别):          ./verify.sh --device
#
# 说明: 补丁包本身不保证一定能出声 (接收端/线材/电视兼容性影响)。
#       本脚本验证的是"驱动层是否打通": 配置正确 + 模块编入 + 系统识别声卡。
# =============================================================================
set -uo pipefail

if [ -t 1 ]; then
  RED=$'\033[0;31m'; GRN=$'\033[0;32m'; YEL=$'\033[0;33m'; BOLD=$'\033[1m'; NC=$'\033[0m'
else
  RED=''; GRN=''; YEL=''; BOLD=''; NC=''
fi
ok()   { printf '%s[OK]%s %s\n' "$GRN" "$NC" "$*"; }
bad()  { printf '%s[FAIL]%s %s\n' "$RED" "$NC" "$*"; }
info() { printf '%s[*]%s %s\n' "$YEL" "$NC" "$*"; }
section() { printf '\n%s=== %s ===%s\n' "$BOLD" "$*" "$NC"; }

NEED_CFG='CONFIG_(SND_MESON_AIU|SND_SOC_HDMI_CODEC|SND_PCM_IEC958|SND_MESON_CODEC_GLUE|SND_MESON_CARD_UTILS|SND_MESON_GX_SOUND_CARD|DRM_DW_HDMI_I2S_AUDIO)'

# ---------------- 模式 B: 实机验证 ----------------
if [ "${1:-}" = "--device" ]; then
  section "实机声卡验证"
  if ! command -v aplay >/dev/null 2>&1; then
    bad "未找到 aplay, 请先 apt install alsa-utils"
    exit 1
  fi
  echo "--- aplay -l 输出 ---"
  APLAY="$(aplay -l 2>&1)"
  echo "$APLAY"
  echo
  if echo "$APLAY" | grep -qiE 'meson|gx-sound|card 0'; then
    ok "检测到声卡 (驱动层已打通)"
    info "出声测试: speaker-test -t sine -f 440 -c 2"
    info "指定设备: aplay -D hw:0,0 test.wav"
  else
    bad "未检测到声卡"
    echo "排查顺序:"
    echo "  1) 确认刷的是本补丁包编译的固件 (官方固件无声卡)"
    echo "  2) dmesg | grep -iE 'aiu|hdmi|sound|card' 看驱动报错"
    echo "  3) lsmod | grep -E 'meson_aiu|hdmi_codec|gx_sound' 看模块是否加载"
    exit 1
  fi
  exit 0
fi

# ---------------- 模式 A: 编译机验证 ----------------
BUILD_DIR="${1:-}"
[ -d "$BUILD_DIR" ] || { echo "用法: $0 /path/to/armbian/build  或  $0 --device" >&2; exit 1; }
BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"

RC=0
section "A. 内核配置检查"
mapfile -t CFGS < <(find "$BUILD_DIR/config/kernel" -maxdepth 1 -type f -name 'linux-meson-*.config' 2>/dev/null)
CFG="${CFGS[0]:-}"
if [ -z "$CFG" ]; then
  bad "未找到 linux-meson-*.config"
  RC=1
else
  for key in SND_MESON_AIU SND_SOC_HDMI_CODEC SND_PCM_IEC958 SND_MESON_CODEC_GLUE SND_MESON_CARD_UTILS SND_MESON_GX_SOUND_CARD DRM_DW_HDMI_I2S_AUDIO; do
    if grep -q "^CONFIG_${key}=" "$CFG"; then
      ok "CONFIG_${key} = $(grep "^CONFIG_${key}=" "$CFG" | head -1 | cut -d= -f2)"
    else
      bad "CONFIG_${key} 未启用"
      RC=1
    fi
  done
fi

section "B. 内核源码补丁检查"
KDIRS=($(find "$BUILD_DIR/patch/kernel" -maxdepth 2 -type d -name 'meson-*' 2>/dev/null | grep -E '/meson-[0-9]+\.[0-9]+$' | sort -V))
KDIR="${KDIRS[-1]:-}"
if [ -n "$KDIR" ]; then
  KVER="$(basename "$KDIR" | sed 's/^meson-//')"
  MAJ="${KVER%%.*}"; MIN="${KVER#*.}"; MIN="${MIN%%.*}"
  info "内核 ${MAJ}.${MIN} @ ${KDIR#$BUILD_DIR/}"

  # DTS model 补丁: 所有内核版本必需 (缺它则声卡 probe -22)
  if find "$KDIR" -maxdepth 1 -name '*dts-model.patch' 2>/dev/null | grep -q .; then
    ok "DTS model 补丁已就位 (声卡注册的关键)"
  else
    bad "DTS model 补丁缺失 → 声卡会 probe -22 无法注册"; RC=1
  fi

  if [ "$MAJ" -gt 6 ] || { [ "$MAJ" -eq 6 ] && [ "$MIN" -ge 14 ]; }; then
    ok "内核 >= 6.14, 无需回移补丁 (主线已内置)"
  else
    P="$(find "$KDIR" -maxdepth 1 \( -name '*soc-dai-prepare.patch' -o -name '*dapm-prepare.patch' \) 2>/dev/null | wc -l)"
    if [ "$P" -ge 2 ]; then ok "两个回移补丁已就位"; else bad "回移补丁缺失 (找到 $P/2)"; RC=1; fi
  fi
fi

section "C. 编译产物检查 (若已编译)"
IMG=$(find "$BUILD_DIR/output/images" -maxdepth 1 -name '*.img' 2>/dev/null | head -1)
if [ -n "$IMG" ]; then
  ok "镜像存在: $(basename "$IMG") ($(du -h "$IMG" | cut -f1))"
  info "模块是否编入需在实机用 lsmod 确认, 或查 build.log:"
  LOG=$(find "$BUILD_DIR" -maxdepth 2 -name '*.log' 2>/dev/null | head -1)
  [ -n "$LOG" ] && info "  grep -E 'snd-soc-meson-aiu|snd-soc-hdmi-codec|gx-sound-card' $LOG"
else
  info "尚未编译镜像 (output/images 为空), 跳过"
fi

section "结论"
if [ "$RC" -eq 0 ]; then
  ok "编译前检查全部通过 — 可以开始编译"
  info "编译并刷机后, 在本机运行: $0 --device"
else
  bad "检查未通过, 请先运行 apply-patchkit.sh"
fi
exit "$RC"
