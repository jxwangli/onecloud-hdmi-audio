# 玩客云 Armbian HDMI 音频补丁包（含手动更新手册）

让玩客云（Onecloud / S805 / Meson8b）的 Armbian 内核识别并启用 HDMI 声卡。
官方 Armbian 固件默认没有声卡（`aplay -l` 报 `no soundcards found`）。

> **重要前提**：内核补丁必须在**编译阶段**应用、产出新镜像后刷机。已经刷好的成品系统无法给内核源码打补丁。
> 不过，如果你刷的就是本补丁包编译的固件，后续只换 `.ko` 模块是可以热更新的（vermagic 一致）。

---

## 0. 先看这个：不出声有两个完全独立的原因

这是实机验证过的结论，务必按顺序判断，否则白折腾：

| # | 现象 | 根因 | 能否修 |
|---|---|---|---|
| 1 | `/proc/asound/cards` 是 `--- no soundcards ---`，dmesg 有 `gx-sound-card ... probe ... failed with error -22` | 设备树 `/sound` 节点缺 `model` 属性 | ✅ 编译期补丁已修复；已刷机可用 `tools/10-fix-dt-model.sh` 热修 |
| 2 | 声卡正常注册、`aplay` 能跑，但没声音 | **接收端**（电视/显示器）EDID 无音频 SAD 块 → ELD 全 0 | ❌ 与驱动无关，换支持音频的电视 / 加 HDMI 音频分离器 / 插 USB 声卡 |

**第一条判据永远是 ELD**：`cat /proc/asound/card0/eld#0.0` 看 `eld_valid`。
`eld_valid=0` 或所有 `sad*_len=0` → 对方 HDMI 口只做视频，软件层面无解。

---

## 1. 补丁包内容

### 编译期补丁（放进 armbian/build 源码树）

| 文件 | 作用 | 适用内核 |
|---|---|---|
| `patches/04-dts-model.patch` | **给 `/sound` 加 `model` 属性**——不加这个，声卡 probe 直接 -22，声卡根本不注册（最关键的修复） | 所有版本 |
| `patches/01-soc-dai-prepare.patch` | 回移主线 `d4e91ad`：新增 `snd_soc_dai_prepare()` | < 6.14 |
| `patches/02-dapm-prepare.patch` | 回移主线 `e436d43`：codec-to-codec 链路调用 `.prepare`（HDMI 出声关键） | < 6.14 |
| `patches/03-audio-config.sed` | 内核配置参考（脚本已内置等价逻辑） | 所有版本 |

### 脚本与工具

| 文件 | 作用 |
|---|---|
| `apply-patchkit.sh` | **智能应用脚本**：自动识别内核版本、按版本决定打哪些补丁、幂等注入配置 |
| `verify.sh` | 编译前检查（配置/补丁是否就位）+ 实机模式（`--device`） |
| `tools/00-selftest.sh` | 实机只读自检：机型/声卡/PCM/ELD/DTB/工具/时间（无需 root） |
| `tools/10-fix-dt-model.sh` | **已刷机热修**：给 DTB 的 `/sound` 补 `model`（自动备份+幂等+多目录同步） |
| `tools/20-verify-audio.sh` | 重启后验证，`--tone` 播 2 秒 440Hz 测试音，自动判 ELD |
| `tools/30-play-mp3.sh` | MP3/WAV 播放：解码→可选增益→循环（本机型唯一稳定路径） |
| `tools/90-push-to-remote.sh` | 跨机器推音频并远程播放 |
| `tools/NOTES-失败结论.md` | 实机验证过的死胡同清单——别再重试 |

---

## 2. 版本兼容矩阵

内核版本由 `apply-patchkit.sh` 扫描 `patch/kernel/archive/meson-*` 自动判断，主线升级后直接重跑脚本即可。

| 内核版本 | DTS model 补丁 | 两个 ASoC 回移补丁 |
|---|---|---|
| **6.12 / 6.13** | ✅ 必须 | ✅ 必须（主线未内置 prepare 修复） |
| **≥ 6.14** | ✅ 必须 | ❌ 跳过（主线已内置，打了会冲突） |

> 注：`model` 缺失与内核版本无关，所有版本都会 probe -22，因此 model 补丁始终应用。

---

## 3. 两种手动更新场景

### 场景 A：GitHub Actions 仓库重新编译（推荐，无需本地 Linux）

1. 打开 `https://github.com/jxwangli/onecloud-hdmi-audio` → **Actions → Build Onecloud Armbian + HDMI Audio → Run workflow**，选发行版触发编译。
2. 完成后到 **Releases** 下载 `.burn.img.xz` 直刷包。

**主线内核升级后的手动调整**（`build.yml` 里有写死的版本号）：

