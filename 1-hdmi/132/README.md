<div align="center">

# 像素生息 · Pixel Life

**让静态风景动起来，把一扇有声的像素窗景带到书桌旁。**

基于安路 EG4S20BG256 的 FPGA HDMI 多媒体展示系统

`Verilog RTL` · `800 × 600 HDMI` · `48 kHz Audio` · `SDRAM` · `TF / FAT32`

</div>

---

## 目录

- [项目介绍](#项目介绍)
- [功能特性](#功能特性)
- [系统架构](#系统架构)
- [代码结构](#代码结构)
- [硬件与开发环境](#硬件与开发环境)
- [快速开始](#快速开始)
- [构建与仿真](#构建与仿真)
- [交互操作](#交互操作)
- [媒体资源](#媒体资源)
- [资源占用与时序](#资源占用与时序)
- [版本与校验](#版本与校验)
- [常见问题](#常见问题)

## 项目介绍

**像素生息**是一款面向书桌与居家空间的动态音画窗景。作品以“静态背景＋局部动画”为核心，在完整风景中叠加细雨、摇曳叶片、淡金诗词与音频可视化，将本地图片和音乐组织为可交互的桌面展示设备。

系统围绕**晨光熹微、雨巷微澜、夜窗流光**三套主题设计界面与音画效果，配套自主设计的拓展 PCB、3D 打印外壳、显示屏和音响，构成完整的实体作品。

运行时的文件访问、缓存管理、图像处理、音频输出、交互控制及传感器协议均由 FPGA 实现，**无额外处理器参与运行时控制或媒体处理**。PC 用于资源准备、RTL 仿真和工程构建。

本目录为 **132 完赛定稿版本的完整代码**，包含 RTL、约束、IP、测试源码、测试向量、构建脚本与正式位流。

## 功能特性

| 功能 | 实现内容 |
|---|---|
| 本地媒体读取 | SPI 访问 TF 卡，FAT32 扫描、BMP 解析和 WAV 数据读取 |
| 图像适配 | 三种源分辨率，写侧双线性缩放，统一输出 800×600 |
| 三主题缓存 | 三张背景常驻 SDRAM，缩略图菜单与全屏主题选择 |
| 局部动画 | 雨巷主题索引动画解码、调度、调色板取色与逐像素叠加 |
| 转场 | 推拉、中央对开、淡入淡出 |
| 字幕与 OSD | 动态诗词、主题信息、环境数据及参数面板 |
| HDMI 音频 | 48 kHz 采样音频输出、音量控制、开场与提醒音效 |
| 音频可视化 | 根据实际消费 PCM 生成波形与幅度包络显示 |
| 音画测试 | 3 秒测试音与全屏彩条同步出现，结束后恢复场景 |
| 交互控制 | NEC 红外遥控与三个实体单击按键共存 |
| 环境感知 | VEML7700 感光适配，SHT45 温湿度采集与显示 |
| 专注模式 | 25 分钟、10 分钟、5 分钟、15 秒体验及结束提醒 |

音频可视化采用波形与幅度处理；局部动画采用预制资源的板上解码和合成。

## 系统架构

```mermaid
flowchart LR
    TF[TF 卡 / SPI] --> FS[FAT32 与文件流]
    FS --> BMP[BMP 解析与双线性缩放]
    BMP --> RAM[SDRAM 三背景缓存]
    FS --> ANI[局部动画缓存与解码]
    FS --> WAV[WAV 与 PCM 缓冲]
    RAM --> MIX[转场与图层合成]
    ANI --> MIX
    WAV --> AUD[音频源选择与增益]
    AUD --> VIS[波形与幅度可视化]
    VIS --> MIX
    OSD[诗词 / HUD / 菜单] --> MIX
    MIX --> HDMI[HDMI 音画编码与串化]
    AUD --> HDMI
    CTRL[按键 / 红外 / 传感器] --> STATE[模式与参数控制]
    STATE -.-> MIX
    STATE -.-> OSD
    STATE -.-> AUD
```

视频通路按像素节拍进行缩放、转场和多图层处理；音频通过缓冲和跨时钟域传输持续消费样本。三张背景预缓存减少主题切换时的存储等待，诗词与可视化使用音频消费进度组织展示。共享 TF 与 SDRAM 端口通过仲裁协调访问。

从缩略图进入雨巷时，若局部动画资源仍在装载，系统保存播放意图，在场景与媒体就绪后执行。

### 时钟划分

| 时钟 | 频率 | 主要用途 |
|---|---:|---|
| `clk` | 50 MHz | 按键、红外、传感器和系统控制 |
| `sd_card_clk` | 50 MHz | TF 卡及文件流 |
| `video_clk` | 40 MHz | 视频像素流水、音频采样消费 |
| `ext_mem_clk` / `ext_mem_clk_sft` | 125 MHz | SDRAM 控制及相移时钟 |
| `tmds_clk` | 200 MHz | HDMI 串化 |

48 kHz 为音频采样率，由像素域采样使能组织消费，不代表测试音的音调频率。

## 代码结构

```text
132/
├── README.md                    # 工程说明
├── pic_sdram.al                  # TD 工程入口
├── pic_sdram.bit                 # 正式位流
├── 000/                         # 正式位流命名副本
├── src/
│   ├── top.v                    # 系统顶层与模块连接
│   ├── reset_sync.v             # 复位同步
│   ├── animation/               # 动画资源校验
│   ├── audio/                   # WAV、PCM 缓冲、音频桥及源选择
│   ├── boot/                    # 开场、媒体缓存及动画读出
│   ├── control/                 # 主题、播放状态及交互控制
│   ├── display/                 # 视频流水、参数调节及可视化
│   ├── fs/                      # FAT32 扫描与文件访问
│   ├── hdmi_audio/              # HDMI 音频包、TMDS 编码
│   ├── image/                   # BMP 解码与双线性缩放
│   ├── io/                      # 按键、红外、传感器及 UART
│   ├── osd/                     # 字库、字幕、帮助与参数面板
│   ├── recovery/                # 错误状态汇总
│   ├── sd_card/                 # SPI、SD 卡访问及仲裁
│   ├── sdram/                   # SDRAM 控制及官方加密核
│   ├── transition/              # 转场控制与混合
│   └── video/                   # 视频时序、帧缓存桥及串化
├── constraints/
│   ├── top.adc                  # 引脚约束
│   └── top.sdc                  # 时钟及跨域时序约束
├── al_ip/                       # PLL、异步 FIFO 等安路 IP
├── sim/                         # 测试源码、参考模型及 vectors/
├── scripts/
│   ├── validate.ps1             # 完整性与版本校验
│   ├── simulate.ps1             # 维护基线与功能专项
│   └── build.ps1                # 综合、布局布线及报告检查
├── _script_logs/                # 上述入口依赖的辅助脚本与发布策略
└── docs/
    └── production_manifest.json # 静态文件 SHA256 校验清单
```

`run_td/` 在运行脚本时生成，用于保存构建快照、报告和专项仿真输出。`_script_logs/` 内含实际执行脚本，需要与 `scripts/` 一并保留。

### 关键源码入口

| 文件 | 阅读重点 |
|---|---|
| [src/top.v](src/top.v) | 系统装配、时钟域及控制信号连接 |
| [src/image/bmp24_decoder.v](src/image/bmp24_decoder.v) | BMP 文件头检查与像素解码 |
| [src/image/nn_scale_write.v](src/image/nn_scale_write.v) | 写侧缩放；生产实例启用双线性路径 |
| [src/audio/hdmi_audio_bridge.v](src/audio/hdmi_audio_bridge.v) | PCM 消费、源选择与 HDMI 音频连接 |
| [src/io/key_route.v](src/io/key_route.v) | 本地操作路由及相关控制 |
| [src/osd/remote_help.v](src/osd/remote_help.v) | 帮助显示与间隔面板 |
| [constraints/top.adc](constraints/top.adc) | 板级引脚对应关系 |
| [constraints/top.sdc](constraints/top.sdc) | 时钟、异步域及跨域路径约束 |

## 硬件与开发环境

### 硬件

| 项目 | 配置 |
|---|---|
| FPGA | 安路 EG4S20BG256 |
| SDRAM | 2M×32 bit，8 MiB |
| 显示 | HDMI，800×600 输出 |
| 存储 | 配套媒体 TF 卡 |
| 音频 | HDMI 音频输出，显示器音频口连接音响 |
| 交互 | 17 键 NEC 红外遥控器、KEY2 / KEY3 / KEY4 |
| 拓展 PCB | 连接 SHT45、VEML7700、HX1838 模块及供电、GPIO 接口 |

引脚以 `constraints/top.adc` 为准，其中 KEY2、KEY3、KEY4 分别为 B2、B1、C1。

### 工具

- Windows 与 PowerShell 7（`pwsh`）。
- 安路 TD 6.2.1；正式构建使用 `6.2.168.116` 工程版。
- ModelSim；已有验证环境为 ModelSim SE-64 10.6e。
- 将 ModelSim 的 `vlib`、`vlog`、`vsim` 加入 `PATH`。
- 仿真器件模型来自 TD 安装目录的 `sim_release/eg4/`。

## 快速开始

### 1. 打开工程目录

解压或复制后保持文件夹名称为 `132`，在该目录打开 PowerShell 7。脚本通过自身位置寻找源码，工程无需放在作者原始工作区路径中。

### 2. 配置 TD 路径

```powershell
# 按实际安装位置修改
$env:TD_HOME = 'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116'

# 确认 ModelSim 命令可用
Get-Command vlib, vlog, vsim
```

### 3. 校验代码包

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File ./scripts/validate.ps1
```

通过时输出 `132_IDENTITY_PASS` 与 `SUBMISSION_CLOSURE_PASS`，并检查静态文件哈希、71 项工程登记、65 项 Verilog 及版本身份。`-ExecutionPolicy Bypass` 仅作用于该次 PowerShell 进程。

### 4. 使用正式位流

根目录 `pic_sdram.bit` 为已确认固化的正式件，可通过开发板配套下载工具加载。使用配套 TF 媒体资源，连接 HDMI 显示与音响后上电运行。重新构建可按下一节操作。

## 构建与仿真

### 完整构建

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File ./scripts/build.ps1
```

也可显式指定工具目录：

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File ./scripts/build.ps1 `
    -TDHome 'D:/Anlogic/TD_6.2.1_Engineer_6.2.168.116' -Seed 276
```

入口先校验工程，再复制生产输入到独立快照，修正构建副本中的 TD 项目路径，执行综合、布局布线及资源/时序检查。默认结果位于：

```text
run_td/132_a1_04_seed276/
├── source_snapshot/  # 本次构建输入
├── source_manifest.json
├── phy.area          # 物理资源
├── route.qor         # 布线质量
├── timing.rpt        # 时序报告
└── pic_sdram.bit     # 新构建位流
```

同名输出目录已存在时脚本会停止，以免覆盖构建证据；再次构建前可将原结果移到其他目录。新输出不会自动替换根目录正式 bit。

### 仿真回归

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File ./scripts/simulate.ps1
```

入口执行维护基线，以及测试卡、装载意图、帮助页、四档专注、KEY2 / 轮播与减号字模专项。压缩向量在运行时自动展开，ModelSim 工作库和日志为生成产物。

本目录保留全部 192 份仿真 Verilog 源码及 69 份 gzip 向量。当前维护套件由入口脚本组织；其他历史实验测试保留用于源码追溯，部分引用早期实验资源。

### 验证范围

| 检查 | 已有结果 |
|---|---|
| 发布版本维护基线 | 55 组通过 |
| 提交目录重新检查 | 18 组基础检查、六类功能专项通过 |
| 四档专注显示 | 1,920,000 像素对照通过 |
| 帮助页显示 | 480,000 像素及 AV 对齐检查通过 |
| 工程完整性 | 71 项登记文件齐全，65 项 Verilog 身份校验通过 |
| 内部时序 | 六时钟域零违例 |

源码校验清单用于确认提交包完整性。自行修改文件后，需重新审查并更新 `docs/production_manifest.json` 中对应项的 SHA256；原清单用于正式版本校验。

## 交互操作

### 本地按键

| 按键 | 功能 |
|---|---|
| KEY2 | 播放 3 秒 48 kHz 采样测试音，显示全屏彩条 |
| KEY3 | 切换下一张图片，并进入手动模式 |
| KEY4 | 启动 1 秒自动轮播；再次单击回到手动模式 |

按键均为同步、消抖后的普通单击。KEY4 每次从本地启动轮播时设置为 1 秒，红外间隔编辑仍支持 01～99 秒。

### 红外遥控

| 按键 | 功能 |
|---|---|
| `0` | 全局复位 |
| `1` | 3 秒测试音与全屏彩条，结束恢复场景 |
| `2` | 帮助页 |
| `3` | 手动时进入轮播间隔设置；自动时停止轮播 |
| `4` | 环境亮度自动 / 手动控制 |
| `5` | 亮度 / 对比度参数选择 |
| `6` | 四档专注时长选择 |
| `7` | 五档音量调节 |
| `8`、`9` | 未分配 |
| `*` | 主题菜单或当前面板返回 |
| `#` | 主题音画启停 |
| `◀`、`▶` | 主题或专注选项切换 |
| `▲`、`▼` | 当前参数、轮播间隔调整 |
| `OK` | 选项确认 |

具体动作随当前界面模式执行。专注页提供 25 分钟、10 分钟、5 分钟与 15 秒体验；倒计时在场景与音频就绪后开始，结束提醒约 10 秒。

## 媒体资源

| 主题 | BMP 源尺寸 | 展示方式 |
|---|---|---|
| 晨光熹微 | 640×480 | 静态风景与音乐 |
| 雨巷微澜 | 800×600 | 背景、局部动画、诗词与音频可视化 |
| 夜窗流光 | 960×720 | 静态风景与音乐 |

三张背景统一适配为 800×600，保存在三个 SDRAM bank 中。图片采用配套 24-bit RGB 非压缩 BMP，音频与动画需要使用本工程配套的格式和文件组织。

**代码包与运行媒体分开。** 本目录包含综合所需的 RTL 初始化数据和仿真向量；TF 卡上的主题 BMP、WAV、开场及局部动画属于运行资源，需要另行准备。直接替换为任意文件名、尺寸或音频格式，不能视为与配套资源等价。

## 资源占用与时序

以下数据对应正式构建 `132_a1_04_seed276`。

| 资源 | 使用量 / 容量 | 占用率 |
|---|---:|---:|
| Slice | 9,532 / 9,800 | 97.27% |
| LUT | 18,792 / 19,600 | 95.88% |
| 寄存器 | 9,821 / 19,600 | 50.11% |
| BRAM9K | 64 / 64 | 100.00% |
| BRAM32K | 16 / 16 | 100.00% |
| DSP | 26 / 29 | 89.66% |
| PLL | 2 / 4 | 50.00% |
| GCLK | 2 / 16 | 12.50% |
| IO | 55 / 188 | 29.26% |

六时钟域时序检查零违例：**Setup 最小余量 +45 ps，Hold 最小余量 +36 ps**，内部 STA 覆盖率 99.99%。系统采用并行数据通路、定点运算、背景预缓存与共享媒体区复用完成音画展示。

## 版本与校验

| 项目 | 正式版本 |
|---|---|
| 工程 | 132 |
| 构建 | `132_a1_04_seed276` |
| UART 启动身份 | `32_a1_04 boot, bit=32A10004` |
| 根目录位流 | `pic_sdram.bit` |
| 命名副本 | `000/132_a1_04_seed276_F6D045B0.bit` |
| 固化确认日期 | 2026-11-01 |

两份正式位流内容一致，SHA256 为：

```text
F6D045B02566757A64E3A24744DB31A1977D4554E36E3BD781DC02684CFB4BBE
```

可手动检查：

```powershell
Get-FileHash ./pic_sdram.bit -Algorithm SHA256
Get-FileHash ./000/132_a1_04_seed276_F6D045B0.bit -Algorithm SHA256
```

## 常见问题

<details>
<summary>为什么保留 _script_logs 文件夹？</summary>

该目录包含实际构建、身份校验、发布策略及仿真辅助脚本，公共入口会调用它，不是可直接移除的日志缓存。

</details>

<details>
<summary>为什么不附带 ModelSim 工作库和 TD 布局数据库？</summary>

这些文件可由源码、IP、约束及脚本重新生成。提交目录保留构建输入、仿真源码与压缩向量，减少上传体积。

</details>

<details>
<summary>提示生产文件哈希不匹配怎么办？</summary>

先确认文件是否被编辑、换行格式是否被转换，以及是否混用了其他版本。正式提交包以当前清单为准；修改后的开发版本应重新核对文件并维护清单。

</details>

<details>
<summary>找不到 TD 或 ModelSim 怎么办？</summary>

设置正确的 TD_HOME，并确认 Get-Command vlib, vlog, vsim 能找到本机安装。代码包不包含商业工具安装程序或授权文件。

</details>

<details>
<summary>是否需要额外 MCU 或 PC 在线处理？</summary>

不需要。PC 负责离线素材准备与开发，运行时的媒体处理、交互和传感器控制在 FPGA 内完成。

</details>
