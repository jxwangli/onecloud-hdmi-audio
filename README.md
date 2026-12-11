# 玩客云 Armbian + HDMI 音频(实验性)

给迅雷玩客云(Onecloud / S805 / Meson8b)编译的、带 **HDMI 音频输出** 支持的 Armbian 固件。

## 为什么官方固件没声音

官方 `hzyitc/armbian-onecloud` 固件里,HDMI 视频是好的,但 `aplay -l` 报 `no soundcards found`。根因有两层:

1. **内核配置缺音频驱动**:官方 `linux-meson-current.config` 里 `SND_MESON_GX_SOUND_CARD=m` 是打开的,但 AIU 声卡控制器 `CONFIG_SND_MESON_AIU` 只是被 `imply`(弱依赖),并没有真正打开。DXE 声卡节点因此没有驱动,`aplay -l` 找不到声卡。
2. **主线内核缺关键修复**:玩客云用的 `amlogic,gx-sound-card`,其 HDMI 输出走 codec-to-codec 链路,依赖 HDMI codec 的 `.prepare` 回调被调用。但 6.12 内核里 `soc-dapm.c` 在该链路上只做了 digital-mute,不调用 `.prepare`——声音链路建不起来。这个修复直到 6.14 才合入主线。

注:DTS 层面其实是齐的——官方 `onecloud-0002-dts-Support-HDMI.patch` 已经定义了完整的 `sound` 节点(`gx-sound-card` + `aiu` + `hdmi_tx`),无需改设备树。

## 本构建额外做了什么

在 Armbian 官方源码基础上注入:

1. **内核配置**(`patches/03-audio-config.sed`):打开
   - `CONFIG_SND_MESON_AIU=m`(AIU 声卡控制器)
   - `CONFIG_SND_SOC_HDMI_CODEC=m`(HDMI codec)
   - `CONFIG_SND_PCM_IEC958=m`、`CONFIG_SND_MESON_CODEC_GLUE=m`、`CONFIG_SND_MESON_CARD_UTILS=m`
   - `CONFIG_DRM_DW_HDMI_I2S_AUDIO=y`(DRM HDMI 音频框架)
2. **两个主线回移补丁**(`patches/01`、`patches/02`):
   - `d4e91ad` ASoC: soc-dai: add snd_soc_dai_prepare()
   - `e436d43` ASoC: dapm: add support for preparing streams
   - 这两个补丁在 6.12 上零偏移干净应用,提交说明里明确写了是为 Meson8/8b 的 gx-sound-card 准备的。

## 下载固件

编译完成后,在仓库 [Releases](../../releases) 下载 `*.burn.img.xz`,这是 USB Burning Tool 直刷包(后缀带 burn)。解压得到 `.burn.img`。

## 刷机

1. 电脑 USB 连接玩客云**靠近 HDMI 的那个 USB 口**。
2. 短接刷机触点(或按住 reset 孔)的同时通电,直到 USB Burning Tool 识别到设备。
3. 用 **USB_Burning_Tool 2.1.6.8** 导入 `.burn.img`,点开始;出现超时/卡 97% 时可换 USB 口重试,或给烧录工具打超时补丁。
4. 刷完断电,接 HDMI、网线上电。首次登录 `root` / `1234`。

## 验证 HDMI 音频(关键)

进系统后执行:

```sh
aplay -l
```

- 若看到 `card 0: meson-gx-sound-card` / `AIU` 之类的声卡 → 补丁生效。
- 若仍是 `no soundcards found` → 音频驱动没起来,把 `dmesg | grep -i snd` 输出贴到 issue。

播放测试音:

```sh
# 生成测试音(需要 alsa-utils / sox)
speaker-test -t sine -f 440 -c 2
# 或用已有 wav
aplay -D hw:0,0 test.wav
```

在本机环境没有 HDMI 音频设备,**固件未经实机验证**。`aplay -l` 能看到声卡即说明驱动层打通,最终是否从电视/功放出声,取决于线材、显示器和接收端。

## 常见问题

- **HDMI 黑屏**:编辑 `/boot/armbianEnv.txt`,在 `extraargs` 末尾加 `video=HDMI-A-1:1920x1080@60`,重启;不行就换 `1280x720@60`。
- **蓝牙/USB 声卡**:本固件的目标是让 HDMI 原生出声;USB 声卡在官方固件上本就能用,不是本项目的重点。
- **想重新编译**:用 Actions 的 `workflow_dispatch` 手动触发,可选 Debian release 和是否带 xfce 桌面。

## 致谢

基于 [hzyitc/armbian-onecloud](https://github.com/hzyitc/armbian-onecloud) 与 [armbian/build](https://github.com/armbian/build)。
