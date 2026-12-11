#!/bin/sh
# 10-fix-dt-model.sh — 给 DTB 的 /sound 节点补 model 属性，修复 gx-sound-card probe -22。
#
# 原理：sound/soc/meson/gx-card.c 的 meson_card_probe() 第一句是
#       snd_soc_of_parse_card_name(card, "model"); 返回 -EINVAL 时驱动直接 return
#       （这个错误分支不打印任何日志），probe 于是以 -22 结束，系统里就没有声卡。
#       meson8b-onecloud.dtb 上游版本漏了这个 model 属性。
#
# 用法： sudo ./10-fix-dt-model.sh [model字符串]
#        改完必须重启。
# 测试用： DTB_OVERRIDE=/tmp/mydtb.dtb sudo -E ./10-fix-dt-model.sh   # 只改指定文件，不碰 /boot
set -eu

MODEL="${1:-Xunlei OneCloud}"
STAMP=$(date +%Y%m%d-%H%M%S)
KVER=$(uname -r)
OVERRIDE="${DTB_OVERRIDE:-}"

say() { printf '\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31m[ERR] %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "需要 root：sudo $0"
command -v fdtput >/dev/null 2>&1 || die "缺少 fdtput（apt install device-tree-compiler）"

# ---------- 1. 定位正在使用的 DTB ----------
DTB=""
if [ -n "$OVERRIDE" ]; then
  DTB="$OVERRIDE"
  [ -f "$DTB" ] || die "DTB_OVERRIDE 指定的文件不存在: $DTB"
  TEST_MODE=1
else
  TEST_MODE=0
  for c in /boot/dtb/meson8b-onecloud.dtb /boot/dtb-${KVER}/meson8b-onecloud.dtb; do
    [ -f "$c" ] && { DTB="$c"; break; }
  done
  [ -n "$DTB" ] || die "找不到 meson8b-onecloud.dtb（确认机型是 OneCloud / meson8b）"
fi
say "目标 DTB: $DTB$([ "$TEST_MODE" = 1 ] && echo '  [测试模式：不写 /boot]')"

# ---------- 2. 检查是否已经修过 ----------
CUR=$(fdtget "$DTB" /sound model 2>/dev/null || true)
if [ -n "$CUR" ]; then
  say "已存在 /sound model = \"$CUR\"，无需修改。"
  echo "    如果声卡仍然缺失，问题不在 DT，跑 00-selftest.sh 看 ELD / sink 音频能力。"
  exit 0
fi

# ---------- 3. 备份 ----------
BAK="${DTB}.bak-${STAMP}"
cp -a "$DTB" "$BAK"
say "已备份 → $BAK"
[ -f "${DTB}.stock" ] || cp -a "$DTB" "${DTB}.stock"

# ---------- 4. 写入 model ----------
fdtput -t s "$DTB" /sound model "$MODEL" || die "fdtput 写入失败"
NEW=$(fdtget "$DTB" /sound model)
say "写入成功: /sound model = \"$NEW\""

# ---------- 5. 同步到其它可能被 u-boot 加载的 DTB 目录 ----------
if [ "$TEST_MODE" = 0 ]; then
SEEN=$(readlink -f "$DTB")
for d in /boot/dtb /boot/dtb-${KVER} /boot/dtb-*/; do
  [ -d "$d" ] || continue
  t="$d/meson8b-onecloud.dtb"
  [ -f "$t" ] || continue
  rt=$(readlink -f "$t")
  case " $SEEN " in *" $rt "*) continue ;; esac
  SEEN="$SEEN $rt"
  cp -a "$DTB" "$t"
  say "同步 → $t"
done
fi

# ---------- 6. 顺带核对：内核模块在不在 ----------
[ -f /lib/modules/${KVER}/kernel/sound/soc/meson/snd-soc-meson-card-utils.ko* ] \
  && say "内核模块 snd-soc-meson-card-utils 存在 ✅" \
  || say "注意：没找到 meson 声卡模块，可能需要 linux-image 重装"

if [ "$TEST_MODE" = 1 ]; then
  echo
  echo "测试模式完成：只改了 $DTB，未写 /boot。"
  echo "校验： fdtget $DTB /sound model"
  exit 0
fi

cat <<'EOF'

完成。请重启：
    sudo reboot

重启后验证：
    ./20-verify-audio.sh

若重启后仍无声卡，说明 model 不是唯一问题，回滚：
    cp -a <备份文件> /boot/dtb/meson8b-onecloud.dtb
EOF
