#!/usr/bin/env bash
# =============================================================================
# 玩客云 (Onecloud / S805 / Meson8b) Armbian HDMI 音频补丁包 - 智能应用脚本
# -----------------------------------------------------------------------------
# 用法:
#   ./apply-patchkit.sh /path/to/armbian/build
#
# 功能:
#   1. 自动发现 armbian/build 源码树中当前使用的 meson 内核补丁目录
#   2. 按内核版本自动决定策略:
#      - 内核 < 6.14 : 应用两个 ASoC 回移补丁 (主线尚未内置修复)
#      - 内核 >= 6.14: 跳过回移补丁 (主线已内置, 打了反而冲突)
#   3. 幂等注入内核配置 (AIU / HDMI codec / I2S audio), 重复运行不会重复添加
#   4. 全程打印清晰摘要, 失败时返回非零退出码
#
# 设计目标: 主线 armbian/build 更新 (内核版本升级) 后, 无需手工判断, 直接重跑本脚本即可。
# =============================================================================
set -euo pipefail

KIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${1:-}"

# ---- 颜色 ------------------------------------------------------------------
if [ -t 1 ]; then
  RED=$'\033[0;31m'; GRN=$'\033[0;32m'; YEL=$'\033[0;33m'
  BLU=$'\033[0;34m'; BOLD=$'\033[1m'; NC=$'\033[0m'
else
  RED=''; GRN=''; YEL=''; BLU=''; BOLD=''; NC=''
fi

info()  { printf '%s[*]%s %s\n' "$BLU" "$NC" "$*"; }
ok()    { printf '%s[OK]%s %s\n' "$GRN" "$NC" "$*"; }
warn()  { printf '%s[!]%s %s\n' "$YEL" "$NC" "$*"; }
fail()  { printf '%s[ERROR]%s %s\n' "$RED" "$NC" "$*" >&2; exit 1; }
head1() { printf '\n%s=== %s ===%s\n' "$BOLD" "$*" "$NC"; }

# ---- 参数校验 --------------------------------------------------------------
if [ -z "$BUILD_DIR" ]; then
  fail "请传入 armbian/build 源码目录。用法: $0 /path/to/armbian/build"
fi
[ -d "$BUILD_DIR" ] || fail "目录不存在: $BUILD_DIR"
[ -d "$BUILD_DIR/config/kernel" ] || fail "不像 armbian/build 源码树 (缺少 config/kernel/): $BUILD_DIR"
[ -d "$BUILD_DIR/patch/kernel" ] || fail "不像 armbian/build 源码树 (缺少 patch/kernel/): $BUILD_DIR"

BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"

# ---- 1. 发现当前 meson 内核补丁目录与版本 ---------------------------------
head1 "1/3 侦测内核版本"

# 只匹配纯数字版本目录 (meson-6.12 / meson-6.13), 排除 meson-s4t7-7.3 等无关目录
mapfile -t KDIRS < <(find "$BUILD_DIR/patch/kernel" -maxdepth 2 -type d -name 'meson-*' 2>/dev/null | grep -E '/meson-[0-9]+\.[0-9]+$' | sort -V)
[ "${#KDIRS[@]}" -gt 0 ] || fail "未找到数字版本的 meson-<版本> 内核补丁目录, 请确认该源码树支持 meson8b/玩客云。"

# 取版本号最高的目录 (通常是 current 分支所用内核)
KDIR="${KDIRS[-1]}"
KDIR_BASENAME="$(basename "$KDIR")"
KVER="${KDIR_BASENAME#meson-}"
# KVER 形如 6.12 / 6.12.28 / 6.13; 只取主次版本用于比较
KVER_MAJ="${KVER%%.*}"
KVER_MIN="${KVER#*.}"; KVER_MIN="${KVER_MIN%%.*}"
[ -n "$KVER_MAJ" ] && [ -n "$KVER_MIN" ] || fail "无法从目录名解析内核版本: $KDIR_BASENAME"

info "内核补丁目录: ${KDIR#$BUILD_DIR/}"
info "检测到内核版本: ${KVER_MAJ}.${KVER_MIN}"

# 版本比较: 当前版本 >= 6.14 返回 0
version_ge_614() {
  if [ "$KVER_MAJ" -gt 6 ]; then return 0; fi
  if [ "$KVER_MAJ" -eq 6 ] && [ "$KVER_MIN" -ge 14 ]; then return 0; fi
  return 1
}

# ---- 2. 应用 / 跳过内核源码补丁 --------------------------------------------
head1 "2/3 内核源码补丁"

# 放置补丁到 Armbian 补丁目录的通用函数
# 命名用 onecloud-9xx- 前缀: 排在官方 onecloud-0001/0002 之后应用, 减少冲突
apply_one() {
  local src="$1" name="$2"
  [ -f "$src" ] || fail "缺少补丁: $src"
  local dst="$KDIR/onecloud-9xx-$name"
  # 幂等: 目标已存在且内容一致则跳过; 否则覆盖为最新版
  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    ok "$name 已是最新, 跳过"
    return 0
  fi
  cp -f "$src" "$dst"
  ok "已放置补丁: ${dst#$BUILD_DIR/}"
}

