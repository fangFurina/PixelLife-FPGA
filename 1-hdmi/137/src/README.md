# src — RTL 源码（主 `pic_sdram.al` 登记现役 65 条顶格）

顶层 `top.v` 拉总，全局基础件与顶层同留根，其余按功能域分目录（2026-09-23 归类定版，根层 21 个散件已入域）：

| 目录/文件 | 职责 |
|---|---|
| `top.v` | 顶层连线（65 条登记链尾，改后必查层级表全链在位） |
| `reset_sync.v` | 全局复位同步器（各时钟域共用基础件，留根） |
| `video/` | 视频时序与帧缓存通路：`video_define` / `video_timing_data` / `video_delay`、`frame_read_write` + `frame_fifo_write/read`（SDRAM 帧桥三件）、`tmds_serializer`（TMDS 串化）、`color_bar`（时序发生器/测试源） |
| `image/` | 图像装载与缩放：`bmp_read`（FAT 走查器，62 期区间判据/真头互证）、`bmp24_decoder`（纯解码器，8 错误码货架）、`nn_scale_write`（62-A1 写侧流式缩放引擎） |
| `sd_card/` | SD 卡域：SPI 主控、CMD、扇区读写、**四主设备读仲裁**（`sd_read_arbiter`）、`sd_card_bmp`（存储子系统装配） |
| `sdram/` | SDRAM 域（`enc_file/` = 官方加密核 sdr_as_ram 等，行为即契约不可复刻） |
| `fs/` | FAT32 卷扫描（`fat32_volume_scanner`） |
| `display/` | 显示管线：`media_video_pipeline` 集成层、`bright_contrast` + `gamma_rom`（E4 调亮）、频谱/波形/带能量三层、`disp_state_track` |
| `hdmi_audio/` | HDMI TMDS 通道、包组装、音频 info frame / sample packet、测试音 |
| `audio/` | 音频三源架构：源 mux、CDC FIFO、WAV 流播放、`wav_scan`/`wav_parse`（枚举+头解析）、淡入淡出、blip 音效 |
| `osd/` | 两层链式 OSD：字库 ROM、状态条第二行（`osd_info`）、字幕 |
| `boot/` | 开机开场动画（`boot_intro` + `logo_rom`） |
| `io/` | 对外 IO：`key_input`/`key_route`/`ax_debounce`（按键三件）、`seg_scan`/`seg_decoder`/`seg_mux_mode`（数码管三件）、UART 收发/状态上报、红外 NEC 解码、波特率节拍、周期配置 |
| `control/` | 媒体播放控制（轮播/暂停/模式） |
| `transition/` | 转场引擎：`transition_ctrl`、`av_blend`、`grid_mask` |
| `recovery/` | `error_collect` — 全错误码汇聚 |

> ⚠ `.al` 登记 65 条顶格：新增 `.v` 前必须先摘旧腾位（54-A1 实测 66 条必 coredump）。
> ⚠ `font_rom*.v` / `logo_rom.v` / `gamma_rom.v` 为**生成件**（生成器在旧工程 `_script_logs/font_gen/`，本工程无），勿手改。
> ⚠ 路径映射：根层散件归域的 21 条 `src/旧 → src/新` 映射在 `../sim/src_path_map.sed`（重放回归日志命令行时先过一遍）。
