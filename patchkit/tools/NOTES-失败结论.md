# 失败结论清单（不要重复这些实验）

这些是实机做过、有证据、结论明确的**死胡同**。留着是为了让下一个人（或三个月后的自己）
不用再花一周重走一遍。

---

## ❌ 1. 改 DT 的 dai-link 拓扑来让 HDMI 出声

**做法**：把 `/sound` 从三段（FIFO → I2S Encoder/HDMI CTRL → HDMI xlate/hdmi_tx）
改成两段，试图让 ASoC 直接找到最后的 BE。

**结果**：

- `aplay` → `ASoC: no backend DAIs enabled`
- ftrace `snd_soc_dapm_path/connected` 显示 DAPM 从 `AIU I2S FIFO Playback` 只走到
  `AIU I2S Encoder Playback`，**found 0 paths**
- 改完后 `AIU I2S Encoder Playback → AIU HDMI I2S IN Playback` 这条 route 在 DAPM 里
  直接消失（它由 codec-glue 为"CPU 端是 I2S Encoder 的 link"动态建立，DT 拼不出来）

**原因**（反汇编 `snd-soc-core.ko` 得到）：
`dpcm_end_walk_at_be()` → `dpcm_get_be()` 的规则是"走查碰到某个 `no_pcm`(BE) link 的
DAI widget 就停下，只挂这一个后端"。meson8b 的 HDMI 路径**天生需要两级 BE 串联**
（FIFO → Encoder → HDMI CTRL → hdmi_tx），第二级永远走不到，于是最后一级永不 power，
硬件静音且不报错。

**结论**：6.12 与 6.12.43 的 `dpcm_get_be` 逻辑一致 → 不是 ipkvm 特有问题，是上游
ASoC 行为。**靠改 DT 无解**，要改只能改内核/驱动（自定义 card 驱动，或把 AIU HDMI
链合成为单 link），或换 vendor 3.10/4.9 内核。

> 现场状态：实验后已把 `/boot/dtb/meson8b-onecloud.dtb` 全部恢复为含 `model` 修复的
> 备份（`*.bak-20261205-202234`），**没有遗留改动**。

---

## ❌ 2. 尝试"注入 EDID"让不支持的显示器假装支持音频

**做法**：本地生成带音频 SAD 的 EDID，通过 DRM debugfs 强制覆盖 sink EDID，看能否骗过驱动。

**结果**：ELD 依旧全 0（`monitor_present=1, eld_valid=0`）。EDID 与 sink 实际能力不符时，
HDMI 接收端会在 TMDS 音频包上直接丢弃，内核侧没有任何办法让对面"听得见"。

**结论**：软件层不能造出音频能力。必须换电视 / 加 HDMI 音频分离器 / 插 USB 声卡。

---

## ❌ 3. 用 `mpg123 -o alsa` 直接输出

**结果**：

```
out123_play(): wrote only 1280 of 4608
Deep trouble
```

**替代**：`mpg123 -q -w out.wav in.mp3` 再用 `aplay out.wav`（已封装进 `30-play-mp3.sh`）。

---

## ❌ 4. 把 `underrun!!!` 刷屏 / `hw_ptr` 不涨当成"没在放"

本机型（S805 + 6.12）上：

- `aplay` 跑起来后 `underrun!!!` 会持续刷，**但声音正常**；
- `/proc/asound/card0/pcm0p/sub0/status` 里 `hw_ptr` 每秒只涨 ~330（应 48000），
  也是上报假象。

**判据**：`state: RUNNING` + 用户实际能听见。别根据这两个数字下结论。

---

## ⚠️ 5. 容易误判的现象汇总

| 现象 | 真因 | 该做什么 |
|---|---|---|
| `probe with driver gx-sound-card failed with error -22` | DT 缺 `/sound/model` | 跑 `10-fix-dt-model.sh` 后重启 |
| 声卡在，`aplay` 不报错，但没声 | sink EDID 无音频 SAD，ELD 全 0 | 换电视/分离器/USB 声卡 |
| 3.5mm 耳机口没声 | S805 内置 ACODEC 未注册，只走 HDMI | 属正常，用 HDMI 或 USB 声卡 |
| 改完 DTB 没变化 | 忘记重启 / 改了错误的 dtb 路径 | u-boot 读 `/boot/dtb/meson8b-onecloud.dtb` |
| `timedatectl` 显示未同步、时间漂移 | 无 RTC 电池，靠 NTP | `timedatectl set-timezone Asia/Shanghai`，装 ntp/systemd-timesyncd |

---

## 🧾 附：关键证据（留档）

```
# 缺 model 时的 dmesg
gx-sound-card sound: probe with driver gx-sound-card failed with error -22

# 修复后
/proc/asound/cards →
 0 [OneCloud       ]: gx-sound-card - Xunlei OneCloud
aplay -l →
card 0: OneCloud [Xunlei OneCloud], device 0: ...

# 无音频能力的显示器 ELD
monitor_present     1
eld_valid           0
sad0_len            0        （全部 SAD 长度为 0）

# 播放中（正常出声时也一样）
state: RUNNING
hw_ptr: 每秒约 +330      ← 假象
```
