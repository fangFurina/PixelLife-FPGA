`timescale 1ns/1ps
/*********************************************************************
 * sd_card_bmp -- TF 卡存储子系统装配(54-A1 起瘦身)
 * [54-A2] SD 读总线 3 路 mux 与 scan_start/aud_bus_ready 允许线收编进
 *   src/sd_card/sd_read_arbiter.v 单实例(表达式逐字迁出, 纯组合逐拍等价)。
 * [54-A1] 控制层整体拆出至 src/control/media_player_control.v:
 *   轮播毫秒时基 / 手动自动模式 / 48-S1 恢复策略 / 52-D3 观测仪 /
 *   51-F2 计时门控寄存器 / SW3 消抖 全部迁走(逐字, 语义不变)。
 *   本模块只剩存储子系统装配: wav_scan + wav_stream_player + bmp_read +
 *   sd_card_top + 写侧缩放接线 + SD 读总线 3 路优先 mux。
 *   新接口: next_req/reload_req(控制层请求, 直通 bmp_read),
 *           reader_idle/scan_busy/load_error/dbg_skip_bmp(状态回读)。
 * 历史注释(时基/门控的根因记录)随代码迁至 media_player_control.v 文件头。
 * ---- 继承要点(原文保留) ----
 * P5a Step3 (30 工程): WAV 枚举 + 头扫描
 *  - bmp_read 目录枚举同步收集 .WAV 8.3 条目(≤4, 仅记录簇/大小);
 *  - 目录枚举结束(dir_enum_done)后 wav_scan 独占 SD 读总线, 逐曲读文件头
 *    (≤2 扇区=1024 字节窗口)喂 wav_parse 校验(48k/16bit/2ch PCM), 通过者记录
 *    {t_base 首数据扇区, t_words 数据字数, t_skip 扇区内起始字节偏移};
 *    校验败(采样率/位深/截断/非 RIFF)=跳过不入列; 完成后 wav_scan_done=1;
 *  - enum_hold = ~scan_done: 拦住 bmp_read 首次图片加载于 ST_HOLD(总线独占,
 *    先扫后读, 无冲突; 兼容纯 WAV 卡的反复枚举循环——仅首轮扫描一次);
 *  - SD 读总线 mux: scan_active ? wav_scan : bmp_read, 响应线广播双方;
 * 38 D09-S1: WAV 流式播放(不落 SDRAM, wsp 自带 2048x32 环形缓冲);
 *   SD 读总线 mux 从 2 路(scan/bmp)扩为 3 路: wav_scan > audio > bmp_read。
 * 48-S1/S2: bmp_error/bmp_trunc 直通口(top -> error_collect 0x11/0x04)。
 * 58-S4: wav_scan 头扫描移交 fat32_file_streamer(58-S3 货架转正) —— scan 通道
 *   请求源改为 u_streamer 的 sector_req/lba(仲裁器不动), 扇区服务层 u_svc 契约
 *   口转正(58-S1 起悬空), wav_scan 改握文件流握手(ws_* 与 fs_* 口)。
 * 59-S5: bmp_read 数据遍移交 streamer(方案卡 §二) —— bmp_read 摘 sd_sec_* 与 mnt_*
 *   口改 st_* 八口; **owner 仲裁**(IDLE/WAV/BMP 三态寄存器, 仅 !file_busy 时
 *   切换, 方案卡条目 7)统一路由两消费者的 start/参数/abort; 字节流/done/busy
 *   广播两消费者(各按自身状态过滤); 仲裁器 bmp 通道显式 tie 1'b0(条目 8,
 *   通道摘除另立件)。streamer 自此 = 数据通路唯一 FAT 链遍历(wsp 例外已登记)。
 *********************************************************************/
module sd_card_bmp #(parameter RAIN_AUDIO_LOOP=0, parameter FOUR_BANK=0, parameter BANK_COUNT=4, parameter COMPACT_TABLE=0, parameter NIGHT_LOAD=0, parameter MEDIA_THEME_SWAP12=0, parameter CANONICAL_THEME=0)(
  input wire clk,input wire rst,
  input wire next_req,                         // 54-A1: 控制层切图请求(1 拍脉冲, 原为内部生成)
  input wire reload_req,                       // 54-A1: 控制层原地重读请求(恢复环, 原为内部生成)
  output wire reader_idle,                     // 54-A1: bmp_read 空闲(=ready, 控制层门控/观测消费)
  output wire scan_busy,                       // 54-A1: wav_scan 占用 SD 读总线(控制层门控)
  output wire load_error,                      // 54-A1: bmp_read 失败 1 拍脉冲(控制层恢复环输入)
  output wire [3:0] dbg_skip_bmp,              // 54-A1: bmp_read 连续跳图计数(D3 覆盖 mux 旁路输入)
  output wire [3:0] state_code,
  output wire write_req,input wire write_req_ack,
  output wire write_en,output wire [31:0] write_data,
  output wire SD_nCS,output wire SD_DCLK,output wire SD_MOSI,input wire SD_MISO,
  output wire [3:0] image_count,output wire [3:0] image_index,
  output wire [15:0] img_width,output wire [15:0] img_height,
  output wire [4:0] dbg_state,
  output wire [2:0] bmp_error,                 // 48-S1/S2: bmp_read 错误码直通(error_collect 0x11)
  output wire bmp_trunc,                       // 48-S2: 完成时像素不足哨兵直通(0x04)
  // 54-A3: 装载事件契约 toggle 直通(bmp_read -> top, 2FF+XOR 后喂转场/提交/开机)
  output wire load_req_toggle,
  output wire load_done_toggle,
  output wire busy,
  output wire [2:0] wav_count,                 // P5a Step3: 校验通过的 WAV 曲数(0..4)
  output wire wav_scan_done,                   // P5a Step3: WAV 头扫描完成(含 0 曲卡)
  // ---- 38 D09-S1: TF 卡 WAV 播放器(输入来自 top 的音频模式三键) ----
  input  wire        aud_mode_audio,           // SW1 消抖电平(1=音频模式)
  input  wire        aud_play_toggle,          // 播放/停止电平(KEY4 翻转)
  input  wire        aud_track_next,           // 换曲脉冲(顶层已拉宽到 8 个 clk)
  input  wire        aud_track_prev,           // 92-a3: 上一曲脉冲(音频模式 IR LEFT; 同上拉宽)
  input  wire        aud_fifo_afull,           // 音频异步 FIFO 写侧近满(顶层 audio_fifo_cdc)
  output wire [31:0] aud_buf_data,             // 帧 {R[15:0],L[15:0]} -> 异步 FIFO 写口
  output wire        aud_buf_wr,
  output wire        aud_busy,                 // 音频独占 SD 读总线(3 路 mux 的中间优先)
  output wire [2:0]  aud_state,
  output wire [2:0]  aud_track,
  output wire [31:0] aud_frames,
  output wire [7:0]  aud_err,
  // ---- 54-A6-S1: fss(第 4 总线消费者, 只观测不消费)的观测出口 -> top -> 串口 MNT= ----
  output wire        fss_mnt_ok,               // 挂载成功(收口后保持)
  output wire [7:0]  fss_mnt_err,              // 0=无 1=BPB 2=空 3=WD 4=中止 5=环守卫
  output wire [4:0]  fss_tbl_count,            // 条目表深度(与 bmp/wav 枚举数对照)
  output wire        wav_scan_guard,           // 54-A6-S0: wav_scan 目录链环守卫命中过
  input wire bank_load_start,
  input wire [1:0] bank_load_index,
  input wire bank_load_abort,
  output wire bank_source_done,
  // ---- 75-a2: 主题绑定直通(bmp_read/wav_scan 枚举产物, sd 域准静态) ----
  output wire [3:0] theme_img_found,
  output wire [3:0] theme_img_dup,
  output wire [1:0] theme_bank0, output wire [1:0] theme_bank1,
  output wire [1:0] theme_bank2, output wire [1:0] theme_bank3,
  output wire [2:0] bank_theme0, output wire [2:0] bank_theme1,
  output wire [2:0] bank_theme2, output wire [2:0] bank_theme3,
  output wire [3:0] theme_audio_valid,
  output wire [3:0] theme_dup,
  output wire [1:0] theme_slot0, output wire [1:0] theme_slot1,
  output wire [1:0] theme_slot2, output wire [1:0] theme_slot3,
  // ---- 75-a2: 主题音频控制(theme_player -> wav_stream_player) ----
  input wire rain_loop_enable,
  input  wire        theme_play,
  input  wire [1:0]  theme_track,
  input  wire        theme_track_load,
  input  wire        theme_track_sel_valid,
  input  wire [1:0]  theme_track_sel,
  output wire        aud_eot,
  input wire anim_command_toggle,anim_cancel_toggle,anim_can_start,
  input wire anim_auto_arm,anim_transition_busy,
  input wire [1:0] anim_theme,input wire anim_theme_valid,anim_in_menu,
  input wire anim_bridge_ack,anim_bridge_done,anim_fifo_full,
  output wire anim_bridge_req,anim_bridge_we,
  output wire [31:0] anim_bridge_data,
  output wire anim_busy,anim_cache_valid,
  output wire [1:0] anim_cache_theme,   // 86-a1
  output wire [19:0] anim_write_words,  // 86-a1
  output wire anim_bridge_owner,        // 86-a1-02: 写桥所有权窗口(顶层写 mux 消费)
  output wire [3:0] anim_state,output wire [7:0] anim_error,
  output wire [19:0] anim_words
);
  wire reader_ready;
  assign reader_idle = reader_ready;

  wire sd_sec_read,sd_sec_read_data_valid,sd_sec_read_end,sd_init_done;
  // [变体 E] wav_scan 互连线网(声明提前防隐式线网, 项目惯例)
  // 54-A6-S2: 挂载参数单源 = fss(bmp_read 自带挂载已删)。bpb_* 线名保留
  // (wav_scan/wsp 的端口名不动), 驱动源改 fss 的 mnt_* 出口。
  wire [31:0] bpb_data_lba, bpb_fat_lba, bpb_root_clus;
  wire [2:0]  bpb_spc_shift;
  wire        scan_busy_w, scan_done_w;
  // 58-S4: 头扫描流化互连(wav_scan <-> u_streamer 握手; 声明提前防隐式线网)
  wire        ws_start_w, ws_abort_w, fs_valid_w, fs_done_w, fs_busy_w;
  wire [31:0] ws_cluster_w, ws_size_w;
  wire [7:0]  fs_byte_w;
  // 59-S5: bmp_read -> streamer 供给契约(经 owner 仲裁, 见下)
  wire        b_st_start_w, b_st_abort_w;
  wire [31:0] b_st_cluster_w, b_st_size_w;
  // 59-S5: owner 仲裁(方案卡条目 7) —— 文件流口两消费者分时的显式单点记录。
  //   IDLE --(ws_start)--> WAV --(!fs_busy)--> IDLE
  //   IDLE --(b_st_start)-> BMP --(!fs_busy)--> IDLE
  //   流在飞(fs_busy)期间 owner 保持; 起流拍(owner 尚 IDLE)按请求方路由。
  //   两消费者各自另有 !fs_busy 起流门(bmp ST_PRE / wav S_TRK_WAIT), 本仲裁为
  //   显式护栏 + 参数/abort 路由依据(替代"时间不相交"的注释性假设)。
  wire        fss_busy_w;                            // 59-S5: 前置声明(owner 仲裁 gate 用)
  wire        aud_busy_w,svc_busy_w;
  localparam [1:0] OWN_IDLE=2'd0, OWN_WAV=2'd1, OWN_BMP=2'd2, OWN_ANIM=2'd3;
  reg  [1:0] fs_owner;
  wire       fs_req_wav = ws_start_w;
  // 59-S5: BMP 启流在 wav 扫描窗/fss 窗内被 owner 拒绝(保持到受理的 start 会
  // 在窗关后自动重发, 无损) —— 装载与扫描的窗口互斥原由控制层门控保证, 此处
  // 收口为单点; 否则交错流会令当轮 wav 重扫计数丢失(owner TB S2 实证)。
  wire       fs_req_bmp = b_st_start_w & !ws_start_w & !scan_busy_w & !fss_busy_w;   // fss_busy_w 前置声明见下
  wire       route_wav  = (fs_owner==OWN_WAV) | (fs_req_wav & (fs_owner==OWN_IDLE));
  wire       route_bmp  = (fs_owner==OWN_BMP) | (fs_req_bmp & (fs_owner==OWN_IDLE));
  wire a_start,a_abort;
  wire [31:0] a_cluster,a_size;
  wire [4:0] a_tbl_addr;
  wire a_tbl_read;
  wire fs_req_anim=NIGHT_LOAD && a_start && !fs_req_wav && !fs_req_bmp &&
                   !scan_busy_w && !fss_busy_w && !aud_busy_w && !svc_busy_w;
  wire route_anim=(fs_owner==OWN_ANIM) || (fs_req_anim && fs_owner==OWN_IDLE);
  wire fs_start_w=(route_wav && ws_start_w) || (route_bmp && b_st_start_w) || (route_anim && a_start);
  wire [31:0] fs_cluster_w=route_anim ? a_cluster : route_wav ? ws_cluster_w : b_st_cluster_w;
  wire [31:0] fs_size_w=route_anim ? a_size : route_wav ? ws_size_w : b_st_size_w;
  wire fs_abort_w=(route_wav && ws_abort_w) || (route_bmp && b_st_abort_w) || (route_anim && a_abort);
  wire [7:0] stream_error;
  // 出口分发(方案卡条目 7 的 demux 半边): 字节流/done 按 owner 标签分发,
  // 防两窗口交错时消费者吃到对方字节(响应广播架构下 owner 是唯一标签);
  // busy 保持广播(两侧起流门都要观测)。owner==IDLE 时无人收流, 全 0。
  wire       wav_sel = (fs_owner == OWN_WAV);
  wire       bmp_sel = (fs_owner == OWN_BMP);
  wire       wav_valid_w = fs_valid_w & wav_sel;
  wire       wav_done_w  = fs_done_w  & wav_sel;
  wire       bmp_valid_w = fs_valid_w & bmp_sel;
  wire       bmp_done_w  = fs_done_w  & bmp_sel;
  // 58-S4: streamer 扇区请求直进仲裁器 scan 通道(替代旧 wav_scan 自持窗口读)
  wire        str_req_w;
  wire [31:0] str_lba_w;
  // 58-S4: 扇区服务层契约口转正(58-S1 起悬空, 首个消费者 = u_streamer)
  wire        svc_valid_w, svc_done_w;
  wire [7:0]  svc_byte_w, svc_err_w;
  wire [8:0]  svc_bidx_w;
  wire [31:0] t_base0,t_base1,t_base2,t_base3;
  wire [31:0] t_words0,t_words1,t_words2,t_words3;
  wire [8:0]  t_skip0,t_skip1,t_skip2,t_skip3;
  wire scan_start;                                   // 54-A2: 允许线收编进仲裁器(逐拍等价)
  wire [31:0] sd_sec_read_addr;
  wire [7:0] sd_sec_read_data;
  wire bmp_wr; wire [23:0] bmp_rgb;
  wire scale_en; wire [31:0] scale_data;
  // 38 D09-S1: 播放器互连(声明提前防隐式线网, 项目惯例)
  wire        aud_sd_read_w;
  wire [31:0] aud_sd_addr_w;
  wire        aud_bus_ready;                         // 54-A2: 同上
  // 54-A6-S1: fss(第 4 消费者)互连(声明提前防隐式线网, 项目惯例)
  wire        fss_sd_read_w, fss_tbl_done_w, fss_start;   // fss_busy_w 前置声明已上移(owner 仲裁用)
  wire [31:0] fss_sd_addr_w;
  // 54-A6-S2: fss 挂载参数/条目表互连(bmp_read 与 wav/wsp 的单源)
  wire [31:0] fss_data_lba, fss_fat_lba, fss_root_clus;
  wire [2:0]  fss_spc_shift;
  wire [7:0]   fss_spc;
  wire [4:0]   fss_tbl_addr;
  wire [127:0] fss_tbl_rdata;
  wire         fss_tbl_valid;
  wire [2:0]   fss_tbl_tid;      // 75-a2: 主题号伴随口(fss 进表时算好)
  wire         bmp_enum_wait;
  reg  wr_req_d;

  generate if(NIGHT_LOAD)begin: night_loader
    night_package_loader loader(.clk(clk),.rst(rst),.sd_ready(sd_init_done),
      .can_start(anim_can_start && reader_ready && !scan_busy_w && !fss_busy_w &&
                 !aud_busy_w && !svc_busy_w && !fs_busy_w),
      .command_toggle(anim_command_toggle),.cancel_toggle(anim_cancel_toggle),
      .auto_arm(anim_auto_arm),.transition_busy(anim_transition_busy),
      .target_theme(anim_theme),.target_valid(anim_theme_valid),.in_menu(anim_in_menu),
      .tbl_addr(a_tbl_addr),.tbl_read(a_tbl_read),.tbl_count(fss_tbl_count),
      .tbl_valid(fss_tbl_valid && !scan_busy_w && !fss_busy_w),
      .tbl_row(fss_tbl_rdata),.tbl_theme(fss_tbl_tid),
      .fs_start(a_start),.fs_cluster(a_cluster),.fs_size(a_size),.fs_abort(a_abort),
      .fs_busy(fs_busy_w && fs_owner==OWN_ANIM),.fs_valid(fs_valid_w && fs_owner==OWN_ANIM),
      .fs_done(fs_done_w && fs_owner==OWN_ANIM),.fs_byte(fs_byte_w),.fs_error(stream_error),
      .bridge_req(anim_bridge_req),.bridge_we(anim_bridge_we),.bridge_data(anim_bridge_data),
      .bridge_ack(anim_bridge_ack),.bridge_done_toggle(anim_bridge_done),.fifo_full(anim_fifo_full),
      .busy(anim_busy),.cache_valid(anim_cache_valid),.cache_theme(anim_cache_theme),
      .write_words(anim_write_words),.bridge_owner(anim_bridge_owner),.report_state(anim_state),
      .error(anim_error),.words_written(anim_words));
  end else begin: no_night_loader
    assign a_start=0;assign a_abort=0;assign a_cluster=0;assign a_size=0;assign a_tbl_addr=0;assign a_tbl_read=0;
    assign anim_bridge_req=0;assign anim_bridge_we=0;assign anim_bridge_data=0;
    assign anim_busy=0;assign anim_cache_valid=0;assign anim_state=0;assign anim_error=0;assign anim_words=0;
  end endgenerate


  // busy 观测口径保留(串口/转场/提交点消费); 计时门控的寄存切割版本在
  // media_player_control(51-F2)。bus mux 本步不动(A2 收编)。
  assign busy=~reader_ready;
  // 54-A6-S1: scan_busy 出口并入 fss 独占窗口 —— 控制层照 wav_scan 的既有
  // 时序门控暂停轮播, = fss 窗口内 bmp 不起载(独占窗口协议的 bmp 侧闭合)。
  assign scan_busy = scan_busy_w | fss_busy_w;

  // write-side nearest-neighbour scale -> fixed 800x600 canvas, runtime source
  // size (E3): bmp_read latches img_width/img_height from the BMP header before
  // write_req rises, so both are stable when fstart fires one cycle later.
  // 800x600 -> 1:1 pass-through, 640x480 -> 5/4 upscale (bit-identical to the
  // old hard-coded version).  img_* are 16-bit, values <=800 fit the 10-bit port.
  always @(posedge clk or posedge rst) begin
    if (rst) wr_req_d<=1'b0; else wr_req_d<=write_req;
  end
  wire fstart = write_req & ~wr_req_d;
  nn_scale_write #(
    .W_SRC(10),.H_SRC(10),.TGT_W(800),.TGT_H(600),
    .BL_ONLY(1),                       // 89-A3 L1: 生产只编双线性, NN 分支编译期裁除(默认 0 供历史 TB)
    .WRAP_MAX(2)                       // 90-A1 c2: tgt 恒 800/600 且 src<=1023(头过滤) => 回绕<=2 全范围可证
  ) u_scale(
    .clk(clk),.rst(rst | (FOUR_BANK && bank_load_abort)),
    .fstart(fstart),
    .src_w(img_width[9:0]),.src_h(img_height[9:0]),
    .tgt_w(11'd800),.tgt_h(11'd600),        // 62-A1: 目标尺寸运行时化, 本步恒全屏; A3 接 400x300 格位
    .bl_en(1'b1),                      // P5a Step1: 缩放档位摘除, 恒双线性(常 1); NN RTL 保留停用
    .src_en(bmp_wr),.src_px(bmp_rgb),
    .out_en(scale_en),.out_data(scale_data)
  );
  assign write_en=scale_en;
  assign write_data=scale_data;

  // ---- P5a Step3[变体 E]: 自包含 WAV 枚举+扫描 (wav_scan.v) ----
  // bmp_read 已回 29 原样(仅 +4 根 BPB 纯 wire 直通口), 全部 WAV 逻辑(目录走查/
  // 条目收集/FAT 链/头扫描)收进 wav_scan —— 规避 bmp_read 模块内新增收集逻辑的
  // TD 6.2.1 综合错乱家族(开发03 同款画像, 详见 wav_scan.v 文件头)。
  // 58-S2: 目录走查已摘除, 改吃 fss 条目表(存储域目录走查唯一份 = fss)。
  // 表读口与 bmp_read 分时复用: bmp_read 仅在枚举态(dbg_state 0/2)碰表且彼时
  // wav_scan 必未启动(其 start 需 reader_ready), 时间不相交 —— mux 给枚举态优先。
  // wav_scan_guard 观测口随目录链摘除失效, 恒 0(环防护归 fss 侧 FLOOP, 见 wav_scan.v)。
  wire [4:0] tbl_addr_wav;
  wire [4:0] tbl_addr_bmp;
  // wav_scan owns the shared table port for its whole scan window. The old
  // dbg_state-based mux could leave wav_scan reading bmp_read's address.
  assign fss_tbl_addr = scan_busy_w ? tbl_addr_wav : (a_tbl_read ? a_tbl_addr : tbl_addr_bmp);
  // 58-S4: 头扫描移交 streamer —— wav_scan 只握窗口(scan_busy)与文件流握手,
  // 扇区请求全部来自 u_streamer(sector_req/lba 直进下方 u_arb scan 通道)。
  wav_scan #(.MAX_TRACKS(4),.TABLE_SYNC(COMPACT_TABLE)) u_wavscan(
    .clk(clk), .rst(rst),
    .start(scan_start), .sd_init_done(sd_init_done),
    .scan_busy(scan_busy_w),
    .bpb_data_lba(bpb_data_lba), .bpb_spc_shift(bpb_spc_shift),
    .ws_start(ws_start_w), .ws_cluster(ws_cluster_w),
    .ws_size(ws_size_w), .ws_abort(ws_abort_w),
    .fs_valid(wav_valid_w), .fs_byte(fs_byte_w),
    .fs_done(wav_done_w), .fs_busy(fs_busy_w),
    .tbl_done(fss_tbl_done_w && fss_mnt_ok),
    .tbl_count(fss_tbl_count),
    .tbl_addr(tbl_addr_wav),
    .tbl_rdata(fss_tbl_rdata),
    .tbl_tid(fss_tbl_tid),.tbl_rvalid(fss_tbl_valid),
    .wav_count(wav_count),
    .t_base0(t_base0),.t_base1(t_base1),.t_base2(t_base2),.t_base3(t_base3),
    .t_words0(t_words0),.t_words1(t_words1),.t_words2(t_words2),.t_words3(t_words3),
    .t_skip0(t_skip0),.t_skip1(t_skip1),.t_skip2(t_skip2),.t_skip3(t_skip3),
    .theme_audio_valid(theme_audio_valid),.theme_dup(theme_dup),
    .theme_slot0(theme_slot0),.theme_slot1(theme_slot1),
    .theme_slot2(theme_slot2),.theme_slot3(theme_slot3),
    .scan_done(scan_done_w) );
  assign wav_scan_done = scan_done_w;
  assign wav_scan_guard = 1'b0;
  // ---- 58-S4 转正 / 59-S5 双消费者: fat32_file_streamer(数据通路唯一 FAT 链遍历) ----
  // 文件描述经 owner 仲裁路由(wav = 表枚举产物 wcl/wsz; bmp = 表枚举产物
  // cluster/size); 扇区契约 = u_svc 转正出口; 扇区请求直进 u_arb scan 通道
  // (仲裁器不动); fs_error/file_byte_offset 本层不消费(错误面 = 消费者按
  // st_done 隐含失败处理, S6 再直通 error_collect)。契约与错误码表见模块文件头。
  fat32_file_streamer u_streamer(
    .clk(clk), .rst(rst),
    .file_start(fs_start_w), .first_cluster(fs_cluster_w),
    .file_size(fs_size_w), .file_abort(fs_abort_w),
    .spc_shift(fss_spc_shift), .fat_lba(fss_fat_lba), .data_lba(fss_data_lba),
    .sector_busy(svc_busy_w), .sector_req(str_req_w), .sector_lba(str_lba_w),
    .sector_valid(svc_valid_w), .sector_byte(svc_byte_w), .sector_done(svc_done_w),
    .sector_byte_index(svc_bidx_w), .sector_error(svc_err_w),
    .file_busy(fs_busy_w), .file_done(fs_done_w), .file_valid(fs_valid_w),
    .file_byte(fs_byte_w),
    .file_byte_offset(), .fs_error(stream_error)
  );
  // owner 状态迁移(方案卡条目 7): 仅 !file_busy 时切换; 在飞期间保持 ——
  // abort 收口无 done 脉冲, "busy 落"即episode结束(自然/abort/错误三路统一)。
  // 流错误经 ST_FINISH 也出 done, 与 !fs_busy 同拍收口, 两路迁移条件覆盖一致。
  always @(posedge clk or posedge rst) begin
    if (rst) fs_owner <= OWN_IDLE;
    else if (!fs_busy_w) begin
      if (fs_req_wav)      fs_owner <= OWN_WAV;
      else if (fs_req_bmp) fs_owner <= OWN_BMP;
      else if (fs_req_anim) fs_owner <= OWN_ANIM;
      else                 fs_owner <= OWN_IDLE;
    end
  end

  // ---- 38 D09-S1: WAV 流式播放器(不落 SDRAM, 缓冲全在 BRAM/ERAM) ----
  wav_stream_player #(.RAIN_LOOP(RAIN_AUDIO_LOOP)) u_wsp(
    .clk(clk), .rst(rst),
    // A stopped WAV can still have a physical sector in flight. Start the
    // next track only after its tail has drained from the broadcast bus.
    .sd_init_done(sd_init_done), .bus_ready(aud_bus_ready && !svc_busy_w),
    .mode_audio(aud_mode_audio), .play_toggle(aud_play_toggle), .track_next(aud_track_next), .track_prev(aud_track_prev),
    .loop_enable(rain_loop_enable),.theme_play(theme_play), .theme_track(theme_track),
    .theme_track_load(theme_track_load),
    .theme_track_sel_valid(theme_track_sel_valid), .theme_track_sel(theme_track_sel),
    .aud_eot(aud_eot),
    .wav_count(wav_count),
    .t_base0(t_base0),.t_base1(t_base1),.t_base2(t_base2),.t_base3(t_base3),
    .t_words0(t_words0),.t_words1(t_words1),.t_words2(t_words2),.t_words3(t_words3),
    .t_skip0(t_skip0),.t_skip1(t_skip1),.t_skip2(t_skip2),.t_skip3(t_skip3),
    .bpb_data_lba(bpb_data_lba), .bpb_fat_lba(bpb_fat_lba), .bpb_spc_shift(bpb_spc_shift),
    .aud_busy(aud_busy_w), .aud_sd_read(aud_sd_read_w), .aud_sd_addr(aud_sd_addr_w),
    .sd_sec_read_data_valid(sd_sec_read_data_valid),
    .sd_sec_read_data(sd_sec_read_data),
    .sd_sec_read_end(sd_sec_read_end),
    .buf_wr_data(aud_buf_data), .buf_wr_en(aud_buf_wr), .fifo_afull(aud_fifo_afull),
    .aud_state(aud_state), .aud_track(aud_track),
    .aud_frames(aud_frames), .aud_err(aud_err)
  );
  assign aud_busy = aud_busy_w;

  // SD 读总线: 54-A2 起 3 路优先 mux(scan > audio > bmp)与 scan_start/
  // aud_bus_ready 两根允许线收编进 sd_read_arbiter 单实例(表达式逐字迁出,
  // 纯组合逐拍等价; 扩展契约/独占窗口协议见仲裁器文件头)。
  // 59-S5(方案卡条目 8): bmp_read 摘总线口后 bmp 通道无请求源, 显式 tie 1'b0
  // (通道摘除另立件 —— 避免超额回收被误读为事故信号, 也避免夹带动 arbiter TB)。
  sd_read_arbiter u_arb(
    .clk                        (clk                   ),
    .rst                        (rst                   ),
    .sd_init_done               (sd_init_done          ),
    .reader_ready               (reader_ready          ),
    .scan_done                  (scan_done_w           ),
    // 59-S5: scan 通道窗口 = wav 扫描窗 ∪ streamer 在飞(fs_busy, 即 bmp 数据遍
    // 发生在扫描窗外)。bmp 通道已 tie 0(条目 8), 若不加 fs_busy, streamer 的
    // 扇区请求在扫描窗外会被 mux 掩掉(ACAR 集成 TB 首图头遍挂死实证)。
    .scan_busy                  (scan_busy_w | fs_busy_w),
    // 58-S4: scan 通道请求源 = u_streamer(wav_scan 窗口内唯一主设备;
    // wav_scan 自持读已随 S_TRK 段移交摘除, 仲裁器结构/优先级零改动)
    .scan_sd_read               (str_req_w             ),
    .scan_sd_addr               (str_lba_w             ),
    .aud_busy                   (aud_busy_w            ),
    .aud_sd_read                (aud_sd_read_w         ),
    .aud_sd_addr                (aud_sd_addr_w         ),
    // 59-S5(条目 8): bmp_read 摘总线口, 通道显式 tie(摘除另立件)
    .bmp_sd_read                (1'b0                  ),
    .bmp_sd_addr                (32'd0                 ),
    .fss_busy                   (fss_busy_w            ),
    .fss_sd_read                (fss_sd_read_w         ),
    .fss_sd_addr                (fss_sd_addr_w         ),
    .fss_tbl_done               (fss_tbl_done_w        ),
    .bmp_enum_wait              (bmp_enum_wait         ),
    .scan_start                 (scan_start            ),
    .aud_bus_ready              (aud_bus_ready         ),
    .fss_start                  (fss_start             ),
    .sd_sec_read                (sd_sec_read           ),
    .sd_sec_read_addr           (sd_sec_read_addr      )
  );

  // ---- 54-A6-S1: fss 转正(37 D04-S1 货架 -> 第 4 总线消费者, 只观测不消费) ----
  // 自带挂载(读 LBA0), 不吃 bmp_read 的 BPB 直通; 一次性扫描(fss_start 见仲裁器
  // 文件头); 结果只上报不消费 —— bmp_read/wav_scan 走查零改动, 两套并存自证。
  // 54-A6-S2 起 fss 升格为**挂载/枚举单源**: mnt_* 供 wav_scan/wsp(bpb_* 线),
  // 条目表供 bmp_read(其自带挂载+目录枚举已删)。
  fat32_volume_scanner #(
    .COMPACT_TABLE(COMPACT_TABLE),
    .MEDIA_THEME_SWAP12(MEDIA_THEME_SWAP12),
    .SCAN_EN                    (1                      ),
    .N_ENT                      (16                     ),
    .WD_CLKS                    (100000000              )
  ) u_fss(
    .clk(clk), .rst(rst),
    .start(fss_start), .sd_init_done(sd_init_done),
    .scan_busy(fss_busy_w),
    .scan_sd_read(fss_sd_read_w), .scan_sd_addr(fss_sd_addr_w),
    .sd_sec_read_data_valid(sd_sec_read_data_valid),
    .sd_sec_read_data(sd_sec_read_data),
    .sd_sec_read_end(sd_sec_read_end),
    .mnt_data_lba(fss_data_lba), .mnt_fat_lba(fss_fat_lba),
    .mnt_root_clus(fss_root_clus), .mnt_spc_shift(fss_spc_shift),
    .mnt_spc(fss_spc), .mnt_state(),
    .mnt_ok(fss_mnt_ok), .mnt_err(fss_mnt_err),
    .tbl_done(fss_tbl_done_w), .tbl_count(fss_tbl_count),
    .tbl_addr(fss_tbl_addr), .tbl_rdata(fss_tbl_rdata), .tbl_tid(fss_tbl_tid),.tbl_rvalid(fss_tbl_valid), .lfn_cnt()
  );

  // 54-A6-S2: bpb_* 线改由 fss 单源驱动(wav_scan/wsp 端口名不动)
  assign bpb_data_lba = fss_data_lba;
  assign bpb_fat_lba  = fss_fat_lba;
  assign bpb_root_clus= fss_root_clus;
  assign bpb_spc_shift= fss_spc_shift;

  bmp_read #(.TABLE_SYNC(COMPACT_TABLE),.STRICT_TYPES(COMPACT_TABLE),.N_IMG(FOUR_BANK ? BANK_COUNT : 4'd8),.CONTROLLED_LOAD(FOUR_BANK),.CANONICAL_THEME(CANONICAL_THEME)) u_bmp_read(
    .clk(clk),.rst(rst),.sd_init_done(sd_init_done),.next_req(next_req),
    .ready(reader_ready),.state_code(state_code),
    .image_count(image_count),.image_index(image_index),
    .img_width(img_width),.img_height(img_height),
    .dbg_state(dbg_state),.dbg_skip(dbg_skip_bmp),
    .write_req(write_req),.write_req_ack(write_req_ack),
    .bmp_data_wr_en(bmp_wr),.bmp_data(bmp_rgb),
    .reload_req(reload_req),.bmp_error(bmp_error),       // 48-S1: 恢复环机制口
    .load_error(load_error),.bmp_trunc(bmp_trunc),       // 48-S1/S2: 直通口
    .load_req_toggle(load_req_toggle),.load_done_toggle(load_done_toggle), // 54-A3: 事件契约
    // 56-S1-5.1(#5): tbl_done 门控 mnt_ok —— fss 异常收口(!sd_init_done 重初始化中止/
    // 挂载失败)时 tbl_done=1 但 mnt_ok=0 且 tbl_count=0, 开机好卡若撞上驱动重初始化
    // 会误报 CODE=0B 噪声; 门掉后 bmp_read 停在 ST_WAIT_TBL 等 fss 自动重扫
    // (!sd_init_done 复位 fss_ran -> 仲裁器必然重发 fss_start, 无死等)。
    // 真空卡(收口1, mnt_ok 已=1)不受影响, MNT= 字段仍报 mnt_err, 观测零损失。
    .tbl_done(fss_tbl_done_w && fss_mnt_ok),.tbl_count(fss_tbl_count),
    .tbl_addr(tbl_addr_bmp),.tbl_rdata(fss_tbl_rdata),.tbl_tid(fss_tbl_tid),.tbl_rvalid(fss_tbl_valid),
    .enum_wait(bmp_enum_wait),
    // 59-S5: 数据遍移交 streamer(mnt_*/sd_sec_* 口已随 FAT 链摘除; 字节流/
    // done/busy 广播, 消费方按自身状态过滤; start/参数/abort 经 owner 路由)
    .st_start(b_st_start_w),.st_cluster(b_st_cluster_w),
    .st_size(b_st_size_w),.st_abort(b_st_abort_w),
    .st_valid(bmp_valid_w),.st_byte(fs_byte_w),
    .st_done(bmp_done_w),.st_busy(fs_busy_w & bmp_sel),
    .load_select(bank_load_start),.load_select_index(bank_load_index),
    .load_abort(bank_load_abort),.source_done(bank_source_done),
    .theme_img_found(theme_img_found),.theme_img_dup(theme_img_dup),
    .theme_bank0(theme_bank0),.theme_bank1(theme_bank1),
    .theme_bank2(theme_bank2),.theme_bank3(theme_bank3),
    .bank_theme0(bank_theme0),.bank_theme1(bank_theme1),
    .bank_theme2(bank_theme2),.bank_theme3(bank_theme3));
    // 59-S6b: bmp_read 的起流受理判据(其 ST_PRE 的 st_start_hold 用 st_busy 卿收)
    //   改 owner 门控 —— 原全局 fs_busy 会让 **wav 侧的流**也把 bmp 未获受理的
    //   start 一起清掉(两消费者竞争时请求静默丢失, 请求/中止序列与驱动
    //   "请求保持到收口"契约错位 = CMD17 超时→全量重初始化的头号嫌疑)。
  // ---- 58-S1: 扇区服务层(只加不动) —— 插在仲裁器与驱动之间, req/addr 组合直通,
  // 既有四消费者的 req/addr/响应广播路径逐位不变(契约四条见 sd_sector_service.v
  // 文件头)。58-S4: 契约口转正, 首个消费者 = u_streamer(wav 头扫描)。
  wire       sd_sec_read_drv;
  wire [31:0] sd_sec_read_addr_drv;
  sd_sector_service #(.WD_LIMIT(27'd100_000_000)) u_svc(
    .clk(clk),.rst(rst),
    .arb_req(sd_sec_read),.arb_addr(sd_sec_read_addr),
    .sd_sec_read(sd_sec_read_drv),.sd_sec_read_addr(sd_sec_read_addr_drv),
    .sd_init_done(sd_init_done),
    .sd_sec_read_data_valid(sd_sec_read_data_valid),
    .sd_sec_read_data(sd_sec_read_data),
    .sd_sec_read_end(sd_sec_read_end),
    .sector_valid(svc_valid_w),.sector_byte(svc_byte_w),.sector_done(svc_done_w),
    .sector_byte_index(svc_bidx_w),.sector_busy(svc_busy_w),.sector_error(svc_err_w));
  sd_card_top u_sd(
    .clk(clk),.rst(rst),.SD_nCS(SD_nCS),.SD_DCLK(SD_DCLK),.SD_MOSI(SD_MOSI),.SD_MISO(SD_MISO),
    .sd_init_done(sd_init_done),.sd_sec_read(sd_sec_read_drv),.sd_sec_read_addr(sd_sec_read_addr_drv),
    .sd_sec_read_data(sd_sec_read_data),.sd_sec_read_data_valid(sd_sec_read_data_valid),
    .sd_sec_read_end(sd_sec_read_end),
    .sd_sec_write(1'b0),.sd_sec_write_addr(32'd0),.sd_sec_write_data(),
    .sd_sec_write_data_req(),.sd_sec_write_end());
endmodule
