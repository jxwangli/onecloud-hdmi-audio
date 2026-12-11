# 玩客云 Armbian HDMI 音频补丁包（手动更新手册）

让玩客云（Onecloud / S805 / Meson8b）的 Armbian 内核识别并启用 HDMI 声卡。
**官方 Armbian 固件默认没有声卡**（`aplay -l` 报 `no soundcards found`），本补丁包补齐缺失的驱动配置与两处主线修复。

> 重要前提：补丁必须在**编译阶段**应用，产出新镜像后刷机。不能给已刷好的系统"在线打补丁"——驱动是编进内核的。

---

## 一、补丁包内容

| 文件 | 作用 |
|---|---|
| `patches/01-soc-dai-prepare.patch` | 回移主线 commit `d4e91ad`：新增 `snd_soc_dai_prepare()` API |
| `patches/02-dapm-prepare.patch` | 回移主线 commit `e436d43`：codec-to-codec 链路调用 `.prepare`（HDMI 出声的关键） |
| `patches/03-audio-config.sed` | 内核配置参考（AIU / HDMI codec / I2S 音频开关），脚本已内置等价逻辑 |
| `apply-patchkit.sh` | **智能应用脚本**：自动识别内核版本、按版本决定打哪些补丁、幂等注入配置 |
| `verify.sh` | 验证脚本：编译前查配置/补丁，实机查声卡 |

补丁来源均为 Linux 主线（Martin Blumenstingl 的 ASoC 修复，专门提到 Meson8/8b 的 `gx-card.c`），非第三方魔改。

---

## 二、版本兼容矩阵（关键）

| 主线内核版本 | 补丁策略 | 说明 |
|---|---|---|
| **6.12 / 6.13** | 两个回移补丁 + 配置注入 | 主线尚未合入 prepare 修复，必须回移 |
| **≥ 6.14** | **仅配置注入** | 主线已内置两处修复；再打补丁会冲突。`apply-patchkit.sh` 会自动跳过 |

`apply-patchkit.sh` 扫描 `patch/kernel/archive/meson-*` 目录名自动判断版本，主线升级后**直接重跑脚本即可**，无需人工改补丁。

---

## 三、两种手动更新场景

### 场景 A：我在 GitHub Actions 仓库里重新编译（推荐，无需本地 Linux）

适用于你不想装 Linux、只想在主线出新固件后重新触发编译的情况。

1. 打开 `https://github.com/jxwangli/onecloud-hdmi-audio`，进入 **Actions → Build Onecloud Armbian + HDMI Audio → Run workflow**。
2. 选择 Debian 版本（bookworm / noble / jammy）、是否带桌面，触发编译。
3. 编译完成后到 **Releases** 页下载 `.burn.img.xz` 直刷包。

**主线内核升级后要注意**：仓库里的 `.github/workflows/build.yml` 把补丁注入目录写死成了 `meson-6.12`。若 armbian/build 主线把内核升到新版本（如 6.13），需要先改这一行：

```yaml
# build.yml 中 "Inject HDMI audio kernel patches" 步骤
KDIR=patch/kernel/archive/meson-6.12   # ← 改成新版本目录名，如 meson-6.13
```

若升到 **6.14 及以上**，应把整个注入步骤删除或注释掉（主线已内置修复），只保留 "Enable audio in kernel config" 步骤，否则编译会报补丁冲突。

> 更省事的做法：把本补丁包的 `apply-patchkit.sh` 思路搬进 workflow——用脚本自动发现版本目录并判断，一劳永逸。需要的话告诉我，我可以帮你把它改成自动版 workflow。

### 场景 B：本地 Linux 上用 armbian/build 源码树编译

需要一台 Debian/Ubuntu Linux（物理机、VM、WSL 或解禁后的环境均可）。

```bash
# 1. 拉取 armbian/build 主线（或你的 fork）
git clone https://github.com/armbian/build.git
cd build

# 2. 解压本补丁包，应用（把路径指向 build 源码根目录）
unzip onecloud-hdmi-audio-patchkit.zip -d ../
../onecloud-hdmi-audio-patchkit/apply-patchkit.sh .

# 3. 编译前检查
../onecloud-hdmi-audio-patchkit/verify.sh .

# 4. 编译（约 40-90 分钟，取决于机器）
sudo ./compile.sh build BOARD=onecloud BRANCH=current \
  RELEASE=bookworm KERNEL_CONFIGURE=no

# 5. 产出在 output/images/，用 USB_Burning_Tool 刷 .burn.img
```

`apply-patchkit.sh` 会自动完成：发现 meson 内核版本目录 → 按版本决定是否放两个回移补丁 → 幂等写入全部音频配置项（重复运行不会产生重复行）。

---

## 四、刷机与验证

1. **刷机**：USB_Burning_Tool（建议 2.1.6.8），短接/按住 reset 通电，从靠近 HDMI 的 USB 口直刷 `.burn.img`。
2. **确认声卡**（进系统后）：
   ```bash
   aplay -l
   ```
   应看到 `meson-gx-sound-card` / `card 0`。也可用补丁包脚本：
   ```bash
   ./verify.sh --device     # 在玩客云上运行
   ```
3. **出声测试**：
   ```bash
   speaker-test -t sine -f 440 -c 2    # 应听到 440Hz 蜂鸣
   aplay -D hw:0,0 test.wav            # 播放指定文件
   ```
4. **驱动模块确认**（若声卡没出来）：
   ```bash
   lsmod | grep -E 'meson_aiu|hdmi_codec|gx_sound'
   dmesg | grep -iE 'aiu|hdmi|sound|card'
   ```
   正常应出现 `snd-soc-meson-aiu`、`snd-soc-hdmi-codec`、`snd-soc-meson-gx-sound-card`。

---

## 五、故障排查

| 现象 | 原因 / 处理 |
|---|---|
| `aplay -l` 仍无声音卡 | 刷的还不是本补丁包编译的镜像；确认镜像是重新编译产出，而非官方固件 |
| 编译报补丁冲突（hunk FAILED） | 内核 ≥6.14 时不要在 build.yml 注入回移补丁；或重跑 `apply-patchkit.sh` 让它按版本跳过 |
| 有虚拟声卡但电视不出声 | 多为线材/接收端问题；换 HDMI 线、确认电视支持 HDMI 音频、试 `speaker-test` 定位 |
| `SND_PCM_IEC958` 告警 'm' invalid | 该项必须为 `y`；脚本已按 `y` 注入，若手动改过请改回 |
| 找不到 meson 补丁目录 | 该 armbian/build 版本不支持 meson8b；换主线版本或用已搭好的 Actions 仓库 |

---

## 六、适用范围与免责

- 适配：玩客云（S805 / Meson8b），Armbian `current` 分支（6.12 起）。
- 内核 ≥6.14 时仅需配置注入，兼容性更好，建议优先用新内核。
- 本补丁包只保证**驱动层打通**（系统识别声卡）。最终能否从电视/功放出声，还取决于 HDMI 线材与接收端兼容性——维护者当年也是因无音频设备实测而未合入。
- 编译产物未经实机音频验证；如验证中发现问题，把 `aplay -l` 与 `dmesg` 输出反馈，可针对性调整补丁。
