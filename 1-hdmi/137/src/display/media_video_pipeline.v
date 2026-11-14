`timescale 1ns/1ps
/*********************************************************************
 * media_video_pipeline -- 显示链集成层(54-A4, 讲义 integration 层对位)
 * 自 top.v 整体收拢(逐字迁出, 单 video_clk 域):
 *   video_timing_data -> video_delay -> transition_ctrl -> av_blend ->
 *   grid_mask -> bright_contrast -> osd_subtitle -> osd_info ->
 *   audio_band_energy -> audio_spectrum -> audio_wave_line -> boot_intro mux
 *   + 五组跨域 2FF(sw/bc_v 档位) + spec_en/sub_en/blend_alpha 使能 mux
 *   + disp_region 乒乓寄存器 + 开机判据 FSM(wrote_seen/boot_pic_ready)。
 * **留在 top**(本模块刻意不收): frame_read_write/sdram(memory 层)、读/写基址
 *   数学(REGION_A/B 双域胶水, tb_region_invariant 看护)、hdmi_av_encoder/
 *   tmds_serializer(HDMI 物理)、hdmi_audio_bridge、PLL/复位树。
 * 迁移纪律: 各例化语句/寄存器/连线名与 top 原文逐字一致, 仅模块边界用
 *   桥接 assign(video_read_* <-> read_* 端口)。内部重构自由度自此属于
 *   显示链: 今后新增/调整显示功能改本模块, top 不动。
 * 协议依赖: load_active_v(54-A3 契约电平)喂开机判据 —— 不再偷看 busy/state_code。
 *********************************************************************/
module media_video_pipeline #(
    parameter SPECTRUM_EN = 1   // 39 D14-S1: 0 = control bit (spectrum folded)
)(
    input  wire        video_clk,
    input  wire        rst_pix_n,        // 低有效(video 域)
    // ---- 帧读通道(对接 top 的 frame_read_write 视频侧) ----
    output wire        read_req,         // -> frame_read_write.read_req
    input  wire        read_req_ack,
    // ★ 54-A4 构建01 板级"图片全黑"根因: read_en 方向接反(input) —— 它是
    //   video_delay 发给 frame_read_write 的**取数请求**(源码注释 "read request
    //   for one data, read_data valid next clock"), 必须是 pipeline 的 **output**。
    //   反向端口悬空恒 z, TD/ModelSim 均静默不报; 行缓冲永不填充 => 图片恒黑,
    //   而自渲染的 OSD/字幕/信息条全正常(用户板级症状)。
    output wire        read_en,          // -> frame_read_write.read_en(video_delay 请求)
    input  wire [31:0] read_data,
    // ---- 装载事件协议(54-A3) ----
    input  wire        load_active_v,    // 契约 active: 开机判据消费
    // ---- 控制面(top 侧准静态/策略输出) ----
    input  wire [3:0]  sw,               // SW1~4 原始电平(内部 video 域 2FF)
    input  wire        mode_audio_v,     // 桥 2FF 后模式电平(频谱/丝带/字幕仲裁)
    input  wire        spec_stb,         // 48kHz 取样节拍(桥探针, 含空闲节拍)
    input  wire signed [15:0] spec_l,
    input  wire signed [15:0] spec_r,
    input  wire        spec_idle,        // 音频模式未播放(探针)
    input  wire [3:0]  bright_lvl,       // key_route 策略档位(内部 2FF)
    input  wire [3:0]  contrast_lvl,
    input  wire [15:0] imgw_v,           // disp_state_track 生效分辨率
    input  wire [15:0] imgh_v,
    // ---- 时序输出(vga 引脚组) ----
    output wire        hs_out,
    output wire        vs_out,
    output wire        de_out,
    output wire [11:0] vga_data12,       // legacy 直通像素 12bit(引脚拼装在 top)
    // ---- HDMI 编码器输入组(链尾 boot_intro mux 之后) ----
    output wire [23:0] rgb_enc,
    output wire        hs_s, vs_s, de_s,
    output wire [10:0] hpos_s, vpos_s,
    // ---- 基址数学支持(top 的 REGION 胶水/disp_state_track 消费) ----
    output wire        tr_swap,          // 1 拍: disp_region 翻转 + 提交点
    output wire        tr_slide_active,
    output wire [9:0]  tr_slide_k,
    output wire        legacy_mode,      // SW2 拨下=legacy(基址/alpha 直通)
    output wire        disp_region,      // 0=显示A写B 1=显示B写A
    output wire [10:0] vpos_r,           // 帧中装载窗(top 在 vpos_r==300 换基址)
    output wire [2:0]  tr_dbg            // 转场引擎调试态(error_collect 采集)
);
    // ==================== 帧读请求 + 21 拍延迟线(原 top 500-538) ====================
    wire hs_0;
    wire vs_0;
    wire de_0;
    wire img_0;
    wire        video_read_req;
    wire        video_read_req_ack;
    wire        video_read_en;
    wire [31:0] video_read_data;
    wire        hs;
    wire        vs;
    wire        de;
    wire [10:0] hpos_d, vpos_d;
    wire [10:0] hpos_r;              // 54-A4 修复: vpos_r 是 output 端口, 原双声明被 TD 容忍/MS 报错(vlog-2388)
    wire [23:0] vout_data;
    assign read_req          = video_read_req;   // out: vtd 请求 -> frame_read_write
    assign read_en           = video_read_en;    // ★ out: video_delay 取数请求(构建01 桥接方向写反=图片全黑)
    assign video_read_data   = read_data;        // in : frame_read_write 读数据 -> video_delay
    assign hs_out = hs;
    assign vs_out = vs;
    assign de_out = de;
    assign vga_data12 = {vout_data[23:20], vout_data[15:12], vout_data[7:4]};
video_timing_data video_timing_data_m0
(
	.video_clk                  (video_clk                ),
	.rst                        (~rst_pix_n    ),             // 51-S1: video 域复位(原裸 ~rst_n)
	.read_req                   (video_read_req           ),
	.read_req_ack               (video_read_req_ack       ),
	.hs                         (hs_0                       ),
	.vs                         (vs_0                       ),
	.de                         (de_0                         ),
	.img_active                 (img_0                       ),
	.hpos                       (hpos_d                     ),
	.vpos                       (vpos_d                     )
);
video_delay video_delay_m0
(
    .video_clk                  (video_clk                ),
	.rst                        (~rst_pix_n    ),             // 51-S1: video 域复位(原裸 ~rst_n)
    .read_en					(video_read_en),
    .read_data					(video_read_data[31:8]),
    .hs                         (hs_0                       ),
	.vs                         (vs_0                       ),
	.de                         (de_0                         ),
	.img_active                 (img_0                       ),
	.hpos                       (hpos_d                     ),
	.vpos                       (vpos_d                     ),
	.hs_r                       (hs                       ),
	.vs_r                       (vs                       ),
	.de_r                       (de                       ),
	.hpos_r                     (hpos_r                     ),
	.vpos_r                     (vpos_r                     ),
	.vout_data					(vout_data)
);

// ==================== E2 转场基础设施(原 top 540-577, 基址数学留 top) ====================
// 区域布局：A=[0,480000) B=[480000,960000)，两区地址连续（垂直推移单突发跨区的前提）。
// 写永远写隐藏区；读显示区。SW 拨码极性：拨上=0、拨下=1（HX4S20C 实测），取反后"拨上=1"。
// v2.8: 转场仅两档，SW2(C7) 单开关选择：拨下=legacy 覆盖扫描（直写显示区）；
// 拨上=淡入淡出。transition_ctrl 引擎与其余两档（栅格/推拉）代码原样保留，
// 仅开关选择面收窄为不可达——引擎零改动零回归。
// SW 准静态：2FF 同步进 video 域
reg [3:0] sw_s1, sw_s2;
always @(posedge video_clk or negedge rst_pix_n)     // 51-S1: video 域复位
    if (!rst_pix_n) begin sw_s1 <= 4'b0000; sw_s2 <= 4'b0000; end
    else begin sw_s1 <= sw; sw_s2 <= sw_s1; end
wire        sw2_eff     = ~sw_s2[1];                // 拨上=1（沿用 sw_eff 取反约定）
wire        legacy_mode_w = ~sw2_eff;              // 拨下 = 原初覆盖扫描（读/写基址与 alpha 直通）
wire [1:0]  trans_sw    = sw2_eff ? 2'b10 : 2'b11;  // 送 transition_ctrl 的模式编码
// 显示区寄存器：仅在 swap 脉冲（黑屏/滑完帧边界）翻转
reg disp_region_r;                     // 0=显示A写B 1=显示B写A
always @(posedge video_clk or negedge rst_pix_n)     // 51-S1: video 域复位
    if (!rst_pix_n) disp_region_r <= 1'b0;
    else if (tr_swap) disp_region_r <= ~disp_region_r;
assign legacy_mode = legacy_mode_w;
assign disp_region = disp_region_r;
wire       tr_swap_w, tr_slide_active_w;
wire [9:0] tr_slide_k_w;
wire [2:0] tr_dbg_w;                  // 54-A4 修复: 声明前置(原在使用点后=隐式 1bit 截断, MS vlog-2730)
assign tr_dbg = tr_dbg_w;
// 转场状态机
wire [8:0] tr_alpha;
wire       tr_grid_active;
wire [8:0] tr_grid_cnt;
assign tr_swap = tr_swap_w;
assign tr_slide_active = tr_slide_active_w;
assign tr_slide_k = tr_slide_k_w;
transition_ctrl u_trans(
    .clk_pixel                  (video_clk             ),
    .rst_n                      (rst_pix_n             ),
    .vs                         (vs_0                  ),
    .ev_busy                    (load_active_v         ), // 54-A3: 契约 active(原 sd_busy_s2)
    .ev_st_file                 (load_active_v         ), // 54-A3: real_seen 证词(原 stcode==4); 失败轮无 write_req, active 不抬=引擎不空转
    .sw                         (trans_sw             ),
    .alpha                      (tr_alpha              ),
    .swap                       (tr_swap_w             ),
    .slide_k                    (tr_slide_k_w            ),
    .slide_active               (tr_slide_active_w       ),
    .grid_active                (tr_grid_active        ),
    .grid_cnt                   (tr_grid_cnt           ),
    .dbg_state                  (tr_dbg                )
);
// 注: v2.8.1/v2.8.2 曾挂"防吃图闸门"(tr_dbg 2FF 同步进 sd 域), 两版上板均致
// 完全无法切图, 已整体回退——防吃图改由"抢占式切图(方案三)"解决。tr_dbg 留调试观测。

// ==================== E2 Alpha 混合器(原 top 605-629) ====================
// 七路信号统一 1 拍延迟，不破坏 OSD 的 2 拍对齐；字幕带在混合器之后叠加，
// 天然保持最顶层。legacy 模式强制 256 直通——与旧 bit 逐位等价；
// 新引擎模式 alpha=256 时也精确直通（逐位恒等）。
wire        hs_b, vs_b, de_b;
wire [10:0] hpos_b, vpos_b;
wire [23:0] rgb_b;
wire [8:0]  blend_alpha = legacy_mode_w ? 9'd256 : tr_alpha;
av_blend u_blend(
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .alpha                      (blend_alpha  ),
    .rgb_in                     (vout_data  ),
    .hs_in                      (hs         ),
    .vs_in                      (vs         ),
    .de_in                      (de         ),
    .hpos_in                    (hpos_r     ),
    .vpos_in                    (vpos_r     ),
    .rgb_out                    (rgb_b      ),
    .hs_out                     (hs_b       ),
    .vs_out                     (vs_b       ),
    .de_out                     (de_b       ),
    .hpos_out                   (hpos_b     ),
    .vpos_out                   (vpos_b     )
);

// ==================== E2 栅格化遮罩(原 top 631-655) ====================
// GRID 转场 = swap-first 散布式马赛克拼装：切换瞬间一帧全黑（swap），
// 随后新图 40x40 方块按散布序每帧点亮 20 块（引擎内 pacing）。七路统一 2 拍。
wire        hs_g, vs_g, de_g;
wire [10:0] hpos_g, vpos_g;
wire [23:0] rgb_g;
grid_mask u_grid(
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .active                     (tr_grid_active),
    .cnt                        (tr_grid_cnt  ),
    .rgb_in                     (rgb_b        ),
    .hs_in                      (hs_b         ),
    .vs_in                      (vs_b         ),
    .de_in                      (de_b         ),
    .hpos_in                    (hpos_b       ),
    .vpos_in                    (vpos_b       ),
    .rgb_out                    (rgb_g        ),
    .hs_out                     (hs_g         ),
    .vs_out                     (vs_g         ),
    .de_out                     (de_g         ),
    .hpos_out                   (hpos_g       ),
    .vpos_out                   (vpos_g       )
);

// ==================== E4 亮度/对比度(原 top 657-685) ====================
// 七路信号统一 1 拍延迟。放在 OSD 叠加之前 => 字幕带/信息条为不透明覆盖。
// 档位寄存器在 50M clk 域维护（key_route），准静态，2FF 同步进 video 域。
reg [7:0]  bc_v_q1, bc_v_q2;
always @(posedge video_clk or negedge rst_pix_n)     // 51-S1: video 域复位
    if (!rst_pix_n) begin bc_v_q1 <= 8'd55; bc_v_q2 <= 8'd55; end   // 5,5 中性
    else begin bc_v_q1 <= {bright_lvl, contrast_lvl}; bc_v_q2 <= bc_v_q1; end
wire [7:0] bc_v = bc_v_q2;
wire        hs_c, vs_c, de_c;
wire [10:0] hpos_c, vpos_c;
wire [23:0] rgb_c;
bright_contrast u_bc(
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .bright_lvl                 (bc_v[7:4]    ),
    .contrast_lvl               (bc_v[3:0]    ),
    .rgb_in                     (rgb_g        ),
    .hs_in                      (hs_g         ),
    .vs_in                      (vs_g         ),
    .de_in                      (de_g         ),
    .hpos_in                    (hpos_g       ),
    .vpos_in                    (vpos_g       ),
    .rgb_out                    (rgb_c        ),
    .hs_out                     (hs_c         ),
    .vs_out                     (vs_c         ),
    .de_out                     (de_c         ),
    .hpos_out                   (hpos_c       ),
    .vpos_out                   (vpos_c       )
);

// ==================== OSD 滚动字幕(原 top 687-715) ====================
// 底部字幕带由 SW1 仲裁(40 S1): 图像模式保留字幕, 音频模式关闭(频谱层画底带)。
wire        hs_o, vs_o, de_o;
wire [10:0] hpos_o, vpos_o;
wire [23:0] rgb_o;
wire        sub_en = SPECTRUM_EN ? ~mode_audio_v : 1'b1;   // 40 S1(原 top 762)
osd_subtitle u_osd(
	.clk_pixel                  (video_clk),
	.rst_n                      (rst_pix_n),
	.en                         (sub_en),
	.hs_in                      (hs_c),
	.vs_in                      (vs_c),
	.de_in                      (de_c),
	.hpos_in                    (hpos_c),
	.vpos_in                    (vpos_c),
	.rgb_in                     (rgb_c),
	.hs_out                     (hs_o),
	.vs_out                     (vs_o),
	.de_out                     (de_o),
	.hpos_out                   (hpos_o),
	.vpos_out                   (vpos_o),
	.rgb_out                    (rgb_o)
);

// ==================== E4 信息条 OSD(原 top 717-742) ====================
// 链在 osd_subtitle 之后（两个 OSD 串行，各自 2 拍统一延迟）。
// 分辨率来自 disp_state_track 生效值(42-S1, 与画面提交点同刻)。
wire        hs_i, vs_i, de_i;
wire [10:0] hpos_i, vpos_i;
wire [23:0] rgb_i;
osd_info u_osd_info(
    .clk_pixel                  (video_clk),
    .rst_n                      (rst_pix_n),
    .en                         (1'b1                     ),   // 76-a1: osd_info 新增 en 口, 离役件保持常开
    .bright_lvl                 (bc_v[7:4]   ),
    .contrast_lvl               (bc_v[3:0]   ),
    .img_width                  (imgw_v      ),
    .img_height                 (imgh_v      ),
    .hs_in                      (hs_o),
    .vs_in                      (vs_o),
    .de_in                      (de_o),
    .hpos_in                    (hpos_o),
    .vpos_in                    (vpos_o),
    .rgb_in                     (rgb_o),
    .hs_out                     (hs_i),
    .vs_out                     (vs_i),
    .de_out                     (de_i),
    .hpos_out                   (hpos_i),
    .vpos_out                   (vpos_i),
    .rgb_out                    (rgb_i)
);

// ==================== 39 D14-S1: 底部彩虹频谱(原 top 744-808) ====================
// 底层仲裁(用户铁律 2026-09-10): 图像模式频谱层逐位直通(字幕保留);
// 音频模式不透明底带盖住字幕, 32 彩虹柱+峰值帽+基线。
// 音频侧是数据岛同源 PCM 的只读 tap(桥探针, 含 39-P1 空闲节拍)。
wire        spec_en = SPECTRUM_EN ? mode_audio_v : 1'b0;   // 40 S1(原 top 756)
wire [6:0]  spec_ba;
wire [8:0]  spec_bd, spec_pk;
wire        spec_live;      // 40 S3: 分析器"本窗有能量"旗
audio_band_energy u_band_e(
    .clk                        (video_clk               ),
    .rst_n                      (rst_pix_n               ),
    .en                         (spec_en                 ),
    .samp_strobe                (spec_stb                ),
    .samp_l                     (spec_l                  ),
    .samp_r                     (spec_r                  ),
    .rd_addr                    (spec_ba                 ),
    .rd_band                    (spec_bd                 ),
    .rd_peak                    (spec_pk                 ),
    .band_live                  (spec_live               )
);
// 链尾叠加层: 全部 7 路信号共享同一 2 拍延迟(与 osd_subtitle/osd_info 同契约)。
wire        hs_s_w, vs_s_w, de_s_w;
wire [10:0] hpos_s_w, vpos_s_w;
wire [23:0] rgb_s;
audio_spectrum #(.SPECTRUM_EN(SPECTRUM_EN)) u_spec(
    .clk_pixel                  (video_clk),
    .rst_n                      (rst_pix_n),
    .mode_audio                 (mode_audio_v    ),
    .band_addr                  (spec_ba ),
    .band_val                   (spec_bd ),
    .peak_val                   (spec_pk ),
    .hs_in                      (hs_i),
    .vs_in                      (vs_i),
    .de_in                      (de_i),
    .hpos_in                    (hpos_i),
    .vpos_in                    (vpos_i),
    .rgb_in                     (rgb_i),
    .hs_out                     (hs_s_w),
    .vs_out                     (vs_s_w),
    .de_out                     (de_s_w),
    .hpos_out                   (hpos_s_w),
    .vpos_out                   (vpos_s_w),
    .rgb_out                    (rgb_s)
);

// ==================== 40 S1: 波形丝带(原 top 809-838) ====================
// 插在频谱层之后(压在柱子上方)。同一只读 48kHz tap, 无新 CDC。
// WAVE_EN 与 SPECTRUM_EN 同一开关: 一个控制位把两层变 0 拍组合直通。
wire        hs_w, vs_w, de_w;
wire [10:0] hpos_w, vpos_w;
wire [23:0] rgb_w;
audio_wave_line #(.WAVE_EN(SPECTRUM_EN)) u_wave(
    .clk_pixel                  (video_clk),
    .rst_n                      (rst_pix_n),
    .mode_audio                 (mode_audio_v    ),
    .sig_live                   (spec_live),   // 柱子走时丝带也走
    .samp_strobe                (spec_stb),
    .samp_l                     (spec_l   ),
    .samp_r                     (spec_r   ),
    .hs_in                      (hs_s_w),
    .vs_in                      (vs_s_w),
    .de_in                      (de_s_w),
    .hpos_in                    (hpos_s_w),
    .vpos_in                    (vpos_s_w),
    .rgb_in                     (rgb_s),
    .hs_out                     (hs_w),
    .vs_out                     (vs_w),
    .de_out                     (de_w),
    .hpos_out                   (hpos_w),
    .vpos_out                   (vpos_w),
    .rgb_out                    (rgb_w)
);

// ==================== D01(S2): 开机品牌动画(原 top 840-905) ====================
// 插入点: 链尾 24bit mux, 一行 mux 天然盖住 OSD。坐标取 wave 层末级组。
// 门控消费 54-A3 契约电平 load_active_v(原 busy&stcode==4 / ~busy 隐式协议)。
// boot_pic_ready 判据:
//   (a) 装载中(load_active_v) -> 见到写入(wrote_seen);
//   (b) 装载结束(~load_active_v);
//   (c) tr_alpha 已达满量程 256 —— 底层开机淡入已走完(避免白×黑的灰暗凹陷);
//   坏卡/无合法 BMP: 停在全白, 不露 SDRAM 垃圾(串口 CODE=0B 事件行说明)。
reg wrote_seen, boot_pic_ready;
always @(posedge video_clk or negedge rst_pix_n)     // 51-S1: video 域复位
    if (!rst_pix_n) begin wrote_seen <= 1'b0; boot_pic_ready <= 1'b0; end
    else begin
        if (load_active_v) wrote_seen <= 1'b1;                       // 54-A3
        if (wrote_seen & ~load_active_v & (tr_alpha == 9'd256)) boot_pic_ready <= 1'b1;
    end
wire [23:0] rgb_enc_w;
boot_intro #(
    .W                          (384                      ),  // logo 字模宽(must be 64k)
    .H                          (297                      ),  // logo 字模高(由 make_intro_logo.py 产出)
    .LW                         (12                       ),  // W/WORD  (WORD 必须 =32, 见 boot_intro 头注释)
    .WORD                       (32                       ),
    .FG_COLOR                   (24'h101010               ),
    .BG_COLOR                   (24'hFFFFFF               ),
    .ORIGIN_X                   (208                      ),  // (800-W)/2
    .ORIGIN_Y                   (151                      ),  // (600-H)/2
    .FR_IN                      (30                       ),  // logo 淡入   0.5s
    .FR_HOLD                    (90                       ),  // logo 最短停留 1.5s(到点后再等首图)
    .FR_OUT                     (24                       ),  // logo -> 幽灵 0.4s
    .FR_BEAT                    (12                       ),  // 幽灵白场节拍 0.2s
    .FR_BACK                    (30                       ),  // 幽灵 -> 真图 0.5s
    .FR_HOLD_MAX                (0                        ),  // logo 自适应停留上限, 0 = 不限
    .GHOST_LVL                  (32                       ),  // 白场 logo 水印 12%(0 = 纯白)
    .INTRO_EN                   (1                        )
) u_intro (
    .clk_pixel                  (video_clk                ),
    .rst_n                      (rst_pix_n                ),
    .vs_frame                   (vs_0                     ),
    .de                         (de_w                     ),
    .hpos                       (hpos_w                   ),
    .vpos                       (vpos_w                   ),
    .pic_ready                  (boot_pic_ready           ),
    .rgb_in                     (rgb_w                    ),
    .rgb_out                    (rgb_enc_w                )
);
// ==================== D01(S2) END ====================

// ---- 模块边界桥接(编码器输入组) ----
assign rgb_enc = rgb_enc_w;
assign hs_s   = hs_s_w;
assign vs_s   = vs_s_w;
assign de_s   = de_s_w;
assign hpos_s = hpos_s_w;
assign vpos_s = vpos_s_w;

endmodule
