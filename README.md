<div align="center">

# 像素生息 · Pixel Life

**让静态风景动起来，把一扇有声的像素窗景带到书桌旁。**

基于安路 EG4S20BG256 的 FPGA HDMI 多媒体展示系统

`Verilog RTL` · `800 × 600 HDMI` · `48 kHz Audio` · `SDRAM` · `TF / FAT32`

</div>

## 项目介绍

像素生息是一款桌面动态音画窗景，围绕晨光熹微、雨巷微澜、夜窗流光三套主题，融合风景、局部动画、音乐、诗词和交互显示。作品配套自主设计的拓展PCB及3D打印结构，将显示屏、FPGA平台和音响整合为实体产品。

运行时的文件读取、帧缓存、图像处理、音频输出、交互控制和传感器协议由FPGA实现，无额外处理器参与。当前完赛版本为 **132 / 132_a1_04_seed276**。

## 功能

- TF卡SPI访问、FAT32扫描、BMP与WAV读取。
- 三种源分辨率双线性适配800×600，SDRAM三背景缓存。
- 局部动画分层合成、动态诗词、主题菜单与参数面板。
- 推拉、中央对开、淡入淡出三种转场。
- 48kHz HDMI音频、PCM幅度与波形可视化、测试音与彩条。
- 红外遥控与KEY2/KEY3/KEY4单击控制共存。
- SHT45温湿度显示、VEML7700环境亮度适配。
- 25分钟、10分钟、5分钟及15秒体验专注模式。

## 代码与文档

| 入口 | 内容 |
|---|---|
| [132完整工程](1-hdmi/132/) | RTL、约束、IP、正式bit、仿真及构建脚本 |
| [工程README](1-hdmi/132/README.md) | 完整源码导航、开发环境、构建仿真及遥控说明 |
| [使用与验收](01-132工程使用与验收.md) | 硬件、媒体与操作 |
| [系统架构与核心算法](02-系统架构与核心算法.md) | 存储、缩放、合成、音频与跨时钟域 |
| [开发验证与资源优化](03-开发验证与资源优化.md) | 验证范围与工程方法 |
| [项目历程与归档索引](04-项目历程与归档索引.md) | 本地历史资料索引 |

```text
a_code/
├── README.md
├── 01-132工程使用与验收.md
├── 02-系统架构与核心算法.md
├── 03-开发验证与资源优化.md
├── 04-项目历程与归档索引.md
└── 1-hdmi/132/
    ├── src/           # 生产RTL及初始化数据
    ├── constraints/   # 引脚与时序约束
    ├── al_ip/         # 安路IP
    ├── sim/           # 测试源码与压缩向量
    ├── scripts/       # 校验、仿真和构建入口
    ├── _script_logs/  # 入口依赖的辅助脚本
    ├── docs/          # 发布记录及SHA256清单
    ├── 000/           # 正式bit命名副本
    ├── pic_sdram.al
    └── pic_sdram.bit
```

## 快速开始

开发环境：Windows、PowerShell 7、安路TD 6.2.1与ModelSim。将ModelSim的vlib、vlog、vsim加入PATH，在仓库根目录执行：

```powershell
$env:TD_HOME = 'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'

# 校验正式输入与工程身份
pwsh -NoProfile -ExecutionPolicy Bypass -File ./1-hdmi/132/scripts/validate.ps1

# 运行维护基线与功能专项
pwsh -NoProfile -ExecutionPolicy Bypass -File ./1-hdmi/132/scripts/simulate.ps1

# 综合、布局布线与报告检查
pwsh -NoProfile -ExecutionPolicy Bypass -File ./1-hdmi/132/scripts/build.ps1
```

按实际安装位置设置TD_HOME。构建通过快照修正TD项目路径，输出到132/run_td，不自动覆盖正式bit。

## 正式资源与身份

| 指标 | 结果 |
|---|---:|
| Slice | 9532 / 9800 |
| LUT | 18792 / 19600 |
| 寄存器 | 9821 / 19600 |
| BRAM9K / BRAM32K | 64 / 64，16 / 16 |
| DSP / PLL | 26 / 29，2 / 4 |
| 六时钟域时序 | 零违例 |
| Setup / Hold最小余量 | +45ps / +36ps |

UART身份：`32_a1_04 boot, bit=32A10004`。正式位流为 [pic_sdram.bit](1-hdmi/132/pic_sdram.bit)，SHA256：

```text
F6D045B02566757A64E3A24744DB31A1977D4554E36E3BD781DC02684CFB4BBE
```

## 仓库范围

本仓库单独收录a_code中的正式工程与说明。整机图片、技术报告成品、TF运行媒体、原始历史归档和工具安装包不包含在本代码仓库内；部分历史说明中的上级工作区链接仅供本地追溯。TF卡资源需另行准备，测试向量与综合初始化数据已包含。

根目录 `_script_logs/` 与 `2-demo/` 是本地维护和官方参考资料，不参与提交；132内部同名 `_script_logs/` 是实际脚本依赖，完整保留。

第三方安路IP及加密核保留原有文件。本项目未指定覆盖所有内容的统一开源许可证。
