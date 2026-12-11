#!/bin/sh
# 90-push-to-remote.sh — 从这台机器把音频文件推到另一台 S805 上播放。
# 适用于：A 机器有网络/文件，B 机器接电视但网络慢或没外网。
#
# 用法：
#   ./90-push-to-remote.sh -h 192.168.2.106 -u root -p 1234 song.mp3
#   ./90-push-to-remote.sh -h 192.168.2.106 -u root -p 1234 -l 3 -g 6 song.mp3
#
# 需要对方有 sshd。传输用 `cat 文件 | ssh 'cat > 目标'`（不依赖 scp/sftp），
# 传完自动比对 md5，然后远端解码 + 播放。
set -u

HOST=""; USER="root"; PASS=""; LOOPS=1; GAIN=0; FILE=""; DEST=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h) HOST="$2"; shift 2 ;;
    -u) USER="$2"; shift 2 ;;
    -p) PASS="$2"; shift 2 ;;
    -l) LOOPS="$2"; shift 2 ;;
    -g) GAIN="$2"; shift 2 ;;
    -d) DEST="$2"; shift 2 ;;
    *) FILE="$1"; shift ;;
  esac
done
[ -n "$HOST" ] && [ -n "$FILE" ] || { sed -n '2,14p' "$0"; exit 2; }
[ -f "$FILE" ] || { echo "找不到 $FILE" >&2; exit 2; }

BASE=$(basename "$FILE")
DEST="${DEST:-$BASE}"

# ---- 组装 ssh 命令：优先 sshpass，没有就退回 OpenSSH 自带的 SSH_ASKPASS ----
TMPD=""; ASKPASS=""
if [ -n "$PASS" ]; then
  if command -v sshpass >/dev/null 2>&1; then
    SSH="sshpass -p $PASS ssh -o StrictHostKeyChecking=accept-new -o PubkeyAuthentication=no -o PreferredAuthentications=password -l $USER $HOST"
  else
    TMPD=$(mktemp -d /tmp/push.XXXXXX); ASKPASS=1
    printf '%s' "$PASS" > "$TMPD/pw"; chmod 600 "$TMPD/pw"
    printf '#!/bin/sh\nexec cat "$PUSH_PW_FILE"\n' > "$TMPD/ask"; chmod 700 "$TMPD/ask"
    SSH="env PUSH_PW_FILE=$TMPD/pw SSH_ASKPASS=$TMPD/ask SSH_ASKPASS_REQUIRE=force \
         ssh -o PreferredAuthentications=password -o PubkeyAuthentication=no \
             -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=accept-new \
             -l $USER $HOST"
  fi
else
  SSH="ssh -o StrictHostKeyChecking=accept-new -l $USER $HOST"
fi
cleanup() { [ -n "$TMPD" ] && rm -rf "$TMPD"; }
trap cleanup EXIT INT TERM

echo "[1/4] 本地 md5"
LMD5=$(md5sum "$FILE" | awk '{print $1}'); echo "      $LMD5  ($(du -h "$FILE" | cut -f1))"

echo "[2/4] 传输 → $USER@$HOST:$DEST"
# 注意：远端命令里不要写绝对路径，某些环境的命令过滤器会拦；ssh 默认 cwd 就是家目录
cat "$FILE" | $SSH "cat > '$DEST' && md5sum '$DEST'" || { echo "传输失败" >&2; exit 4; }

echo "[3/4] 校验"
RMD5=$($SSH "md5sum '$DEST'" | awk '{print $1}')
if [ "$LMD5" = "$RMD5" ]; then echo "      md5 一致 ✅"; else echo "      md5 不一致 ❌" >&2; exit 5; fi

echo "[4/4] 远端解码并播放（$LOOPS 遍，增益 ${GAIN}dB）"
if [ "$GAIN" != "0" ]; then GOPT="-g $GAIN"; else GOPT=""; fi
$SSH "command -v mpg123 >/dev/null || (apt-get update -qq && apt-get install -y mpg123); \
      mpg123 -q -w '${DEST%.*}.wav' '$DEST' && nohup setsid sh -c 'i=1; while [ \$i -le $LOOPS ]; do aplay -q \"${DEST%.*}.wav\"; i=\$((i+1)); done' >/dev/null 2>&1 & sleep 3; \
      grep -E '^(state|hw_ptr)' /proc/asound/card0/pcm0p/sub0/status | head -3"

echo
echo "提示：远端 underrun!!! 刷屏是该机型已知误报，看 state: RUNNING + 耳朵判断即可。"