# --- 2a. DTS model 补丁: 所有内核版本都必须 ---
# 官方 onecloud-0002 DTS 补丁的 /sound 节点缺 model 属性,
# meson_card_probe() 会因 snd_soc_of_parse_card_name 返回 -EINVAL 而 probe -22,
# 导致声卡根本不注册。这与内核版本无关, 6.12/6.13/6.14 通杀。
info "DTS model 补丁 (所有内核版本必需)"
apply_one "$KIT_DIR/patches/04-dts-model.patch" "dts-model.patch"

# --- 2b. ASoC prepare 回移补丁: 仅内核 < 6.14 ---
if version_ge_614; then
  ok "内核 ${KVER_MAJ}.${KVER_MIN} >= 6.14, 主线已内置 ASoC prepare 修复"
  info "→ 跳过 01-soc-dai-prepare.patch (打了会冲突)"
  info "→ 跳过 02-dapm-prepare.patch   (打了会冲突)"
  # 清理可能残留的旧回移补丁, 避免升级内核后冲突
  rm -f "$KDIR/onecloud-9xx-soc-dai-prepare.patch" "$KDIR/onecloud-9xx-dapm-prepare.patch"
else
  info "内核 ${KVER_MAJ}.${KVER_MIN} < 6.14, 需要回移 ASoC prepare 修复"
  apply_one "$KIT_DIR/patches/01-soc-dai-prepare.patch" "soc-dai-prepare.patch"
  apply_one "$KIT_DIR/patches/02-dapm-prepare.patch" "dapm-prepare.patch"
fi
warn "补丁已放入内核补丁目录, 将在下次 compile.sh 编译时由 Armbian 按文件名顺序自动应用。"

# ---- 3. 注入内核配置 -------------------------------------------------------
head1 "3/3 内核配置注入"

# 找到 meson current 内核配置文件; 兼容不同分支命名
mapfile -t CFGS < <(find "$BUILD_DIR/config/kernel" -maxdepth 1 -type f -name 'linux-meson-*.config' 2>/dev/null | sort)
[ "${#CFGS[@]}" -gt 0 ] || fail "未找到 linux-meson-*.config 内核配置文件。"
CFG="${CFGS[0]}"
info "配置文件: ${CFG#$BUILD_DIR/}"

python3 - "$CFG" <<'PYEOF'
import sys, re
path = sys.argv[1]
with open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
    lines = f.readlines()

# 目标配置: 打开玩客云 HDMI 音频所需的全部选项
want = {
    "CONFIG_DRM_DW_HDMI_I2S_AUDIO": "y",
    "CONFIG_SND_SOC_HDMI_CODEC":    "m",
    "CONFIG_SND_MESON_GX_SOUND_CARD": "m",
    "CONFIG_SND_MESON_AIU":         "m",
    "CONFIG_SND_MESON_CARD_UTILS":  "m",
    "CONFIG_SND_MESON_CODEC_GLUE":  "m",
    "CONFIG_SND_PCM_IEC958":        "y",   # 必须为 y, 设 m 会被内核修正并告警
}

seen = set()
out = []
for ln in lines:
    m = re.match(r'^#?\s*(CONFIG_[A-Z0-9_]+)\s', ln) or re.match(r'^(CONFIG_[A-Z0-9_]+)=', ln)
    key = None
    mm = re.match(r'^#\s*(CONFIG_[A-Z0-9_]+)\s+is not set', ln)
    if mm:
        key = mm.group(1)
    else:
        mm = re.match(r'^(CONFIG_[A-Z0-9_]+)=', ln)
        if mm:
            key = mm.group(1)
    if key in want:
        if key in seen:
            continue          # 删除重复项
        seen.add(key)
        out.append(f"{key}={want[key]}\n")
    else:
        out.append(ln)

# 追加尚未出现的配置
for key, val in want.items():
    if key not in seen:
        out.append(f"{key}={val}\n")

with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
    f.writelines(out)

for key in want:
    print(f"  {key}={want[key]}")
PYEOF

# 复核
echo
info "复核结果:"
grep -E 'CONFIG_(SND_MESON_AIU|SND_SOC_HDMI_CODEC|SND_PCM_IEC958|SND_MESON_CODEC_GLUE|SND_MESON_CARD_UTILS|SND_MESON_GX_SOUND_CARD|DRM_DW_HDMI_I2S_AUDIO)' "$CFG" | sort -u

head1 "完成"
ok "补丁包应用成功"
printf '\n下一步:\n'
printf '  cd %s\n' "$BUILD_DIR"
printf '  sudo ./compile.sh build BOARD=onecloud BRANCH=current RELEASE=bookworm KERNEL_CONFIGURE=no\n'
printf '\n编译后用 verify.sh 验证音频驱动是否编入内核。\n'
