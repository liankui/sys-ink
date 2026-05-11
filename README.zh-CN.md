# SysInk

SysInk 是一个运行在 Raspberry Pi 上的轻量级系统监控程序，使用 Waveshare 2.9 寸电子墨水屏显示系统状态，主要代码使用 Zig 编写。

## 功能

- 实时监控 CPU 负载、温度、内存、磁盘、风扇转速。
- 显示网络状态，包括 IP 地址、WiFi 信号强度、上传和下载速率。
- 显示系统运行时间、APT 更新数量、互联网连接状态。
- 使用 1-bit 离屏缓冲区渲染，输出到电子墨水屏。
- 支持差异检测：画面内容没有变化时跳过硬件刷新，减少墨水屏闪烁。
- 交叉编译为静态链接二进制，便于部署到 Raspberry Pi。
- 可选 MQTT / Home Assistant 集成。

## 截图

| 主界面 | 加载界面 |
|:------:|:--------:|
| ![Main](assets/sys-ink_base.png) | ![Loading](assets/sys-ink_loading.png) |

| 休眠界面 | 阈值告警 |
|:--------:|:--------:|
| ![Sleep](assets/sys-ink_sleeping.png) | ![Threshold](assets/sys-ink_trashold.png) |

## 硬件要求

- Raspberry Pi：已在 Pi 4 / Pi 5 上测试，使用 Linux GPIO character device API，也兼容 Pi 5 的 RP1 GPIO 芯片。
- 电子墨水屏：Waveshare 2.9inch e-Paper B V3 兼容协议。
  - 当前驱动参考 Waveshare 官方 `epd_2in9b_V3_test.py` / `epd_2in9bc_test.py` 的刷新流程。
  - 对黑白屏使用时，会将同一张黑白图像同时写入 `0x10` 和 `0x13` 两个图像平面。
  - 当前屏幕数据极性已在驱动输出层取反，以适配白底黑字显示。
  - 不使用 V2 黑白屏的 partial LUT 局部刷新协议。
- 接线：SPI，以及 RST、DC、BUSY、PWR GPIO 引脚。

默认 BCM 引脚：

| 信号 | BCM |
|------|-----|
| RST | 17 |
| DC | 25 |
| CS | 8 |
| BUSY | 24 |
| PWR | 18 |

## 刷新策略

当前屏幕协议使用整屏刷新，刷新时电子墨水屏可能出现全黑、全白闪烁，这是该类刷新流程的正常现象。

默认刷新周期由 `INTERVAL_FAST` 控制：

```bash
INTERVAL_FAST=30
```

也就是每 30 秒检查一次是否需要刷新。程序会在发送到屏幕前比较当前帧和上一帧：

- 画面完全一致：跳过硬件刷新。
- 画面发生变化：执行整屏刷新。

如果希望进一步减少闪烁，可以调大刷新间隔：

```bash
sudo sed -i 's/^INTERVAL_FAST=.*/INTERVAL_FAST=300/' /etc/default/sys-ink
sudo systemctl restart sys-ink
```

## 开发调试

在非 Raspberry Pi 设备上可以使用 BMP 导出查看 UI 渲染结果，不需要真实屏幕。

```bash
zig build
EXPORT_BMP=true BMP_EXPORT_PATH=/tmp/display.bmp ./zig-out/bin/sys-ink
```

生成的 BMP 文件会写入：

```bash
/tmp/display.bmp
```

## 项目结构

- `src/main.zig`：程序入口、信号处理、主循环。
- `src/scheduler.zig`：周期任务调度。
- `src/display_renderer.zig`：高层渲染逻辑，负责绘制文字、图标和布局，并进行差异检测。
- `src/display_config.zig`：屏幕布局常量。
- `src/system_ops.zig`：CPU、内存、磁盘、温度、风扇等系统信息采集。
- `src/network_ops.zig`：网络状态和流量采集。
- `src/waveshare_epd/epd2in9b_v3.zig`：当前使用的 Waveshare 2.9 寸 B V3 兼容底层驱动。
- `src/waveshare_epd/epdconfig.zig`：SPI 和 GPIO 初始化。
- `src/graphics.zig`：位图绘制基础能力。

## 构建

项目当前参考 release workflow 使用 Zig `0.16.0`。

本机编译：

```bash
zig build
```

交叉编译 Raspberry Pi 64 位版本：

```bash
zig build -Dtarget=aarch64-linux-musl -Doptimize=ReleaseSmall
```

编译产物：

```bash
zig-out/bin/sys-ink
```

可以检查产物类型：

```bash
file zig-out/bin/sys-ink
```

期望类似：

```text
ELF 64-bit LSB executable, ARM aarch64, statically linked, stripped
```

## 部署到 Raspberry Pi

假设 Raspberry Pi 地址为 `192.168.31.102`，用户为 `rpi`，并已配置 SSH 免密。

上传二进制：

```bash
scp zig-out/bin/sys-ink rpi@192.168.31.102:/tmp/sys-ink
```

在 Raspberry Pi 上安装并运行：

```bash
sudo install -m 755 /tmp/sys-ink /usr/bin/sys-ink
sudo systemctl restart sys-ink
sudo systemctl status sys-ink --no-pager
journalctl -u sys-ink -f
```

