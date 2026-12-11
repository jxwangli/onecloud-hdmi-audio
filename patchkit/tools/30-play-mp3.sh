#!/bin/sh
# 30-play-mp3.sh — 在本机把 MP3/M4A/FLAC 播出来（S805 上唯一可靠的路径）
#
# 为什么不用 mpg123 -o alsa：本机型 mpg123 直接输出会失败
#     out123_play(): wrote only 1280 of 4608  →  Deep trouble
# 可靠做法：mpg123 解码成 WAV，再用 aplay 播放。
#
# 用法：
#   ./30-play-mp3.sh song.mp3                 # 播一遍
#   ./30-play-mp3.sh song.mp3 -l 3            # 循环 3 遍
#   ./30-play-mp3.sh song.mp3 -g 6            # 峰值归一后 +6 dB（硬限幅，秒级完成）
#   ./30-play-mp3.sh song.mp3 -g 6 -S         # 同上，但用 tanh 软限幅（更好听，armv7 上很慢）
#   ./30-play-mp3.sh song.mp3 -g 6 -l 3 -b    # 组合 + 后台运行
#   ./30-play-mp3.sh song.mp3 -d plughw:1,0   # 指定设备（例如 USB 声卡）
set -u

FILE=""; LOOPS=1; GAIN=0; BG=0; DEV=""; SOFT=0
while [ $# -gt 0 ]; do
  case "$1" in
    -l) LOOPS="$2"; shift 2 ;;
    -g) GAIN="$2"; shift 2 ;;
    -S|--soft) SOFT=1; shift ;;
    -b) BG=1; shift ;;
    -d) DEV="$2"; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) FILE="$1"; shift ;;
  esac
done

[ -n "$FILE" ] || { echo "用法: $0 <音频文件> [-l 次数] [-g dB] [-b] [-d 设备]" >&2; exit 2; }
[ -f "$FILE" ] || { echo "找不到文件: $FILE" >&2; exit 2; }
for t in mpg123 aplay; do command -v "$t" >/dev/null 2>&1 || { echo "缺少 $t" >&2; exit 2; }; done

WORK=$(mktemp -d /tmp/playmp3.XXXXXX) || exit 1
trap 'rm -rf "$WORK"' EXIT INT TERM

echo "[1/3] 解码 → $WORK/out.wav"
case "$FILE" in
  *.wav|*.WAV) cp "$FILE" "$WORK/out.wav" ;;            # 已经是 WAV，直接播
  *) mpg123 -q -w "$WORK/out.wav" "$FILE" || { echo "mpg123 解码失败（本脚本的 mpg123 只吃 MP3；M4A/FLAC 请先转换）" >&2; exit 3; } ;;
esac
ls -l "$WORK/out.wav" | sed 's/^/      /'

if [ "$GAIN" != "0" ]; then
  echo "[2/3] 增益 ${GAIN} dB（峰值归一 + 限幅$([ "$SOFT" = 1 ] && echo '，tanh 软限幅' || echo '，硬限幅'))"
  python3 - "$WORK/out.wav" "$GAIN" "$SOFT" <<'EOF'
import sys, wave, array, math, warnings
warnings.filterwarnings("ignore", category=DeprecationWarning)
p, g, soft = sys.argv[1], float(sys.argv[2]), sys.argv[3] == "1"
w = wave.open(p, 'rb'); n = w.getnframes(); sw = w.getsampwidth()
data = w.readframes(n); params = w.getparams(); w.close()
if sw != 2: sys.exit("只支持 16-bit PCM")
try:
    import audioop
except ImportError:
    audioop = None

# 峰值归一到 ~-1.1 dBFS（留余量），再叠加用户增益 -> 总系数一次算出
TARGET = 32767 * 0.89
if audioop:
    peak = audioop.max(data, 2) or 1
else:
    a0 = array.array('h'); a0.frombytes(data)
    peak = max(max(a0), -min(a0)) or 1

factor = (TARGET / peak) * (10 ** (g / 20.0))
print("      原峰值 %d/32767，总增益 x%.2f，%s" %
      (peak, factor, "可能削波" if peak * factor > 32767 else "无削波"))

if peak * factor <= 32767 and audioop:
    out = audioop.mul(data, 2, factor)                       # 纯 C，秒级
elif not soft and audioop:
    # audioop.mul 自身按 ±32767 饱和，等于硬限幅，同样是 C 实现
    out = audioop.mul(data, 2, factor)
else:                                                        # tanh 软限幅：慢（每 5 分钟歌约 1~2 分钟）
    print("      tanh 软限幅中（armv7 上较慢，请稍候）…")
    a = array.array('h'); a.frombytes(data)
    lim = 32767.0; o = array.array('h', bytes(2 * len(a)))
    for i, v in enumerate(a):
        x = v * factor
        o[i] = int(lim * 0.999 * math.tanh(x / lim)) if (x > lim or x < -lim) else int(x)
    out = o.tobytes()

w = wave.open(p, 'wb'); w.setparams(params); w.writeframes(out); w.close()
EOF
  [ $? -ne 0 ] && { echo "增益处理失败，改播原音量" >&2; mpg123 -q -w "$WORK/out.wav" "$FILE"; }
fi

APLAY_ARGS="-q"
[ -n "$DEV" ] && APLAY_ARGS="$APLAY_ARGS -D $DEV"

play_all() {
  i=1
  while [ "$i" -le "$LOOPS" ]; do
    echo "[3/3] 播放 $i/$LOOPS : $FILE"
    aplay $APLAY_ARGS "$WORK/out.wav" 2>"$WORK/err.$i"
    rc=$?
    # 已知误报：underrun!!! 刷屏但实际正常；只有 aplay 非 0 退出才算失败
    if [ $rc -ne 0 ]; then
      echo "      aplay 退出码 $rc，错误摘录:" >&2
      grep -v underrun "$WORK/err.$i" | tail -3 >&2
    fi
    i=$((i+1))
  done
  echo "播放结束。"
}

if [ "$BG" = "1" ]; then
  LOG=/tmp/playmp3.log
  nohup setsid sh -c "$(cat "$0") >/dev/null 2>&1" >/dev/null 2>&1 &
  echo "已转入后台（日志 $LOG 可忽略）。"
  echo "提示：想循环播放请直接:  nohup setsid $0 \"$FILE\" -l $LOOPS >/tmp/playmp3.log 2>&1 &"
  exit 0
fi

play_all