- 升到 **6.13**：改 `build.yml` 中 `KDIR=patch/kernel/archive/meson-6.12` 为新目录名。
- 升到 **6.14+**：除了改 KDIR，还要删除/注释 "Inject HDMI audio kernel patches" 整步（回移补丁会冲突），保留 "Enable audio in kernel config"。
- **另外**：务必把 `04-dts-model.patch` 也加入注入步骤（下面场景 B 的脚本会自动做；若手动维护 workflow 别漏了它，否则声卡注册不了）。

> 想彻底免维护：可以把 `apply-patchkit.sh` 的版本自动判断逻辑搬进 workflow，主线怎么升级都不用手改。需要的话告诉我。

### 场景 B：本地 Linux 上用 armbian/build 源码树编译

```bash
git clone https://github.com/armbian/build.git && cd build
unzip onecloud-hdmi-audio-patchkit.zip -d ../
../onecloud-hdmi-audio-patchkit/apply-patchkit.sh .   # 自动放补丁 + 注入配置
../onecloud-hdmi-audio-patchkit/verify.sh .           # 编译前检查
sudo ./compile.sh build BOARD=onecloud BRANCH=current RELEASE=bookworm KERNEL_CONFIGURE=no
```

产出在 `output/images/`，用 USB_Burning_Tool 刷 `.burn.img`。
`apply-patchkit.sh` 会自动完成：版本侦测 → 放 model 补丁（始终）→ 按版本放/跳过回移补丁 → 幂等写入音频配置。

---

## 4. 刷机与验证（按此顺序）

1. **刷机**：USB_Burning_Tool（建议 2.1.6.8），短接/按住 reset 通电，从靠近 HDMI 的 USB 口直刷 `.burn.img`。
2. **进系统先跑只读自检**：
   ```bash
   sh tools/00-selftest.sh
   ```
   它会一次告诉你：声卡有没有注册、DT 有没有 model、ELD 音频能力、工具是否齐全。
3. **如果声卡没注册**（probe -22 / 缺 model）：
   ```bash
   sudo sh tools/10-fix-dt-model.sh   # 已刷机热修 DTB，自动备份、幂等
   sudo reboot
   sh tools/20-verify-audio.sh --tone # 重启后验证 + 2 秒测试音
   ```
   > 本补丁包新编译的固件已内置 model，正常不需要这一步；此脚本用于**已刷好且缺 model 的成品系统**。
4. **如果声卡在但还是没声音**：看 ELD。`eld_valid=0` → 换设备，别改 DT。
5. **放歌**：
   ```bash
   sh tools/30-play-mp3.sh song.mp3              # 播一遍
   sh tools/30-play-mp3.sh song.mp3 -g 6 -l 3    # +6dB，循环 3 遍
   sh tools/30-play-mp3.sh song.mp3 -d plughw:1,0 # 指定 USB 声卡
   ```
6. **认声卡**：`aplay -l` 应见 `card 0: OneCloud [Xunlei OneCloud], device 0: ...`；也可用 `./verify.sh --device`。

---

## 5. 已验证的死胡同（不要重试）

摘自 `tools/NOTES-失败结论.md`，都是实机做过、有证据的结论：

1. ❌ **改 DT 的 dai-link 拓扑让 HDMI 出声**：会 `ASoC: no backend DAIs enabled`，DAPM found 0 paths。meson8b HDMI 天生需要两级 BE 串联（FIFO→Encoder→HDMI CTRL→hdmi_tx），`dpcm_get_be` 只挂第一个 BE，靠改 DT 无解。
2. ❌ **注入 EDID 骗驱动**：ELD 依旧全 0，接收端会直接丢弃 TMDS 音频包，软件造不出音频能力。
3. ❌ **`mpg123 -o alsa` 直出**：报 `wrote only 1280 of 4608 / Deep trouble`；改用 `mpg123 -w` 解码 + `aplay`（已封装进 `30-play-mp3.sh`）。
4. ❌ **拿 `underrun!!!` 刷屏 / `hw_ptr` 不涨当判据**：本机型这两个是上报假象，实际出声正常。判据只有 `state: RUNNING` + 耳朵。
5. ⚠️ 3.5mm 耳机口无声属正常（S805 内置 ACODEC 未注册，只走 HDMI）；USB 声卡是最后安全网（`CONFIG_SND_USB_AUDIO=m` 已内置，插上即用）。

---

## 6. 回滚与免责

- `tools/10-fix-dt-model.sh` 改 DTB 前自动备份 `.bak-<时间戳>` 和 `.stock`，只写 `/boot`，回滚：
  `cp -a <备份> /boot/dtb/meson8b-onecloud.dtb && sudo reboot`。
- 适配：玩客云（S805 / Meson8b），Armbian `current` 分支（6.12 起）。
- 本补丁包保证**驱动层打通 + 声卡能注册**；最终能否出声还取决于 HDMI 接收端能力（见第 0 节 ELD 判据）。
- 如验证中发现问题，把 `aplay -l`、`cat /proc/asound/cards`、`eld#0.0`、`dmesg | grep -i gx-sound` 输出反馈，可针对性调整。