如果尚未创建 systemd 服务，可以创建：

```bash
sudo tee /usr/lib/systemd/system/sys-ink.service >/dev/null <<'EOF'
[Unit]
Description=SysInk Display Service
After=network.target

[Service]
ExecStart=/usr/bin/sys-ink
Restart=always
User=root
Group=root
WorkingDirectory=/etc/sys-ink
EnvironmentFile=-/etc/default/sys-ink

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now sys-ink
```

创建默认配置：

```bash
sudo tee /etc/default/sys-ink >/dev/null <<'EOF'
EXPORT_BMP=false
BMP_EXPORT_PATH=/tmp/sys-ink.bmp

INTERVAL_FAST=30
INTERVAL_SLOW=10800

THRESHOLD_CPU_CRITICAL=90
THRESHOLD_TEMP_CRITICAL=85
THRESHOLD_MEM_CRITICAL=95
THRESHOLD_DISK_CRITICAL=95

LOG_LEVEL=INFO
EOF
```

## Debian 包

仓库包含 `package_deb.sh`，可以将 `zig-out/bin/sys-ink` 打包为 `.deb`：

```bash
VERSION=1.2.0-panel TARGET_ARCH=arm64 BINARY_PATH=zig-out/bin/sys-ink ./package_deb.sh
```

如果在 macOS 上没有 `dpkg-deb`，建议在 Raspberry Pi 上打包，避免使用 macOS `ar` 手工生成不兼容的 `.deb`。

## 配置项

程序通过环境变量配置。systemd 安装方式通常使用：

```bash
/etc/default/sys-ink
```

常用配置：

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `GPIO_CHIP` | `/dev/gpiochip0` | GPIO chip 设备路径 |
| `LOG_LEVEL` | `INFO` | 日志等级：DEBUG、INFO、WARN、ERROR |
| `INTERVAL_FAST` | `30` | 快速刷新任务间隔，单位秒 |
| `INTERVAL_SLOW` | `10800` | 慢速刷新任务间隔，单位秒 |
| `THRESHOLD_CPU_CRITICAL` | `90` | CPU 负载告警阈值 |
| `THRESHOLD_TEMP_CRITICAL` | `85` | 温度告警阈值 |
| `THRESHOLD_MEM_CRITICAL` | `95` | 内存告警阈值 |
| `THRESHOLD_DISK_CRITICAL` | `95` | 磁盘告警阈值 |
| `EXPORT_BMP` | `false` | 是否导出 BMP 调试图 |
| `BMP_EXPORT_PATH` | `/tmp/sys-ink.bmp` | BMP 导出路径 |

## MQTT / Home Assistant

启用 MQTT 后，SysInk 可以向 MQTT Broker 发布指标，并支持 Home Assistant 自动发现。

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `MQTT_ENABLED` | `false` | 是否启用 MQTT |
| `MQTT_HOST` | `localhost` | MQTT Broker 地址 |
| `MQTT_PORT` | `1883` | MQTT Broker 端口 |
| `MQTT_USERNAME` | 无 | MQTT 用户名 |
| `MQTT_PASSWORD` | 无 | MQTT 密码 |
| `MQTT_CLIENT_ID` | `sysink` | MQTT Client ID |
| `MQTT_TOPIC_PREFIX` | `sysink` | MQTT topic 前缀 |
| `MQTT_DISCOVERY` | `true` | 是否启用 Home Assistant 自动发现 |

示例：

```bash
sudo systemctl edit sys-ink
```

添加：

```ini
[Service]
Environment=MQTT_ENABLED=true
Environment=MQTT_HOST=192.168.1.100
Environment=MQTT_USERNAME=homeassistant
Environment=MQTT_PASSWORD=secret
```

然后重启：

```bash
sudo systemctl restart sys-ink
```

## 常用排查命令

查看服务状态：

```bash
systemctl status sys-ink --no-pager
```

查看日志：

```bash
journalctl -u sys-ink -f
```

查看 SPI / GPIO 设备：

```bash
ls -l /dev/spidev* /dev/gpiochip*
```

确认 SPI 已启用：

```bash
sudo raspi-config
```

路径：`Interface Options` -> `SPI`。

## 常见问题

### 初始化失败

检查：

- SPI 是否启用。
- `/dev/spidev0.0` 是否存在。
- `/dev/gpiochip0` 是否存在。
- 接线是否正确。
- 当前用户是否有 `gpio` 和 `spi` 权限；systemd 默认以 root 运行时通常不需要额外配置。

### 屏幕不显示或显示异常

确认这块屏能运行 Waveshare 官方示例：

```bash
python/examples/epd_2in9b_V3_test.py
```

或：

```bash
python/examples/epd_2in9bc_test.py
```

如果只能运行 B V3 / BC 示例，不能运行 B/W V2 示例，就不能使用原 V2 的 partial LUT 协议。

### 背景黑、文字白

这是屏幕数据极性和项目 buffer 极性相反导致的。当前驱动已在输出层取反，应显示为白底黑字。

### 刷新时全屏闪烁

这是当前整屏刷新协议的正常表现。程序会跳过完全相同的画面，减少不必要刷新。还可以通过调大 `INTERVAL_FAST` 降低刷新频率。

## 许可证

MIT
