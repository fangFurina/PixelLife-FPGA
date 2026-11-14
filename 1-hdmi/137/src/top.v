// 57-H1: 39 D14-S1 的 SPECTRUM_EN 控制位随可视化三层一并摘除(参数表随之清空)
module top
(	input                       clk,
    inout wire als_scl,als_sda,
    inout wire th_scl,th_sda,
	// 79-a1-03: 丝印 KEY1(复位)已释放——复位迁至红外数字 0(任意模式);


	//           rst_n 端口保留待派新功能, 不再消费(下方复位树源=rst_core_n)。
	input                       rst_n,
    input wire key2_n, key3_n, key4_n, // 129: silkscreen KEY3=B1 / KEY4=C1, active-low buttons
	input                       ir_in,      // 60-IR-S1: 红外接收头 OUT(J2-1=GPIOB_0=P4; 空闲高/载波低, 只观测标定不接功能键)
	input  [3:0]                sw,         // SW1(C8)=sw[0] 79-a1-05 已释放(模式开关迁红外'#'键, 无消费者, 引脚保留);
	                                        // SW2(C7)=sw[1] reserved (73-A2); released, fixed fade;
	                                        // SW3(C6)=sw[2] 79-a1-07 已释放(轮播开关迁红外'3', 消费者=carousel_manual FF); SW4(C5)=sw[3] released (102-a1-02); all controls use IR



	output [5:0]                seg_sel,
	output [7:0]                seg_data,
	output [3:0]                led,        // P5a Step0: LED1(A4)~LED4(B12)=led[3:0] = SW1(C8)~SW4(C5) inactive, all off (102-a1-02)

    
    output			vga_out_hs,
    output			vga_out_vs,
//    output			vga_out_de,
    output	[11:0]	vga_data,
    //hdmi接口                         
	//HDMI
	output			HDMI_CLK_P,
	output			HDMI_D2_P,
	output			HDMI_D1_P,
	output			HDMI_D0_P,
	output                      sd_ncs,            //SD card chip select (SPI mode)
	output                      sd_dclk,           //SD card clock
	output                      sd_mosi,           //SD card controller data output
	input                       sd_miso,          //SD card controller data input
	output                      uart_txd          // D02(S1): UART 状态报告 TX (D12, 115200 8N1)
);

// Declarations precede consumers (portable Verilog-2001).
wire interval_wait,interval_block,interval_active,interval_sd_block,interval_open_req,interval_cmd_valid,interval_commit;
wire [2:0] focus_mode;
wire display_busy, have_image;
reg reminder_c1,reminder_c2;
wire anim_bridge_owner;
reg fx_owner_d,fx_restore_req,fx_ack1,fx_ack2,fx_hide;
reg         carousel_manual_v1, carousel_manual_v2;
reg [10:0] bc_payload,bc_applied,bc_status;
wire period_oor=1'b0; //126: controller guarantees01..99 seconds; no undriven diagnostic net.

wire [2:0] routed_ir_action;
wire routed_ir_valid;
wire local_next,local_mode,local_tone;
wire focus_scene_sys;
wire focus_frame;
wire night_ready_sd,night_selected_sd,scene_menu_resume;
wire scene_take, dyn_request, dyn_active,dyn_active_video;
wire dyn_audio;                     // 95-a1: 音频-only 场景(方案B)
wire        theme_play, theme_track_load, theme_track_sel_valid;
wire theme_confirm_stb;
wire [1:0] theme_confirm_bank;
wire ui_nav_tg, ui_ok_tg, color_nav_tg;
wire focus_audio_play,focus_audio_load,focus_audio_sel_valid,focus_reminder;
wire [1:0] focus_audio_track,focus_audio_sel;
wire osd_show_s1, osd_show_s2;   // 111-a2: digit2 no longer gates HUD
wire        hs_w, vs_w, de_w;
reg brw_q1, brw_q2;   // 92-a3: display_req_view 2FF 进 clk 域(全屏/菜单页指示, 供轮播退出门)
wire        ev_req;
wire [7:0]  ev_code;
wire [11:0] ev_cnt;
wire        ev_src;
wire        ev_ack;
wire anim_preload_ok;

parameter MEM_DATA_BITS         = 32  ;            //external memory user interface data width
parameter ADDR_BITS             = 21  ;            //external memory user interface address width
parameter BUSRT_BITS            = 10  ;            //external memory user interface burst width

    wire			vga_out_de;

wire Sdr_init_done;
wire Sdr_init_ref_vld;
wire Sdr_busy;


wire                            read_req;
wire                            read_req_ack;
wire                            read_en;
wire                            write_en;
wire                            write_req;
wire                            write_req_ack;
wire                            sd_card_clk;       //SD card controller clock
wire                            ext_mem_clk;       //external memory clock
wire                            ext_mem_clk_sft;

wire                            video_clk;         //video pixel clock
wire							hdmi_5x_clk;
wire                            hs;
wire                            vs;
wire 							de;
wire[23:0]                      vout_data;

// HDMI data island position (aligned with hs/vs/de via video_delay)
wire [10:0]                     hpos_d, vpos_d;     // video_timing_data -> video_delay
wire [10:0]                     hpos_r, vpos_r;     // video_delay -> hdmi_av_encoder

// ==================== 51-S1: 复位规范化(每域一个同步器) ====================
// 讲义第六讲 §2.1 / §2.6.1。外部 rst_n 是板级异步信号: 原来 sd/ext_mem/clk 三域
// 直接"异步压下 + **异步**释放"(裸 .rst(~rst_n)), video/tmds 两域各有手写 2FF。
// 释放沿撞恢复时间窗口 => 各寄存器可能不在同一拍退出复位。本步统一成
// reset_sync(异步压下 / 本域时钟同步两拍释放), **五个时钟域各一个**。
//
// ★ S1 本步的动作面刻意压到最小(讲义 §2.1 的"结构等价"打法):
//   - **S1 交付时**复位源只有 rst_n;51-S3 已把复位源换成 ext_rst_n = rst_n & por_ready,
//     并把两个 PLL 的 .reset 接上(见下方 S3 段)。S1 的可证性质是"video/tmds 逐拍等价 +
//     另三域只晚 2 拍释放", S3 再给这个结构加"复位源"这一层 —— 两步分开是为了各自可归因。
//   - video/tmds 两域是把原来**内联**的 2FF 换成有名字的层次件, 逐拍等价:
//       旧: rst_pix_s <= {rst_pix_s[0], 1'b1}  => s[0]第1拍=1, s[1]第2拍=1
//       新: reset_sync 内 s1<=1'b1; s2<=s1        => 完全同拍
//     即 rst_pix_n / rst_x5_n 的波形**逐拍不变**;
//   - sd/ext_mem/clk 三域是**新增**同步器(原为裸 rst_n), 唯一的差别是复位释放
//     晚 2 个本域时钟 —— 复位期间行为不变, 对本工程"上电复位"语义无影响。
// 纪律(51-S1 起成文, 与 reset_sync.v 文件头一致):
//   ① 低有效 + 每域一个同步器, 顶层只此一处把 rst_n 引出来;
//   ② 子模块一律接**本域** rst_*_n, 禁止跨域共用复位(高有效端口在顶层取反);
//   ③ 消费写法保持"异步压下"语义: always @(posedge <本域clk> or negedge rst_*_n)。

// ==================== 51-S3: PLL 参与复位 + 上电就绪门(有序启动) ====================
// 讲义第六讲 §2.2。**两件事必须同批做** —— 这是讲义写明的安全边界:
//   ★ 只把 PLL 的 reset 接上、却不做"等就绪"的兜底 ⇒ PLL 复位后重新锁定期间系统已在跑,
//     可能做出"上电不启动"的**新故障**, 比现状更危险。所以 ① 与 ② 写在同一段、同一步出件。
//
// ① 复位源 = rst_n & por_ready(上电就绪门);  PLL.reset = ~rst_n(复位键按下时 PLL 一起复位)。
//
// ② PLL 锁定怎么等? —— 本工程 PLL IP **没有 locked 端口**
//    (al_ip/sys_pll.v:24-36 只有 refclk / reset / clk0~2), 所以走"等固定拍数"这条等价路。
//    ★ 为什么用计数门而不用"再生成 IP 引出 locked": **计数门是 fail-safe 的** ——
//      本模块的时钟是 clk(板上 50M 晶振, 恒在跑), 与两个 PLL 无关, 所以计数值**必然计满**;
//      而"等 locked 信号"若 IP 不给 / 引脚接错 / PLL 真没锁, 就是**永远等不到 = 上电不启动**。
//      计数门只是"晚 x 毫秒启动", 不存在"启动不了"这个失效模式。
//    取 1,000,000 拍 @50MHz = **20ms**: 远大于本系列 PLL 的锁定时间(典型 <1ms), 又远小于
//    用户能感知的量级(开机首帧 ≈0.9s), 两头都有余量。
// ============ 79-a1-03: 红外数字 0 = 全局复位(原丝印 KEY1, 已释放) ============
// keymap 的 rst_req(1 拍)拉伸成 ~21ms 复位脉冲, 时序形状对齐"按一次 KEY1":
//   - 拉伸器用晶振 clk 计数(PLL 复位期间不停振, 无死锁); 计数器/输出寄存器
//     只靠上电初值、不接本复位网络(判据22: 复位源不得自反), 复位期间照常倒数;
//   - rst_core_n 复现旧 rst_n 的全部消费面(POR 计数器/ext_rst_n 源/两 PLL .reset),
//     行为与按 KEY1 等价: PLL 重锁 -> por_ready 再等 20ms -> 五域同步释放。
wire ir_rst_req;
reg [19:0] ir_rst_cnt = 20'd0;   // init-only: 上电 0 = 无复位(与 KEY1 未按下同构)
reg        ir_rst_act = 1'b0;    // 寄存器输出, 无组合毛刺进异步复位网
always @(posedge clk) begin
    if (ir_rst_req)               ir_rst_cnt <= 20'hF_FFFF;
    else if (ir_rst_cnt != 20'd0) ir_rst_cnt <= ir_rst_cnt - 20'd1;
    ir_rst_act <= ir_rst_req || (ir_rst_cnt != 20'd0);
end
wire rst_core_n = ~ir_rst_act;

localparam [19:0] PLL_READY_CLKS = 20'd1_000_000;   // 20ms @50MHz
reg [19:0] por_cnt;
reg        por_ready;
always @(posedge clk or negedge rst_core_n)
    if (!rst_core_n) begin
        por_cnt   <= 20'd0;
        por_ready <= 1'b0;
    end else if (!por_ready) begin
        por_cnt <= por_cnt + 20'd1;
        if (por_cnt == (PLL_READY_CLKS - 20'd1)) por_ready <= 1'b1;
    end
// 复位源: 复位请求(79-a1-03 起红外数字 0)或上电 -> 立刻压住; 复位撤销后还要等 por_ready 才放开。
wire ext_rst_n = rst_core_n & por_ready;

// ③ 各域复位同步器接 ext_rst_n(S1 的五个实例, 只换复位源, 结构一字未改)。
//    ★ 复位期间 PLL 被 .reset(~rst_n) 压着 => 本域**没有时钟沿**, 同步器停在异步置位态(s1=s2=0);
//      rst_n 抬起后 PLL 起振、por_ready 等 20ms 才放开 => 同步链放行时时钟**必然已经稳定**。
//      这就是"PLL 锁定参与复位"在本工程(无 locked 端口)的等价实现。
//
// ④ 顺序保证的现状交代(讲义 §2.2 第三步 "SDRAM 初始化完成后才启动业务" **未新增门**, 理由如下):
//    本工程 SDRAM 侧的启动顺序是**结构性已满足**的, 证据三处:
//      - U3(sdram) 的复位本身就是 rst_mem_n, 与其余域同一套 POR 门控;
//      - frame_fifo_write.v:167 `if(write_req_d2 == 1'b1 && Sdr_init_done)` —— 每笔写事务都查;
//      - frame_fifo_read.v:178  `if(read_req_d2 == 1'b1 && Sdr_init_done)` —— 每笔读事务都查。
//    即:SDRAM 没初始化完, 帧 FIFO **根本不发事务**(不是"发了被丢"), 是背压等待而非静默丢帧。
//    再加一道"显式启动 FSM"要改 sd_card_bmp(数据通路 + 它的 SW3/BMP/WSP TB), 属另立一步的事,
//    本步不动 —— 评估卡 §二-S3 第 3 条按此口径**只做交代不做改动**。
wire rst_sys_n;      // clk          (50M 晶振域)
wire rst_sd_n;       // sd_card_clk  (sys_pll C0)
wire rst_mem_n;      // ext_mem_clk  (sys_pll C1, SDRAM/帧读写域)
wire rst_pix_n;      // video_clk    (video_pll C0, 40M 像素域)
wire rst_x5_n;       // hdmi_5x_clk  (video_pll C1, 200M TMDS 域)
reset_sync u_rst_sys (.clk(clk         ), .ext_rst_n(ext_rst_n), .rst_n_sync(rst_sys_n));
reset_sync u_rst_sd  (.clk(sd_card_clk ), .ext_rst_n(ext_rst_n), .rst_n_sync(rst_sd_n ));
reset_sync u_rst_mem (.clk(ext_mem_clk ), .ext_rst_n(ext_rst_n), .rst_n_sync(rst_mem_n));
reset_sync u_rst_pix (.clk(video_clk   ), .ext_rst_n(ext_rst_n), .rst_n_sync(rst_pix_n));
reset_sync u_rst_x5  (.clk(hdmi_5x_clk ), .ext_rst_n(ext_rst_n), .rst_n_sync(rst_x5_n ));

wire[3:0]                       state_code;
wire[6:0]                       seg_state;                          // state_code 七段译码(digit1)
wire                            auto_mode;
wire [6:0]                      seg_auto, seg_index;
wire [3:0]                      disp_idx;   // 42-S1: 生效后的图号(disp_state_track 输出, 50M clk 域; 声明提前防隐式线网)


wire									  write_clk;
wire									  read_clk;

wire                            video_read_req;
wire                            video_read_req_ack;
wire                            video_read_en;
wire[31:0]                      video_read_data;
wire                            full_read_ack;
wire [10:0]                     read_hpos, read_vpos;
wire [23:0]                     thumbnail_rgb;
wire                            read_thumbnail, active_thumbnail;
wire                            thumb_grant, thumb_grant_pix, thumb_ack, thumb_finish;
wire                            thumb_data_valid, thumb_req, thumb_fetch_busy;
wire                            thumb_primed, thumb_underflow;
wire [20:0]                     thumb_addr;
wire                            sd_card_write_en;
wire[31:0]                      sd_card_write_data;
wire                            sd_card_write_req;
wire                            sd_card_write_req_ack;

wire App_rd_en;
wire [ADDR_BITS-1:0] App_rd_addr;
wire Sdr_rd_en;
wire [MEM_DATA_BITS - 1 : 0]Sdr_rd_dout;

wire App_wr_en;
wire [ADDR_BITS-1:0] App_wr_addr;
wire [MEM_DATA_BITS - 1 : 0]App_wr_din;
wire [3:0] App_wr_dm;


wire video_rd_en;
wire sd_card_wr_en;


wire Rd_state_end;

assign vga_out_hs = 1'b0;
assign vga_out_vs = 1'b0;
assign vga_out_de = de;
assign vga_data = 12'd0;
//assign vga_out_r  = vout_data[15:11];
//assign vga_out_g  = vout_data[10:5];
//assign vga_out_b  = vout_data[4:0];
assign sdram_clk = ext_mem_clk;
//generate SD card controller clock and  SDRAM controller clock
sys_pll sys_pll_m0(
	.refclk                     (clk),
	.clk0_out                   (sd_card_clk),
	.clk1_out                   (ext_mem_clk),
    .clk2_out					(ext_mem_clk_sft),
    .reset						(~rst_core_n)          // 51-S3: 原 1'b0(永不复位) -> 复位键/上电时 PLL 一起复位
    );
//generate video pixel clock	
video_pll video_pll_m0(
	.refclk                     (clk),
	.clk0_out                   (video_clk),
    .clk1_out					(hdmi_5x_clk),
    .reset						(~rst_core_n)          // 51-S3: 原 1'b0(永不复位) -> 复位键/上电时 PLL 一起复位
	);
	
//SD card BMP file read (FAT32 N-image cyclic)
wire [3:0] image_count;
wire [3:0] image_index;
wire [15:0] bmp_img_width, bmp_img_height;   // E4: BMP 信息头分辨率(sd_card_clk 域)
wire       sd_busy;
// 45-S2 (R4+R5): 按键输入层与路由(声明提前防隐式线网, 实例在 P5a Step2 键控区)
wire k2_press, k3_press, k4_press;   // 丝印 KEY2/3/4 消抖按下沿(1 拍)
wire k2_img_ev;                      // 图像模式 KEY2 切图事件(8 拍脉冲, 事件门 R5)
wire param_bump, tone_trig;          // 图像模式: 调参+1 / 测试音触发(事件脉冲, TB 观测口)
wire aud_next_ev, aud_test_ev, aud_play_ev;
wire image_toggle, image_ack, image_locked;
wire [2:0] image_command;
wire [1:0] focus_gray;
wire focus_toggle,focus_ack,image_cancel,theme_transaction_busy;
wire ir_frame_valid,ir_repeat_valid,ir_us_tick,ir_action_valid;
wire volume_startup_ready;
wire help_blocked,help_active;
wire scene_full_req,scene_full_pop;
wire [10:0] shared_hud_addr,shared_pod_addr,interval_font_addr;
wire [82:0] interval_av;wire [12:0] help_font_addr;
wire [15:0] help_spill_word;
wire [7:0] help_text_id;wire [22:0] help_text_meta;
wire [15:0] shared_hud_glyph,shared_pod_glyph,help_font_glyph;
shared_ui_font #(.INTERVAL(1)) u_shared_ui_font(.interval_on(interval_active),.interval_addr(interval_font_addr),.clk(video_clk),.help_on(help_active),.hud_enable(!help_active),.pod_enable(!help_active),.hud_addr(shared_hud_addr),.pod_addr(shared_pod_addr),.help_addr(help_font_addr),.help_spill_word(help_spill_word),
 .hud_glyph(shared_hud_glyph),.pod_glyph(shared_pod_glyph),.help_glyph(help_font_glyph));

wire ir_volume_req,volume_safe,volume_changed,volume_show,volume_muted,volume_gain_mute;
wire [1:0] volume_level,volume_gain_shift;
wire [7:0] ir_key_addr,ir_drop_count,ir_frame_count,ir_repeat_count;
wire [2:0] ir_action,ir_map_status,ir_ui_status;
wire        ir_tone_req;                     // 79-a1-01: IR 数字1 -> 音频测试音(keymap->key_route)
wire ir_corner_req;
wire color_open_req,color_event_valid,color_editing;
wire [2:0] color_event;
wire [1:0] color_selection,color_applied_mode,color_draft_mode;
wire [14:0] color_applied_rgb,color_draft_rgb;
wire        ir_osd_req;                      // 79-a1-04: IR 数字2 -> 信息条/字幕总开关(keymap->top)
wire        ir_car_req;                      // 79-a1-07: IR '3' -> 轮播自动/手动切换(keymap->top 翻转 FF)
reg         carousel_manual;                 // 0=自动轮播 / 1=手动(79-a1-07: IR '3' 翻转 FF, 复位=自动; 消费者 u_ctrl 内部自带消抖)
// 45-S3 (R6): 策略集中 —— 四段按键映射收进 key_route, top 只留 CDC 与消费
wire als_valid,als_sample,ir_auto_brightness,brightness_auto_sys,param_contrast_sys;
wire [4:0] als_target;wire [15:0] als_raw,als_filtered;
wire brightness_auto_v;

wire th_valid,th_sample,th_negative;
wire [15:0] th_raw_t,th_raw_h,th_temp_bcd,th_hum_bcd;
wire [3:0] th_error;
sensor_shared_reader #(.BRIGHT_20(1)) u_sensors(.clk(clk),.rst_n(rst_sys_n),.als_scl(als_scl),.als_sda(als_sda),.th_scl(th_scl),.th_sda(th_sda),
 .als_valid(als_valid),.als_sample(als_sample),.target(als_target),.als_raw(als_raw),.als_filtered(als_filtered),
 .valid(th_valid),.sample(th_sample),.raw_t(th_raw_t),.raw_h(th_raw_h),.error(th_error),.temp_bcd(th_temp_bcd),.hum_bcd(th_hum_bcd),.temp_negative(th_negative));
// Source payload is held until acknowledgement; pixel commit is frame atomic.
wire [33:0] th_desired={th_valid,th_negative,th_temp_bcd,th_hum_bcd};
reg [33:0] th_payload,th_applied;
reg th_req,th_ack,th_ack1,th_ack2,th_req1,th_req2,th_seen,th_vs,th_pending;
always @(posedge clk or negedge rst_sys_n)begin
 if(!rst_sys_n)begin th_payload<=0;th_req<=0;th_ack1<=0;th_ack2<=0;th_pending<=0;end
 else begin th_ack1<=th_ack;th_ack2<=th_ack1;
  if(th_sample)th_pending<=1;
  if(th_req==th_ack2 && (th_pending || th_sample))begin
   th_payload<=th_desired;th_req<=~th_req;th_pending<=0;
  end
 end
end
always @(posedge video_clk or negedge rst_pix_n)begin
 if(!rst_pix_n)begin th_req1<=0;th_req2<=0;th_seen<=0;th_ack<=0;th_applied<=0;th_vs<=0;end
 else begin th_req1<=th_req;th_req2<=th_req1;th_vs<=vs;
  if(vs && !th_vs && th_req2!=th_seen)begin th_applied<=th_payload;th_seen<=th_req2;th_ack<=th_req2;end
 end
end

wire [4:0] bright_lvl; wire [3:0] contrast_lvl; // UI scale resets to 8/5, preserving neutral Gamma.
// 92-a4: 独立音频模式删除(用户令 2026-10-04, 主题捆绑闭环)。# 已重绑为动态启停,
// 无模式翻转源; mode_audio 恒 0 -> 综合常量折叠将音频模式专属路径剪除(面积以构建报告为准)。
wire mode_audio = 1'b0;   // 79-a1-05 起 reg; 92-a4 起常量(声明前置: 下游 1222 起例化使用)
wire param_sel;                      // tied low: IR5 selects adjustment
wire aud_play_toggle;                // 播放/停止电平(音频 KEY4 翻转; 拨回图像自清)
wire aud_track_next;                 // 换曲 8 拍脉冲(sd_card_clk 域沿消费)
wire aud_track_prev;                 // 92-a3: 上一曲 8 拍脉冲(sd_card_clk 域沿消费)
wire ir_param_up, ir_param_dn, ir_param_obj;   // 92-a3: IR UP/DOWN/digit-5 调参脉冲(clk 域)
wire tone_en_3s;                     // 3s 测试音窗口(clk 域)
// ---- 38 D09-S1: TF 卡 WAV 播放链路互连(声明提前防隐式线网, 项目惯例) ----
wire [31:0] aud_buf_data;            // sd_card_bmp(播放器) -> 异步 FIFO 写口
wire        aud_buf_wr;
wire        aud_busy;                // 音频独占 SD 读总线
wire [2:0]  aud_state, aud_track;
wire [31:0] aud_frames;
wire [7:0]  aud_err;
wire        aud_fifo_afull;          // FIFO 写侧(509, 桥 -> 播放器)
// 46-S2: FIFO 读侧/mode 2FF/tone 实例/源选择/契约层全部收进 hdmi_audio_bridge,
// top 只留: 桥实例 + 编码器侧三根线 + 探针/观测 wire。
wire        aud_enc_strobe;
wire signed [15:0] aud_enc_l, aud_enc_r;
wire        aud_boost_v;             // 52-S2: blip 窗口电平(桥 -> 编码器 -> 打包位移)
// ---- 39 D14-S1 P1: 频谱分析器的取样节拍/样本 ----
// P1 口径(表达式已在 hdmi_audio_bridge 内逐字保留): 音频模式未播放时
// (spec_idle=1)给"频谱看到的那份数据"补同源空闲节拍 + 零样本, 使柱子与峰值帽
// 静音归零; 其余时刻 tap_* === aud_enc_*(零回归)。46-S2 起作为桥的正式端口
// 57-H1: 可视化摘除后 tap_stb/tap_l/tap_r/tap_idle/mode_audio_v(tap_* 与 ma_v2)
// 无消费者, 桥对应输出端口悬空 -> 综合自动剪除; obs_* 保留(串口 AU=/U= 字段)。
// ---- 46-S2: 音频观测(桥 video 域输出 -> clk 域 2FF -> 串口 AU=/U= 字段) ----
wire        obs_wav_active_v, obs_started_v;
wire [15:0] obs_underrun_v;
wire [2:0] wav_count;                // P5a Step3: 校验通过的 WAV 曲数(0..4, sd_card_clk 域准静态)
wire wav_scan_done;                  // P5a Step3: WAV 头扫描完成
wire [4:0] sd_dbg_state;                     // v2.7.1: bmp_read 内部 5bit 状态(P5a Step0 起不再上数码管, 端口保留供仿真/TB 观测)
wire [3:0] sd_dbg_skip;                      // v2.7.1: 本轮连续跳图计数(同上)
wire [2:0] bmp_err_code;                     // 48-S1/S2: bmp_read 错误码(sd_card_bmp 直通 -> error_collect 0x11)
wire bmp_trunc_ev;                           // 48-S2: 完成时像素不足哨兵(-> error_collect 0x04)
//126: 01..99 seconds, atomic held-payload transfer,17-bit milliseconds.
wire [16:0] period_ms_sd;wire [15:0] ms_peak_w;

wire [2:0] interval_cmd;wire [7:0] interval_digits,interval_old;
wire [4:0] interval_flip,interval_bubble;wire interval_direction;
reg interval_allow_c1,interval_allow_c2;
wire interval_allow_pix=volume_startup_ready && !active_thumbnail && !display_busy && !fx_hide && focus_mode==0 && !help_active;
always @(posedge clk or negedge rst_sys_n)
 if(!rst_sys_n)begin interval_allow_c1<=0;interval_allow_c2<=0;end
 else begin interval_allow_c1<=interval_allow_pix;interval_allow_c2<=interval_allow_c1;end
interval_control u_interval(.local_start(local_mode && carousel_manual),.clk(clk),.rst_n(rst_sys_n),.open_req(interval_open_req),.pause_pending(interval_wait),.cmd_valid(interval_cmd_valid),.cmd(interval_cmd),
 .cancel(reminder_c2),.blocked(interval_block),.committed(interval_commit),
 .sd_clk(sd_card_clk),.sd_rst_n(rst_sd_n),.sd_period_ms(period_ms_sd),.sd_block(interval_sd_block),
 .pix_clk(video_clk),.pix_rst_n(rst_pix_n),.frame_tick(focus_frame),.active(interval_active),.digits(interval_digits),.old_digits(interval_old),
 .flip_frame(interval_flip),.bubble_frame(interval_bubble),.direction(interval_direction));

// ---- 54-A1: 控制层互连(声明提前防隐式线网, 项目惯例) ----
wire        sd_next_req = 1'b0, sd_reload_req = 1'b0;
wire        sd_reader_idle, sd_scan_busy;    // 存储子系统状态回读(门控输入)
// 54-A6-S1: fss 观测出口(sd 域准静态, 收口后不变; reporter 200ms 快照采集)
wire        fss_mnt_ok, wav_scan_guard;
wire [7:0]  fss_mnt_err;
wire [4:0]  fss_tbl_count;
wire        sd_load_error;                   // bmp_read 失败 1 拍(恢复环输入)
wire [3:0]  sd_dbg_skip_bmp;                 // bmp_read 原始跳图计数(D3 覆盖 mux 旁路)
wire        sd_load_req_t, sd_load_done_t;   // 54-A3: 装载事件契约 toggle(sd 域原生)
// 54-A3: toggle 2FF 同步进 video 域 + XOR 出契约 active 电平。
//   load_active_v = "写帧已开始且尚未提交" —— 锚定接口事件而非 state 编码,
//   替代原 busy(=~ready 组合)/state_code==4 的隐式协议喂转场与开机判据;
//   load_active_sd 同式(sd 域)喂 disp_state_track 的提交点。busy/state_code
//   自此降级为纯观测(串口/数码管/采集)。
wire raw_write_req, raw_pixel, bank_source_done, bank_load_start, bank_load_abort;
wire [31:0] raw_pixel_data;
wire [1:0] load_bank, read_bank, active_bank;
wire [3:0] bank_valid, bank_failed, loaded_image_index;
wire [31:0] bank_meta0, bank_meta1, bank_meta2, bank_meta3, active_meta;
wire preload_done, preload_busy, display_req_toggle, display_ack_toggle;
wire [1:0] display_req_bank;
wire [31:0] display_req_meta;
wire display_req_view;
wire [7:0] bank_error;

wire bridge_write_ack, bridge_write_finish;
reg bridge_done_t;
reg wr_ack_s1, wr_ack_s2;
always @(posedge ext_mem_clk or negedge rst_mem_n)
    if (!rst_mem_n) bridge_done_t<=1'b0;
    else if (bridge_write_finish) bridge_done_t<=~bridge_done_t;
always @(posedge sd_card_clk or negedge rst_sd_n)
    if (!rst_sd_n) begin wr_ack_s1<=0;wr_ack_s2<=0;end
    else begin wr_ack_s1<=bridge_write_ack;wr_ack_s2<=wr_ack_s1;end
assign sd_card_write_req_ack=wr_ack_s2;

// 81 stage C: one current-theme package in the reserved SDRAM partition.
wire anim_bridge_req,anim_bridge_we,anim_busy,anim_cache_valid,anim_fifo_full;
wire [31:0] anim_bridge_data;
wire [3:0] anim_state;
wire [7:0] anim_error;
wire [1:0] anim_cache_theme;    // 86-a1: 缓存归属主题
wire [19:0] anim_write_words;   // 86-a1: 补齐后写桥长度(按包合同)
reg  permit_c1,permit_c2;       // 86-a1-02: preload_done&&!preload_busy -> clk 域 2FF
wire [19:0] anim_words;
// V17 boot uses bank3 before the first rain package. Main frame banks stay intact.
reg boot_loading,boot_resident,boot_failed;
wire boot_wait_expired;
// Bounded asset-load watchdog:2^30/50MHz=21.47483648s, no exact-second UI contract.
boot_load_watchdog u_boot_watchdog(.clk(sd_card_clk),.rst(~rst_sd_n),
 .enable(boot_loading),.expired(boot_wait_expired));
wire boot_fault,boot_audio_active,boot_sample_tick;
wire [31:0] boot_audio_pcm;
wire boot_rd_req,boot_rd_ack,boot_rd_finish,boot_rd_valid;
wire [20:0] boot_rd_addr;
reg boot_done_s1,boot_done_s2;
always @(posedge sd_card_clk or negedge rst_sd_n)begin
 if(!rst_sd_n)begin boot_loading<=1;boot_resident<=0;boot_failed<=0;
  boot_done_s1<=0;boot_done_s2<=0;end
 else begin
  boot_done_s1<=volume_startup_ready;boot_done_s2<=boot_done_s1;
  if(boot_loading)begin
   if(anim_cache_valid && anim_cache_theme==0 && !anim_busy)begin boot_loading<=0;boot_resident<=1;end
   else if((anim_error!=0 && !anim_busy) || (boot_wait_expired && !anim_bridge_owner))begin
    boot_loading<=0;boot_failed<=1;
   end
  end
 end
end

wire bmp_bridge_req,bmp_bridge_we;
wire [31:0] bmp_bridge_data;
reg anim_command_toggle,anim_cancel_toggle;
wire ir_anim_req;
wire ir_timer_req;

wire [1:0] focus_choice;
wire [3:0] focus_mt,focus_mu,focus_st,focus_su,focus_fade;
wire [5:0] focus_bright;
wire focus_start_tg,focus_sel_tg,focus_ok_tg,focus_finish;
wire focus_select=focus_mode==3'd1;
reg fs_c1,fs_c2,fs_h,fo_c1,fo_c2,fo_h,fsel_c1,fsel_c2;
reg fc_tg;reg [2:0] fc_payload;reg fa_c1,fa_c2;
reg fc_v1,fc_v2,fc_seen,fc_ack;reg [2:0] focus_command;
reg focus_cmd_valid;
reg focus_finish_tg,focus_frame_tg;
reg finish_c1,finish_c2,finish_ch;

always @(posedge clk or negedge rst_sys_n)
 if(!rst_sys_n)begin reminder_c1<=0;reminder_c2<=0;end
 else begin reminder_c1<=focus_reminder;reminder_c2<=reminder_c1;end
wire finish_stop=finish_c2!=finish_ch;
always @(posedge clk or negedge rst_sys_n)
 if(!rst_sys_n)begin finish_c1<=0;finish_c2<=0;finish_ch<=0;end
 else begin finish_c1<=focus_finish_tg;finish_c2<=finish_c1;finish_ch<=finish_c2;end
wire focus_start_sys=fs_c2!=fs_h;
wire focus_ok_sys=fo_c2!=fo_h;
wire ir_focus_capture=fsel_c2;
reg focus_scene_v1,focus_scene_v2,focus_busy_v1,focus_busy_v2;
reg focus_run_v1,focus_run_v2;
wire focus_wait_sys;
reg focus_disp_c1,focus_disp_c2;
wire focus_scene_start,scene_start_failed;
wire scene_leave_req=local_next || (ir_action_valid && !ir_focus_capture && !brw_q2 &&
                                  (ir_action==3'd5 || ir_action==3'd6));
scene_start_latch u_focus_scene_request(.clk(clk),.rst(~rst_sys_n),
 .start_pulse(focus_start_sys),.scene_on(focus_scene_sys),
 .cancel(scene_start_failed || ir_anim_req || scene_leave_req || (ir_action_valid && ir_action==2 && !ir_focus_capture)),
 .enable(!brw_q2 && !focus_disp_c2),.pending(focus_wait_sys),.request(focus_scene_start));
always @(posedge clk or negedge rst_sys_n)begin
 if(!rst_sys_n)begin fs_c1<=0;fs_c2<=0;fs_h<=0;fo_c1<=0;fo_c2<=0;fo_h<=0;fsel_c1<=0;fsel_c2<=0;
  fc_tg<=0;fc_payload<=0;fa_c1<=0;fa_c2<=0;end
 else begin fs_c1<=focus_start_tg;fs_c2<=fs_c1;fs_h<=fs_c2;
  fo_c1<=focus_ok_tg;fo_c2<=fo_c1;fo_h<=fo_c2;fsel_c1<=focus_select;fsel_c2<=fsel_c1;
  fa_c1<=fc_ack;fa_c2<=fa_c1;
  if(fc_tg==fa_c2)begin
   if(ir_timer_req)begin fc_payload<=1;fc_tg<=~fc_tg;end
   else if(ir_anim_req)begin fc_payload<=6;fc_tg<=~fc_tg;end
   else if(ir_action_valid)begin
    if(ir_focus_capture)case(ir_action)
     5:begin fc_payload<=2;fc_tg<=~fc_tg;end
     6:begin fc_payload<=3;fc_tg<=~fc_tg;end
     1:begin fc_payload<=4;fc_tg<=~fc_tg;end
     2:begin fc_payload<=5;fc_tg<=~fc_tg;end
     default:;
    endcase
    else if(ir_action==2)begin fc_payload<=6;fc_tg<=~fc_tg;end
    else if(ir_action==1)begin fc_payload<=4;fc_tg<=~fc_tg;end
   end
  end
 end
end
always @(posedge clk or negedge rst_sys_n)
 if(!rst_sys_n)begin focus_disp_c1<=0;focus_disp_c2<=0;end
 else begin focus_disp_c1<=display_busy;focus_disp_c2<=focus_disp_c1;end
reg focus_rem_v1,focus_rem_v2;
reg focus_vs_d;
always @(posedge video_clk or negedge rst_pix_n)begin
 if(!rst_pix_n)begin fc_v1<=0;fc_v2<=0;fc_seen<=0;fc_ack<=0;focus_command<=0;focus_cmd_valid<=0;
  focus_scene_v1<=0;focus_scene_v2<=0;focus_busy_v1<=0;focus_busy_v2<=0;focus_run_v1<=0;focus_run_v2<=0;
  focus_rem_v1<=0;focus_rem_v2<=0;focus_vs_d<=0;focus_finish_tg<=0;focus_frame_tg<=0;end
 else begin fc_v1<=fc_tg;fc_v2<=fc_v1;focus_cmd_valid<=0;focus_vs_d<=vs_w;
  focus_scene_v1<=focus_scene_sys;focus_scene_v2<=focus_scene_v1;
  focus_busy_v1<=display_busy;focus_busy_v2<=focus_busy_v1;
  focus_rem_v1<=focus_reminder;focus_rem_v2<=focus_rem_v1;focus_run_v1<=theme_play;focus_run_v2<=focus_run_v1;
  if(fc_v2!=fc_seen)begin focus_command<=fc_payload;focus_cmd_valid<=1;fc_seen<=fc_v2;fc_ack<=fc_v2;end
  if(focus_finish)focus_finish_tg<=~focus_finish_tg;
  if(focus_frame)focus_frame_tg<=~focus_frame_tg;
 end
end
pomodoro_ctrl u_focus_timer(.clk(video_clk),.rst_n(rst_pix_n),.frame_tick(focus_frame),
 .cmd_valid(focus_cmd_valid),.cmd(focus_command),.scene_on(focus_scene_v2),
 .completion_ready(!focus_scene_v2 && !dyn_active_video),.play_ready(obs_wav_active_v),.start_permit(!active_thumbnail && !focus_busy_v2),.show_info(osd_show_s2),
 .ui_mode(focus_mode),.focus(focus_choice),.min_t(focus_mt),.min_u(focus_mu),.sec_t(focus_st),.sec_u(focus_su),
 .fade(focus_fade),.border_bright(focus_bright),.start_tg(focus_start_tg),.sel_tg(focus_sel_tg),.ok_tg(focus_ok_tg),.finished(focus_finish));

wire scene_retry_req;   // 85-a1: 场景层手动起载脉冲(S_IDLE 未就绪按4且装载器闲)
// ---- 82-a1: night dynamic scene control (enter/exit via digit 4) ----
reg  [1:0]  wave_theme_v1, wave_theme_v2;      // 84-A1: 波形主题色跨域 2FF (95-a1 声明前置: u_night 钉常量后首个使用点在上方)
wire aud_only_sel;                  // 选中主题非雨巷(准静态, 控制器内 2FF)
wire night_busy_pix,night_underflow;
reg dyn_active_sd1, dyn_active_sd2;      // -> sd_card_clk consumers
reg dyn_audio_sd1, dyn_audio_sd2;        // 95-a1: 音频-only 场景 -> sd 域
wire dyn_active_px2,dyn_owner_m2,night_grant_pix;
reg [1:0] scene_status_sd1,scene_status_sd2;
always @(posedge sd_card_clk or negedge rst_sd_n)
    if(!rst_sd_n)begin scene_status_sd1<=0;scene_status_sd2<=0;end
    else begin scene_status_sd1<={night_underflow,dyn_active_video};scene_status_sd2<=scene_status_sd1;end
always @(posedge sd_card_clk or negedge rst_sd_n)
    if(!rst_sd_n)begin dyn_active_sd1<=0;dyn_active_sd2<=0;dyn_audio_sd1<=0;dyn_audio_sd2<=0;end
    else begin dyn_active_sd1<=dyn_active;dyn_active_sd2<=dyn_active_sd1;
               dyn_audio_sd1<=dyn_audio;dyn_audio_sd2<=dyn_audio_sd1;end
night_scene_ctrl u_scene(
    .clk(clk),.rst(~rst_sys_n),
    .anim_req((ir_anim_req && !ir_focus_capture && !reminder_c2) || (finish_stop && focus_scene_sys)),.mode_req(1'b0),   // 92-a4: #=anim; 装载中取消只剩菜单入口
    .start_req(focus_scene_start),.leave_req(scene_leave_req),.request_failed(scene_start_failed),
    .load_failed(anim_error!=8'd0 && !anim_busy),
    .menu_req(ir_action_valid && ir_action==2'd2 && !ir_focus_capture),
    .night_ready(night_ready_sd),.night_selected(night_selected_sd),.anim_busy(anim_busy),
    .display_busy(display_busy),.in_menu(display_req_view),
    .engine_busy(night_busy_pix),
    .audio_only(aud_only_sel),   // 95-a1 方案B: 晨/夜 # = 音频-only 场景
    .dyn_audio(dyn_audio),
    .load_permit(permit_c2),
    .take_req(scene_take),.dyn_request(dyn_request),.dyn_active(dyn_active),.menu_resume(scene_menu_resume),
    .retry_req(scene_retry_req));
always @(posedge clk or negedge rst_sys_n)
  if(!rst_sys_n)permit_c1<=1'b0;
  else permit_c1<=anim_preload_ok;
always @(posedge clk or negedge rst_sys_n)
  if(!rst_sys_n)permit_c2<=1'b0;
  else permit_c2<=permit_c1;
always @(posedge clk or negedge rst_sys_n)
  if(!rst_sys_n)begin anim_command_toggle<=0;anim_cancel_toggle<=0;end
  else begin
    // 85-a1: 装载触发改为两条——①主题提交自动预载(装载器 auto_arm 口, 见
    // sd_card_bmp_m0 接线) ②场景层 retry_req(数字4 手动起载/失败重试)。
    // 旧"ir_anim_req 直接打命令"退役: 装载中按 4 由场景层锁存, 不再变成取消。
    if(scene_retry_req)anim_command_toggle<=~anim_command_toggle;
    if(ir_action_valid && ir_action==2 && !ir_focus_capture)anim_cancel_toggle<=~anim_cancel_toggle;
  end
// 86-a1-02: 写 mux 按装载器桥所有权(真实事务窗口)选择, 不用整个 FSM 的
// busy——WAIT_BUS 等许可期间不屏蔽 BMP; 已开始的动画写事务完整退役后才归还。

assign sd_card_write_req=anim_bridge_owner ? anim_bridge_req : bmp_bridge_req;
assign sd_card_write_en=anim_bridge_owner ? anim_bridge_we : bmp_bridge_we;
assign sd_card_write_data=anim_bridge_owner ? anim_bridge_data : bmp_bridge_data;

four_bank_load #(.BANK_COUNT(3)) u_banks(
    .clk(sd_card_clk),.rst(~rst_sd_n),.image_count(image_count),
    .source_idle(sd_reader_idle && !boot_loading),.scan_busy(sd_scan_busy),.aud_busy(aud_busy),
    .source_done(bank_source_done),.source_error(sd_load_error | bmp_trunc_ev),
    .source_width({6'd0,bmp_img_width[9:0]}),.source_height({6'd0,bmp_img_height[9:0]}), // Valid BMP headers guarantee1..1023 before source_done/meta commit.
    .source_write_req(raw_write_req),.source_pixel(raw_pixel),.source_data(raw_pixel_data),
    .bridge_ack(wr_ack_s2),.bridge_done_toggle(bridge_done_t),
    .source_start(bank_load_start),.source_abort(bank_load_abort),.load_bank(load_bank),
    .bridge_req(bmp_bridge_req),.bridge_pixel(bmp_bridge_we),.bridge_data(bmp_bridge_data),
    .bank_valid(bank_valid),.bank_failed(bank_failed),
    .meta0(bank_meta0),.meta1(bank_meta1),.meta2(bank_meta2),.meta3(bank_meta3),
    .preload_done(preload_done),.busy(preload_busy),.error_code(bank_error));

// ---- 75-a2: 主题音画绑定互连(枚举绑定 + 音频控制, 全 sd_card_clk 域) ----
wire [3:0] theme_img_found, theme_img_dup, theme_audio_valid, theme_dup;
wire [1:0] theme_bank0, theme_bank1, theme_bank2, theme_bank3;
wire [2:0] bank_theme0, bank_theme1, bank_theme2, bank_theme3;
wire [1:0] theme_slot0, theme_slot1, theme_slot2, theme_slot3;
wire [1:0]  theme_track, theme_track_sel;
wire        aud_eot;
wire [1:0]  theme_active;
wire        theme_active_valid, theme_commit;
// 82-a1: night scene entry condition (all signals sd_card_clk domain)
// 86-a1: 动态主题推广(T0 晨光列车 + T2 夜景两套已确认包; T1 雨无包不参与)
// 88-A1: T1 雨巷加入双元素(A1-1 先猫伞, A1-2 雨幕)
wire [1:0] anim_bank_sel = theme_active==2'd0 ? theme_bank0 :
                           theme_active==2'd1 ? theme_bank1 : theme_bank2;
wire       anim_found    = theme_active==2'd0 ? theme_img_found[0] :
                           theme_active==2'd1 ? theme_img_found[1] : theme_img_found[2];
// 95-a1 方案B: 非雨巷主题的 # 走音频-only 场景(音乐+可视化, 画面保持静态)。
assign aud_only_sel = night_selected_sd && (theme_active!=2'd1);
assign night_selected_sd = theme_active_valid &&
                    (theme_active==2'd0 || theme_active==2'd1 || theme_active==2'd2)
                    && !display_req_view && anim_found
                    && (anim_bank_sel!=2'd3) && bank_valid[anim_bank_sel];
// 86-a1-02(外审三轮): 自动预载触发必须等三张 BMP 开机预载完成——
// 否则开机第一张(晨光)即 arm, 装载器 WAIT_BUS 假 busy 抢走 SDRAM 写通道,
// 饿死剩余 BMP(板现象: 晨缩略图正常另两主题黑框且被失败掩码挡住)。
assign anim_preload_ok = preload_done && !preload_busy;   // sd 域
// 缓存归属主题必须与当前全屏主题一致(外审规则3: 按4核对缓存主题==画面主题)
assign night_ready_sd = anim_cache_valid && (anim_cache_theme==theme_active)
                    && night_selected_sd;
wire [3:0]  theme_img_ok_mask, theme_aud_ok_mask;
wire [1:0]  theme_err;

sd_card_bmp #(.RAIN_AUDIO_LOOP(1),.FOUR_BANK(1),.BANK_COUNT(3),.COMPACT_TABLE(1),.NIGHT_LOAD(1),.MEDIA_THEME_SWAP12(1),.CANONICAL_THEME(1)) sd_card_bmp_m0(
	.clk                        (sd_card_clk              ),   // 50M (sys_pll C0)
	.rst                        (~rst_sd_n ),                 // 51-S1: sd 域复位(原裸 ~rst_n)
	.next_req                   (sd_next_req              ), // 54-A1: 控制层请求(原为模块内部生成)
	.reload_req                 (sd_reload_req            ),
	.reader_idle                (sd_reader_idle           ),
	.scan_busy                  (sd_scan_busy             ),
	.load_error                 (sd_load_error            ),
	.dbg_skip_bmp               (sd_dbg_skip_bmp          ),
	.wav_count                  (wav_count                ), // P5a Step3: WAV 曲数(音频模式 digit3 显示)
	.wav_scan_done              (wav_scan_done            ), // P5a Step3: WAV 头扫描完成
	// 38 D09-S1: WAV 播放器接线
	.aud_mode_audio             (mode_audio               ),
	.aud_play_toggle            (aud_play_toggle          ),
	.aud_track_next             (aud_track_next           ),
	.aud_track_prev             (aud_track_prev           ),   // 92-a3: 音频模式 IR LEFT 上一曲
	.aud_fifo_afull             (aud_fifo_afull           ),
	.aud_buf_data               (aud_buf_data             ),
	.aud_buf_wr                 (aud_buf_wr               ),
	.aud_busy                   (aud_busy                 ),   // 54-A1 起另作控制层门控输入(原仅观测)
	.aud_state                  (aud_state                ),
	.aud_track                  (aud_track                ),
	.aud_frames                 (aud_frames               ),
	.aud_err                    (aud_err                  ),
	.state_code                 (state_code               ),
	.img_width                  (bmp_img_width            ),
	.img_height                 (bmp_img_height           ),
	.dbg_state                  (sd_dbg_state             ),
	.bmp_error                  (bmp_err_code             ), // 48-S1/S2: 错误码直通 -> error_collect 0x11
	.bmp_trunc                  (bmp_trunc_ev             ), // 48-S2: 截断哨兵直通 -> error_collect 0x04
	.load_req_toggle            (sd_load_req_t            ), // 54-A3: 装载事件契约(写帧开始)
	.load_done_toggle           (sd_load_done_t           ), // 54-A3: 装载事件契约(帧完成提交)
	.write_req                  (raw_write_req            ),
	.write_req_ack              (sd_card_write_req_ack    ),
	.write_en                   (raw_pixel                ),
	.write_data                 (raw_pixel_data           ),
	.image_count                (image_count              ),
	.image_index                (loaded_image_index       ),
	.busy                       (sd_busy                  ), // 观测口(54-A3 起转场/提交/开机改锚 load_active_*)
	.SD_nCS                     (sd_ncs                   ),
	.SD_DCLK                    (sd_dclk                  ),
	.SD_MOSI                    (sd_mosi                  ),
	.SD_MISO                    (sd_miso                  ),
	// 54-A6-S1: fss(第 4 消费者)观测出口 -> 串口 MNT= 字段(只观测不消费)
	.fss_mnt_ok                 (fss_mnt_ok               ),
	.fss_mnt_err                (fss_mnt_err              ),
	.fss_tbl_count              (fss_tbl_count            ),
	.wav_scan_guard             (wav_scan_guard           ),
    .bank_load_start(bank_load_start),.bank_load_index(load_bank),
    .bank_load_abort(bank_load_abort),.bank_source_done(bank_source_done),
    .theme_img_found(theme_img_found),.theme_img_dup(theme_img_dup),
    .theme_bank0(theme_bank0),.theme_bank1(theme_bank1),
    .theme_bank2(theme_bank2),.theme_bank3(theme_bank3),
    .bank_theme0(bank_theme0),.bank_theme1(bank_theme1),
    .bank_theme2(bank_theme2),.bank_theme3(bank_theme3),
    .theme_audio_valid(theme_audio_valid),.theme_dup(theme_dup),
    .theme_slot0(theme_slot0),.theme_slot1(theme_slot1),
    .theme_slot2(theme_slot2),.theme_slot3(theme_slot3),
    .rain_loop_enable(dyn_active_sd2 && !focus_reminder && theme_active==2'd1 && theme_track_sel_valid),
    .theme_play(focus_audio_play),.theme_track(focus_audio_track),
    .theme_track_load(focus_audio_load),
    .theme_track_sel_valid(focus_audio_sel_valid),.theme_track_sel(focus_audio_sel),
    .aud_eot(aud_eot),
    .anim_command_toggle(boot_loading ? 1'b0:anim_command_toggle),.anim_cancel_toggle(boot_loading ? 1'b0:anim_cancel_toggle),
    .anim_can_start(boot_loading ? wav_scan_done:(preload_done && !preload_busy && !display_busy && boot_done_s2)),
    // 85-a1: 夜景静态图提交=自动预装载; 主题/菜单过渡=在飞装载取消(防 BMP 写桥饿死)
    .anim_auto_arm(boot_loading ? wav_scan_done:(night_selected_sd && anim_preload_ok && theme_active==2'd1 && boot_done_s2)),   // 95-a1: 预装仅雨巷(方案B)
    .anim_transition_busy(boot_loading ? 1'b0:display_busy),
    .anim_theme(boot_loading ? 2'd0:2'd1),.anim_theme_valid(boot_loading || theme_active_valid),.anim_in_menu(!boot_loading && (display_req_view || !boot_done_s2)),   // 95-a1 方案B: 装载器钉雨巷(折叠 T0/T2 包常量)
    .anim_bridge_ack(wr_ack_s2),.anim_bridge_done(bridge_done_t),.anim_fifo_full(anim_fifo_full),
    .anim_bridge_req(anim_bridge_req),.anim_bridge_we(anim_bridge_we),.anim_bridge_data(anim_bridge_data),
    .anim_busy(anim_busy),.anim_cache_valid(anim_cache_valid),
    .anim_cache_theme(anim_cache_theme),.anim_write_words(anim_write_words),
    .anim_bridge_owner(anim_bridge_owner),
    .anim_state(anim_state),.anim_error(anim_error),.anim_words(anim_words)
);

// ---- 54-A1: 播放器控制层(自 sd_card_bmp 整体拆出; 讲义 control 层对位) ----
// 毫秒时基(51-F1 字面量)/3s 轮播门控(51-F2 寄存切割)/手动自动模式(SW3 消抖
// 随迁)/48-S1 恢复策略/52-D3 观测仪 全部在此, 逐字迁出语义不变(历史锚点见
// 该模块文件头)。sw_mode/key_next/period_ms 三个策略口自 sd_card_bmp 移到此处。
// S3 uses explicit key commands; preload no longer opens the grid automatically.
reg thumb_error_sd1,thumb_error_sd2;
always @(posedge sd_card_clk or negedge rst_sd_n)
    if(!rst_sd_n)begin
        thumb_error_sd1<=0;thumb_error_sd2<=0;
    end else begin
        thumb_error_sd1<=thumb_underflow;thumb_error_sd2<=thumb_error_sd1;
    end
four_bank_player #(.PERIOD_BITS(17),.THUMBNAIL(1),.INTERACTIVE(1),.THREE_MENU(1),.STATIC_CONFIRM(1)) u_ctrl(
    .clk(sd_card_clk),.rst(~rst_sd_n),.sw_mode(carousel_manual),.key_next(1'b0),   // 79-a1-07: SW3 释放; clk 域 FF 直喂, u_ctrl 内部 ax_debounce 即 CDC 同步器(当年 RAW 拨码同机制)
    .period_ms(period_ms_sd),.aud_busy(interval_sd_block || aud_busy || anim_busy || dyn_active_sd2 || dyn_audio_sd2),.preload_done(preload_done),
    .bank_valid(bank_valid),.meta0(bank_meta0),.meta1(bank_meta1),
    .meta2(bank_meta2),.meta3(bank_meta3),
    .select_valid(1'b0),.select_bank(2'd0),.select_view(1'b0),
    .image_toggle(image_toggle),.image_command(image_command),.mode_audio(mode_audio),
    .menu_bank0(theme_img_found[0] ? theme_bank0 : 2'd3),.menu_bank1(theme_img_found[1] ? theme_bank1 : 2'd3),.menu_bank2(theme_img_found[2] ? theme_bank2 : 2'd3),
    .image_ack(image_ack),.image_locked(image_locked),.focus_gray(focus_gray),
    .image_cancel(image_cancel),.theme_busy(theme_transaction_busy),
    .focus_toggle(focus_toggle),.focus_ack(focus_ack),
    .ack_toggle(display_ack_toggle),
    .request_toggle(display_req_toggle),.request_bank(display_req_bank),
    .request_meta(display_req_meta),.request_view(display_req_view),
    .confirm_stb(theme_confirm_stb),.confirm_bank(theme_confirm_bank),   // 75-a2
    .ui_nav_tg(ui_nav_tg),.ui_ok_tg(ui_ok_tg),   // 91: 菜单音效事件
    .auto_mode(auto_mode),.busy(display_busy),
    .last_period_ms(ms_peak_w));
assign sd_dbg_skip=bank_failed;

// ---- 75-a2: 主题提交 FSM(寄宿 four_bank_load.v): 确认->停旧音频->等图片事务
// ->起主题 WAV->提交 active_theme; 普通切图只跟随画面更新 active_theme。 ----
// 91: 菜单音效事件 toggle(u_ctrl SD 域翻转 -> 桥内合成器 3FF 消沿)
pomodoro_audio u_focus_audio(.clk(sd_card_clk),.rst(~rst_sd_n),.finish_tg(focus_finish_tg),.frame_tg(focus_frame_tg),
 .scene_on(dyn_active_sd2 || dyn_audio_sd2),.cancel_tg(anim_cancel_toggle),.reminder_valid(theme_audio_valid[3]),.aud_busy(aud_busy),.aud_eot(aud_eot),
 .base_play(theme_play),.base_track(theme_track),.base_sel(theme_track_sel),.reminder_track(theme_slot3),.base_load(theme_track_load),.base_sel_valid(theme_track_sel_valid),
 .play(focus_audio_play),.load(focus_audio_load),.sel_valid(focus_audio_sel_valid),.track(focus_audio_track),.sel(focus_audio_sel),.reminder_active(focus_reminder));
// Hold only normal scene audio for seven display frames after stop.
// Cancel/menu/transition/reminder bypass the tail, preserving ownership changes.
wire theme_scene_soft;
theme_audio_tail u_theme_tail(.clk(sd_card_clk),.rst_n(rst_sd_n),
 .scene(dyn_active_sd2 || dyn_audio_sd2),.frame_tg(focus_frame_tg),
 .cancel(display_req_view || display_busy || focus_reminder || theme_confirm_stb),.scene_hold(theme_scene_soft));
theme_player u_theme(
    .clk(sd_card_clk),.rst(~rst_sd_n),
    .theme_img_found(theme_img_found),
    .theme_bank0(theme_bank0),.theme_bank1(theme_bank1),
    .theme_bank2(theme_bank2),.theme_bank3(theme_bank3),
    .bank_theme0(bank_theme0),.bank_theme1(bank_theme1),
    .bank_theme2(bank_theme2),.bank_theme3(bank_theme3),
    .theme_audio_valid(theme_audio_valid),
    .theme_slot0(theme_slot0),.theme_slot1(theme_slot1),
    .theme_slot2(theme_slot2),.theme_slot3(theme_slot3),
    .bank_valid(bank_valid),
    .confirm_stb(theme_confirm_stb),.confirm_bank(theme_confirm_bank),
    .display_busy(display_busy),.display_bank(display_req_bank),
    .aud_busy(aud_busy),.aud_eot(aud_eot),.wav_count(wav_count),
    .scene_on(theme_scene_soft),   // 111-a2: bounded normal-theme fade tail
    .theme_play(theme_play),.theme_track(theme_track),
    .theme_track_load(theme_track_load),
    .theme_track_sel_valid(theme_track_sel_valid),.theme_track_sel(theme_track_sel),
    .active_theme(theme_active),.active_theme_valid(theme_active_valid),
    .theme_img_ok_mask(theme_img_ok_mask),.theme_aud_ok_mask(theme_aud_ok_mask),
    .theme_commit(theme_commit),.theme_err(theme_err),.transaction_busy(theme_transaction_busy)
);

// ---- 37 D04-S1 货架例化已于 54-A6-S1 撤销 ----
// fat32_volume_scanner 已转正为第 4 个 SD 读总线消费者(SCAN_EN=1), 例化随
// 总线互连移入 sd_card_bmp(仲裁器最低优先级独占窗口, 只观测不消费);
// 观测出口 fss_mnt_ok/fss_mnt_err/fss_tbl_count 经本层直挂串口 MNT= 字段。
// 历史证据(37 D04-S1 货架期): 等价性在 sim/tb_fat32_scanner.v(A1..A8 全过)。

// ---- 48-S5[A] 货架例化 u_bmpdec_shelf 已于 56-S1-2 摘除 ----
// 56 审计复核: 本轮(56-S1-0) report_area 分层表无 u_bmpdec_shelf 条目 = 零贡献仍成立;
// 且解码器正身早在 48-S5[B] 接进 bmp_read(u_dec), 货架实例纯冗余。文件本体
// src/image/bmp24_decoder.v 仍登记在 .al(正身依赖, 不可摘), 单元 TB 保留
// = sim/tb_bmp24_decoder.v(字节流直喂, 全 8 错误码/截断保险丝/真实尺寸档)。


// 105_a1_08: disable unused six-digit display; preserve HDMI/VGA/common video.
assign seg_sel=6'b111111;
assign seg_data=8'hff;

wire hs_0;
wire vs_0;
wire de_0;
wire img_0;
reg thumb_vs_d;
always @(posedge video_clk or negedge rst_pix_n)
    if(!rst_pix_n)thumb_vs_d<=0;else thumb_vs_d<=vs_0;
wire menu_cache_we; wire [1:0] menu_cache_tile; wire [10:0] menu_cache_addr,menu_cache_raddr;
wire [23:0] menu_cache_data,menu_q0,menu_q1,menu_q2;
wire menu_req_u; wire [20:0] menu_addr_u;
// 103-a1: continuous transitions own existing cache c0/c2 only while static.
wire fx_owner,fx_visible,fx_push,fx_reverse,fx_primed,fx_bad,fx_pending;
wire [1:0] fx_new_bank;wire [9:0] fx_progress;
wire fx_mem_busy,fx_req,fx_we;wire [20:0] fx_addr;
wire [10:0] fx_wa,fx_ra;wire [1:0] fx_tile;wire [23:0] fx_data,fx_rgb;
reg fx_m1,fx_m2,fx_selected,fx_pending_m1,fx_pending_m2;

always @(posedge ext_mem_clk or negedge rst_mem_n)begin
 if(!rst_mem_n)begin fx_m1<=0;fx_m2<=0;fx_selected<=0;fx_pending_m1<=0;fx_pending_m2<=0;end
 else begin
  fx_m1<=fx_owner;fx_m2<=fx_m1;fx_pending_m1<=fx_pending;fx_pending_m2<=fx_pending_m1;
  if(fx_m2)fx_selected<=1;
  else if(!fx_mem_busy && !fx_req && !fx_we && !fx_pending_m2)fx_selected<=0;
 end
end
always @(posedge video_clk or negedge rst_pix_n)begin
 if(!rst_pix_n)begin fx_owner_d<=0;fx_restore_req<=0;fx_ack1<=0;fx_ack2<=0;fx_hide<=0;end
 else begin
  fx_owner_d<=fx_owner;fx_ack1<=full_read_ack;fx_ack2<=fx_ack1;
  if(fx_owner_d && !fx_owner)fx_restore_req<=1;
  else if(fx_ack2)fx_restore_req<=0;
  if(thumb_vs_d && !vs_0)fx_hide<=fx_owner || fx_visible;
 end
end
theme_transition_video #(.KIND(3)) u_transition(
 .mem_clk(ext_mem_clk),.mem_rst(~rst_mem_n),.pix_clk(video_clk),.pix_rst(~rst_pix_n),
 .enable(fx_owner),.frame_start(thumb_vs_d && !vs_0),.de(de_0),.hpos(hpos_d),.vpos(vpos_d),
 .read_hpos(read_hpos),.read_vpos(read_vpos),.read_en(video_read_en),
 .old_bank(active_bank),.new_bank(fx_new_bank),.progress(fx_progress),.reverse(fx_reverse),.push_mode(fx_push),
 .grant_mem(thumb_grant),.shared_ack(thumb_ack),.shared_finish(thumb_finish),.rd_valid(thumb_data_valid),.rd_data(Sdr_rd_dout),
 .shared_req(fx_req),.shared_addr(fx_addr),.busy(fx_mem_busy),.cache_we(fx_we),.cache_tile(fx_tile),.cache_addr(fx_wa),
 .cache_data(fx_data),.cache_raddr(fx_ra),.q_old(menu_q0),.q_new(menu_q2),.rgb(fx_rgb),.underflow(fx_bad),.primed(fx_primed),.pending_pix(fx_pending));
night_scene_link #(.CONTINUOUS(1)) u_scene_link(
    .mem_clk(ext_mem_clk),.mem_rst(~rst_mem_n),.pix_clk(video_clk),.pix_rst(~rst_pix_n),
    .scene_lock(dyn_active),.render_active(dyn_active_video),.menu_view(read_thumbnail || fx_owner),.transition_visible(fx_visible),
    .grant_mem(thumb_grant),.raster_req(video_read_req || fx_restore_req),.full_ack(full_read_ack),
    .pixel_pop(video_read_en),.owner_mem(dyn_owner_m2),.owner_pix(dyn_active_px2),
    .grant_pix(night_grant_pix),.full_req(scene_full_req),
    .raster_ack(video_read_req_ack),.full_pop(scene_full_pop));
three_menu_video u_thumbnail(
    .mem_clk(ext_mem_clk),.mem_rst(~rst_mem_n),.pix_clk(video_clk),.pix_rst(~rst_pix_n),
    .enable(read_thumbnail && !dyn_active_px2),.frame_start(thumb_vs_d && !vs_0),
    .de(de_0),.hpos(hpos_d),.vpos(vpos_d),
    .read_en(video_read_en),.read_hpos(read_hpos),.read_vpos(read_vpos),
    .bank_valid(bank_valid),.menu_bank0(theme_img_found[0] ? theme_bank0 : 2'd3),.menu_bank1(theme_img_found[1] ? theme_bank1 : 2'd3),
    .menu_bank2(theme_img_found[2] ? theme_bank2 : 2'd3),.grant_mem(thumb_grant),
    .shared_ack(thumb_ack),.shared_finish(thumb_finish),
    .rd_valid(thumb_data_valid),.rd_data(Sdr_rd_dout),
    .shared_req(menu_req_u),.shared_addr(menu_addr_u),.fetch_busy(thumb_fetch_busy),
    .grant_pix(thumb_grant_pix),.primed(thumb_primed),.underflow(thumb_underflow),
    .rgb(thumbnail_rgb),
    .cache_we(menu_cache_we),.cache_tile(menu_cache_tile),.cache_addr(menu_cache_addr),
    .cache_data(menu_cache_data),.cache_raddr(menu_cache_raddr),
    .cache_q0(menu_q0),.cache_q1(menu_q1),.cache_q2(menu_q2));
// ---- 82-a1: shared caches + night render engine ----
wire n_we0,n_we1,n_we2; wire [10:0] n_wa0,n_wa1,n_wa2;
wire [23:0] n_wd0,n_wd2; wire [31:0] n_wd1;
wire [10:0] n_ra0,n_ra1,n_ra2; wire [23:0] n_q0,n_q2,night_rgb; wire [31:0] n_q1;
wire night_req_u; wire [20:0] night_addr_u,night_len_u; wire night_mem_busy;
wire night_armed; wire early_de; wire [10:0] early_hpos,early_vpos;
scene_caches u_scaches(
    .mem_clk(ext_mem_clk),.pix_clk(video_clk),
    .owner_m(dyn_owner_m2),.owner_p(dyn_active_px2),
    .m_we(fx_selected ? fx_we:menu_cache_we),.m_tile(fx_selected ? fx_tile:menu_cache_tile),.m_addr(fx_selected ? fx_wa:menu_cache_addr),
    .m_data(fx_selected ? fx_data:menu_cache_data),.m_raddr(fx_owner ? fx_ra:menu_cache_raddr),
    .m_q0(menu_q0),.m_q1(menu_q1),.m_q2(menu_q2),
    .n_we0(n_we0),.n_waddr0(n_wa0),.n_wdata0(n_wd0),
    .n_we1(n_we1),.n_waddr1(n_wa1),.n_wdata1(n_wd1),
    .n_we2(n_we2),.n_waddr2(n_wa2),.n_wdata2(n_wd2),
    .n_raddr0(n_ra0),.n_raddr1(n_ra1),.n_raddr2(n_ra2),
    .n_q0(n_q0),.n_q1(n_q1),.n_q2(n_q2));
night_render #(.RAIN_GROUND(1),.RAIN_FOLIAGE(1)) u_night(  // 95-a1: dyn_theme 钉 2'd1(方案B)   // 86-a1: dyn_theme=wave_theme_v2(video 域 theme_active 2FF, 准静态)
    .mem_clk(ext_mem_clk),.mem_rst(~rst_mem_n),
    .pix_clk(video_clk),.pix_rst(~rst_pix_n),
    .enable(dyn_request),.dyn_theme(2'd1),.grant_pix(night_grant_pix),   // 95-a1 方案B: 引擎钉雨巷(常量折叠 T0/T2 渲染组)
    // 88-A1-02 (board failure fix): rain used to fall into theme_bank2 here
    // (night static bg under the rain cat). Reuse anim_bank_sel -- the same
    // 3-theme bank mux the sd-side gates use; sd-domain quasi-static signal,
    // 2FF'd inside night_render (bank_s1/s2) and latched at engine entry.
    .bg_bank_in(anim_bank_sel),
    .frame_start(thumb_vs_d && !vs_0),
    .early_de(early_de),.early_hpos(early_hpos),.early_vpos(early_vpos),
    .shared_req(night_req_u),.shared_addr(night_addr_u),.shared_len(night_len_u),
    .shared_ack(thumb_ack),.shared_finish(thumb_finish),
    .rd_valid(thumb_data_valid),.rd_data(Sdr_rd_dout),
    .cache_we0(n_we0),.cache_waddr0(n_wa0),.cache_wdata0(n_wd0),
    .cache_we1(n_we1),.cache_waddr1(n_wa1),.cache_wdata1(n_wd1),
    .cache_we2(n_we2),.cache_waddr2(n_wa2),.cache_wdata2(n_wd2),
    .mem_busy(night_mem_busy),
    .active(dyn_active_video),.armed(night_armed),.underflow(night_underflow),
    .busy(night_busy_pix),
    .raddr0(n_ra0),.raddr1(n_ra1),.raddr2(n_ra2),
    .q0(n_q0),.q1(n_q1),.q2(n_q2),.rgb(night_rgb));
assign thumb_req = dyn_owner_m2 ? night_req_u : fx_selected ? fx_req:menu_req_u;
assign thumb_addr = dyn_owner_m2 ? night_addr_u : fx_selected ? fx_addr:menu_addr_u;
wire [20:0] thumb_len_mux = dyn_owner_m2 ? night_len_u : 21'd1024;

video_timing_data video_timing_data_m0
(
	.video_clk                  (video_clk                ),
	.rst                        (~rst_pix_n    ),             // 51-S1: video 域复位(原裸 ~rst_n)
	.read_req                   (video_read_req           ),
	.read_req_ack               (video_read_req_ack       ),
	//.read_en                    (video_read_en            ),
	//.read_data                  (video_read_data          ),
	.hs                         (hs_0                       ),
	.vs                         (vs_0                       ),
	.de                         (de_0                         ),
	.img_active                 (img_0                       ),
	.hpos                       (hpos_d                     ),
	.vpos                       (vpos_d                     )
	//.vout_data                  (vout_data                )
);
video_delay video_delay_m0
(
    .video_clk                  (video_clk                ),
	.rst                        (~rst_pix_n    ),             // 51-S1: video 域复位(原裸 ~rst_n)
    .read_en					(video_read_en),
    .read_hpos                  (read_hpos),
    .read_vpos                  (read_vpos),
    .read_data					(dyn_active_video ? night_rgb :
                                 read_thumbnail ? thumbnail_rgb : fx_visible ? fx_rgb:video_read_data[31:8]),
    .early_en                   (early_de),
    .early_hpos                 (early_hpos),
    .early_vpos                 (early_vpos),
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

// 73-A2: fixed fade-out / black-frame commit / fade-in.
// 102-a1-02: all switches released, LEDs idle (board LEDs active-high).
assign led = 4'b0000;
// UART REG retains the low bit of the displayed bank; IMG carries the full ID.
wire disp_region = active_bank[0];
// 转场状态机
wire       tr_swap;
wire [8:0] tr_alpha;
wire [2:0] tr_dbg;
four_bank_display #(.THUMBNAIL(1),.CONTINUOUS(1)) u_bank_display(
    .clk(video_clk),.rst(~rst_pix_n),.vs(vs_0),
    .prepare_tick((vpos_r==11'd300) && (hpos_r==11'd0)),
    .read_ack(full_read_ack),
    .request_toggle(display_req_toggle),.request_bank(display_req_bank),
    .request_meta(display_req_meta),.request_view(display_req_view),
    .thumbnail_ready(thumb_primed),.ack_toggle(display_ack_toggle),
    .read_thumbnail(read_thumbnail),.active_thumbnail(active_thumbnail),
    .read_bank(read_bank),.active_bank(active_bank),.active_meta(active_meta),
    .have_image(have_image),.alpha(tr_alpha),.commit(tr_swap),.debug_state(tr_dbg),
    .fx_allowed(preload_done && !preload_busy && !dyn_request && !dyn_active_video),
    .fx_primed(fx_primed),.fx_bad(fx_bad),.fx_blank_tick(vpos_d==11'd627 && hpos_d==11'd0),
    .fx_owner(fx_owner),.fx_visible(fx_visible),.fx_new_bank(fx_new_bank),
    .fx_push(fx_push),.fx_reverse(fx_reverse),.fx_progress(fx_progress));
// Preserve the existing pixel/control pipeline latency through the blend.
wire        hs_b, vs_b, de_b;
wire [10:0] hpos_b, vpos_b;
wire [23:0] rgb_b;
wire [8:0]  blend_alpha = tr_alpha;
av_blend u_blend(
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .alpha                      (blend_alpha  ),
    .rgb_in                     (vout_data),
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

// The inactive grid stage retains its established two-cycle alignment.
// Its mask logic is constant-folded; do not shorten the downstream pipeline.
wire        hs_g, vs_g, de_g;
wire [10:0] hpos_g, vpos_g;
wire [23:0] rgb_g;
grid_mask u_grid(
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .active                     (1'b0         ),
    .cnt                        (9'd0         ),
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

// ---- E4 亮度/对比度调节：插在 grid_mask 与 osd_subtitle 之间 ----
// 七路信号统一 1 拍延迟（av_blend 同款契约）。放在 OSD 叠加之前 => 字幕带/信息条
// 为不透明覆盖，不受调节影响，文字恒定全对比度。两档位=5 时增益 16/16、偏移 0，
// 逐位直通（中性默认，回归基线不变）。
// 档位寄存器在 50M clk 域维护（KEY3/SW4），准静态，2FF 同步进 video 域。
// (声明提前到使用处之前, 避免 Verilog 隐式线网与后置声明冲突)
wire [8:0] bc_v; // {brightness 0..20, contrast 0..10}
function [3:0] auto_gamma_level;
    input [4:0] step;
    begin
        case(step)
            0:auto_gamma_level=0;
            1:auto_gamma_level=1;
            2,3:auto_gamma_level=2;
            4,5:auto_gamma_level=3;
            6,7:auto_gamma_level=4;
            8:auto_gamma_level=5;
            9:auto_gamma_level=6;
            10,11,12:auto_gamma_level=7;
            13,14,15,16,17:auto_gamma_level=8;
            default:auto_gamma_level=9;
        endcase
    end
endfunction
// Share the curve across modes so a manual UP cannot dim an auto-lit image.
wire [3:0] gamma_bright_v=!brightness_auto_v && bc_v[8:4]==5'd20 ?
                          4'd10 : auto_gamma_level(bc_v[8:4]);
wire [15:0] imgw_v, imgh_v;      // BMP 头分辨率 video 域
wire        hs_c, vs_c, de_c;
wire [10:0] hpos_c, vpos_c;
wire [23:0] rgb_c;
bright_contrast u_bc(
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .bright_lvl                 (gamma_bright_v),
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

// ---- OSD scrolling subtitle overlay (extension 1): picture -> dim band -> text ----
// All 7 signals go through the same 2-cycle pipeline inside osd_subtitle, so the
// encoder still sees fully aligned rgb/hs/vs/de/hpos/vpos (data island untouched).
wire        hs_o, vs_o, de_o;
wire poem_sample_valid,poem_playing;
wire rain_scene = dyn_active_video && wave_theme_v2==2'd1 && !active_thumbnail;
wire [10:0] hpos_o, vpos_o;
wire [23:0] rgb_o;
// 40 S1: the bottom strip is arbitrated by SW1 -- image mode keeps the
// scrolling subtitle, audio mode turns it off and the spectrum layer paints
// the bottom instead.  39 did it by covering the strip with an opaque band,
// which hid the picture; the user asked for that band to go (plan card 1/3).
// Using ma_v2 (the video-domain 2FF of mode_audio) keeps this inside the
// pixel clock domain; latency (2 cycles) is unchanged either way.
// 79-a1-04: 红外数字 2 = 信息条+滚动字幕总开关(任意模式, 翻转式, 复位回开=78 观感);
// 有效使能 = 用户开关 & ~active_thumbnail(缩略图强制隐藏的 76 语义保留)。
// 111-a2: digit2 released; retain all existing scene-based HUD visibility.
assign osd_show_s1=1'b1;
assign osd_show_s2=1'b1;
reg corners_hidden_sys;
(* async_reg = "true" *) reg corners_hidden_s1, corners_hidden_s2;
reg corners_hidden_frame;
always @(posedge clk or negedge rst_sys_n) begin
    if (!rst_sys_n) corners_hidden_sys <= 1'b0;
    else if (ir_corner_req) corners_hidden_sys <= ~corners_hidden_sys;
end
always @(posedge video_clk or negedge rst_pix_n) begin
    if (!rst_pix_n) begin
        corners_hidden_s1 <= 1'b0;
        corners_hidden_s2 <= 1'b0;
        corners_hidden_frame <= 1'b0;
    end else begin
        corners_hidden_s1 <= corners_hidden_sys;
        corners_hidden_s2 <= corners_hidden_s1;
        if (focus_frame) corners_hidden_frame <= corners_hidden_s2;
    end
end
remote_volume #(.ZERO_STEP(1)) u_volume(.src_clk(clk),.src_rst_n(rst_sys_n),.key_step(ir_volume_req),.key_mute(1'b0),
 .clk(video_clk),.rst_n(rst_pix_n),.frame_tick(focus_frame),.safe_update(volume_safe),
 .allow(!interval_active && !active_thumbnail && !focus_select && focus_mode!=3'd3 && !fx_hide && !focus_rem_v2),.reminder(focus_rem_v2),
 .level(volume_level),.muted(volume_muted),.changed(volume_changed),.show(volume_show),.gain_shift(volume_gain_shift),.gain_mute(volume_gain_mute),.startup_ready(volume_startup_ready));
unified_hud #(.SHARED_FONT(1),.HELP_META(1),.CORNER_TOGGLE(1),.BRIGHT_20(1)) u_osd(.hide_corners(corners_hidden_frame),.help_meta_active(help_active),.help_meta_id(help_text_id),.help_meta_word(help_text_meta),.shared_addr(shared_hud_addr),.shared_glyph(shared_hud_glyph),
 .volume_show(volume_show && osd_show_s2 && !help_active),.volume_level(volume_level),.volume_muted(volume_muted),
 .environment(th_applied),.theme(active_bank),.carousel_manual(carousel_manual_v2),
 .brightness_auto(brightness_auto_v),.param_contrast(bc_applied[10]),.bright_lvl(bc_v[8:4]),.contrast_lvl(bc_v[3:0]),
 .imgw(imgw_v),.imgh(imgh_v),   // 101-a2-05: HUD 分辨率=当前画面 BMP 头真实值(active_meta 同提交点)
 .clk_pixel(video_clk),.rst_n(rst_pix_n),
 // 105: focus RUN/DONE retain the bottom environment/theme strip.
 // Upper HUD stays hidden to avoid the focus countdown; digit2 remains master.
 .en(osd_show_s2 & ~help_active & ~active_thumbnail & ~focus_select &
     (~(focus_mode==3'd3 || focus_mode==3'd2) | vpos_c[9]) & ~fx_hide),
 .hs_in(hs_c),.vs_in(vs_c),.de_in(de_c),.hpos_in(hpos_c),.vpos_in(vpos_c),.rgb_in(rgb_c),
 .hs_out(hs_o),.vs_out(vs_o),.de_out(de_o),.hpos_out(hpos_o),.vpos_out(vpos_o),.rgb_out(rgb_o)
);

// ---- 61-S2: 状态条第二行准静态量跨域 2FF（clk/sd -> video，au_sync 同款）----
// disp_idx 在 clk(50M) 域（disp_state_track 输出，与画面同提交点），
// state_code/aud_track/aud_state/aud_err 在 sd_card_clk 域，均准静态；
// 模式电平直接复用音频桥的 mode_audio_v（= ma_v2, video 域）。
wire        aud_mode_v;                        // 桥 mode_audio_v 出（下方例化接回）
   // 79-a1-07: 徽章第二行跨域 2FF
reg  [3:0]  l2_idx_v1,  l2_idx_v2;             // disp_idx
reg  [3:0]  l2_stc_v1,  l2_stc_v2;             // state_code
reg  [2:0]  l2_atr_v1,  l2_atr_v2;             // aud_track
reg  [2:0]  l2_ast_v1,  l2_ast_v2;             // aud_state
reg  [7:0]  l2_aer_v1,  l2_aer_v2;             // aud_err
always @(posedge video_clk or negedge rst_pix_n) begin
    if (!rst_pix_n) begin
        carousel_manual_v1<=1'b1; carousel_manual_v2<=1'b1;   // 79-a1-08: 复位=手动
        l2_idx_v1<=4'd0;  l2_idx_v2<=4'd0;  l2_stc_v1<=4'd0; l2_stc_v2<=4'd0;
        l2_atr_v1<=3'd0;  l2_atr_v2<=3'd0;  l2_ast_v1<=3'd0; l2_ast_v2<=3'd0;
        l2_aer_v1<=8'd0;  l2_aer_v2<=8'd0;
        wave_theme_v1<=2'd0; wave_theme_v2<=2'd0;
    end else begin
        carousel_manual_v1 <= carousel_manual;  carousel_manual_v2 <= carousel_manual_v1;
        l2_idx_v1 <= disp_idx;    l2_idx_v2 <= l2_idx_v1;
        l2_stc_v1 <= state_code;  l2_stc_v2 <= l2_stc_v1;
        l2_atr_v1 <= aud_track;   l2_atr_v2 <= l2_atr_v1;
        l2_ast_v1 <= aud_state;   l2_ast_v2 <= l2_ast_v1;
        l2_aer_v1 <= aud_err;     l2_aer_v2 <= l2_aer_v1;
        wave_theme_v1 <= theme_active;  wave_theme_v2 <= wave_theme_v1;  // 84-A1: 波形主题色(准静态)
    end
end

// ---- E4 信息条 OSD：屏幕上方黑带白字（亮度/对比度档位 + BMP 头分辨率）----
// 链在 osd_subtitle 之后（两个 OSD 串行，各自 2 拍统一延迟，对齐保持），
// 输出进编码器。分辨率来自 bmp_read 信息头解析（sd_card_clk 域，2FF 同步进 video 域）。
// 61-S2: 第二行状态条（图/曲号 + 状态码 + 错误码），LINE2=1 点亮。
wire        hs_i, vs_i, de_i;
wire [10:0] hpos_i, vpos_i;
wire [23:0] rgb_i;
wire        focus_border;
wire [1:0] menu_focus;
osd_info #(.DIAGNOSTIC_FIELDS(0),.AMBIENT_BADGE(1),.MENU(1),.AUTO_COLOR(0), .LINE2(1),   // 90-a2: 取消自适应双色(用户令); 统计块靠 TD DCE 删
    .TEXT_RGB(24'hD050A0)) u_osd_info(              // 90-a2: 信息条+右上角徽章统一固定紫红(冷/暖背景可读, 板验裁定)
	.clk_pixel                  (video_clk),
	.rst_n                      (rst_pix_n),
    .en(1'b0),
	.menu_view(active_thumbnail && !focus_select),.menu_focus(menu_focus),
    .en_badge(1'b0),
    .brightness_auto(brightness_auto_v),.en_brightness_badge(1'b0),
	.carousel_manual            (carousel_manual_v2),                   // 79-a1-07: 徽章第二行 轮播状态
    .mode_audio                 (aud_mode_v),
    .img_idx                    (l2_idx_v2),
    .trk_idx                    (l2_atr_v2),
    .img_state                  (l2_stc_v2),
    .aud_state_i                (l2_ast_v2),
    .aud_err_i                  (l2_aer_v2),
    .bright_lvl                 (gamma_bright_v),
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
// Focus is a presentation overlay on the finished pixels, outside the
// blend/brightness/gamma/OSD math. Its border coordinates match this stage.
thumbnail_focus #(.THREE_MENU(1)) u_focus(
    .clk(video_clk),.rst(~rst_pix_n),.frame_start(thumb_vs_d && !vs_0),
    .focus_gray(focus_gray),.view(active_thumbnail),.de(de_i),
    .focus_toggle(focus_toggle),.focus_ack(focus_ack),
    .x(hpos_i),.y(vpos_i),.border(focus_border),.focus_index(menu_focus));
wire [23:0] focus_rgb = focus_border && !focus_select && !help_active ? 24'hF3D892 : rgb_i;

// ==================== 84-A1(rev2): PCM 波形条带(统一 2 拍流水层) ====================
// 数据源 = 音频桥 tap_*(57-H1 摘除可视化后悬空, 本层接回即复活; 读侧消费后
// 综合不再剪除)。插在 thumbnail_focus 之后、boot_intro 之前: 7 信号统一 2 拍
// 延迟(BRAM 读 1 拍 + 输出寄存 1 拍); boot_intro 与编码器的时序口改吃本层
// 输出(*_w), 整流统一平移保持自洽(57-H1 摘除五层时"下游流同步前移仍自洽"
// 同款推理的逆操作)。★a1_01 组合叠印版曾把 BRAM→计算→叠图→开机画面→编码器
// 整条链拉进一个 25ns 周期(全 seed SWNS -4.7~-5.8ns 结构性违例), 输出寄存器
// 之后下游与 a0 基线逐位同构, 时序回到基线形态。显示使能与两个 OSD 层同源
// 同拍(79-a1-05 判据)。停播判定不用 tap_idle(不覆盖图像模式停曲), 走模块内
// 帧级静音计数衰减(规划卡 84 §三④)。
wire [10:0] hpos_w, vpos_w;
wire [23:0] rgb_w;
wire        aud_tap_stb;             // 桥 tap 探针(video 域, u_aud_bridge 例化在下方)
wire signed [15:0] aud_tap_l, aud_tap_r;
// 104-a1: static pictures and every transition are waveform-free. Reuse
// existing pixel-domain scene/play observations; no new CDC or cache.
wire wave_visible = (rain_scene || (osd_show_s2 && !active_thumbnail &&
                    wave_theme_v2!=2'd1 && focus_scene_v2 && obs_wav_active_v)) &&
                    !help_active && !focus_select && focus_mode!=3'd3 && !focus_busy_v2 && !fx_hide;
wire color_font_read;
wire [9:0] color_font_addr;
wire [15:0] color_font_row;
wire panel_font_read,help_local_font_read;
wire [9:0] panel_font_addr,help_local_font_addr;
assign color_font_read=panel_font_read || help_local_font_read;
assign color_font_addr=help_local_font_read ? help_local_font_addr : panel_font_addr;
pcm_wave_vis #(.WAVE_EN(1),.RAIN_STYLE(1),.RAIN_LOOP(1),.COLOR_FONT(1)) u_wave(
    .color_font_read(color_font_read),.color_font_addr(color_font_addr),.color_font_row(color_font_row),
    .clk_pixel                  (video_clk    ),
    .rst_n                      (rst_pix_n    ),
    .samp_strobe                (aud_tap_stb  ),
    .rain_active(rain_scene && !focus_rem_v2),.poetry_en(rain_scene && !help_active && !focus_select && focus_mode!=3'd3),.poem_sample_valid(poem_sample_valid && poem_playing && !focus_rem_v2),
    .samp_l                     (aud_tap_l    ),
    .samp_r                     (aud_tap_r    ),
    .theme_sel                  (wave_theme_v2),
    .en                         (wave_visible),
    .hs_in                      (hs_i),
    .vs_in                      (vs_i),
    .de_in                      (de_i),
    .hpos_in                    (hpos_i),
    .vpos_in                    (vpos_i),
    .rgb_in                     (focus_rgb    ),
    .hs_out                     (hs_w),
    .vs_out                     (vs_w),
    .de_out                     (de_w),
    .hpos_out                   (hpos_w),
    .vpos_out                   (vpos_w),
    .rgb_out                    (rgb_w )
);

// ==================== 57-H1: 音频可视化三层已摘除 ====================
// 39 D14-S1 引入的 band_energy(分析器)/audio_spectrum(柱状)/audio_wave_line(波纹)
// 三层于 57-H1 整体摘除(用户裁决: 资源释放, 可视化为暂替停用; 模块源码与单元 TB
// 原样保留, .al 登记不动, 恢复 = 重新例化)。链尾恢复 36-D01 时代拓扑:
//   osd_info -> boot_intro 直连(该拓扑当年单独上板背书过)。
// 摘除的三层是"统一延迟契约"的链内层, 整体摘除后下游流仍自洽(rgb/hpos/de 同步
// 前移 5 拍); video_delay 的基线对齐在 av_blend 之前, 不受影响。
// 字幕恢复常开(原 40 S1 的 sub_en = SPECTRUM_EN ? ~ma_v2 : 1 摘除后取常 1 =
// 39 EN=0 行为: 字幕在音频模式不再被不透明频谱带覆盖)。
// WAV 播放通路(aud_buf/aud_enc/桥)一行未动 —— 可视化只是 aud_enc_* 的只读旁路。
// ====================================================================

// ==================== D01(S2): 开机品牌动画(链尾 24bit mux) ====================
// 插入点: osd_info -> hdmi_av_encoder 之间。一行 mux 天然盖住 OSD(否则开机会看到
// "亮度/分辨率"信息条压在 logo 上); 坐标取自链末级 de_i/hpos_i/vpos_i(全位宽),
// 仍沿用 video_delay 21 拍延迟链的末级对齐, 不绕开延迟约束。
// 零回归: 动画走完(相位 P_DONE, lvl=256)时混合公式逐位恒等 -> rgb_enc == rgb_i;
//         de_i=0(消隐/数据岛窗口)恒直通 -> 消隐区与基线逐位一致。
// 只读旁路: 门控消费 video 域契约电平 load_active_v(54-A3 装载事件协议,
//          2FF 同步见 sd_card_bmp 实例上方) -> 不新增 CDC。
// ★ D01 上板实测后的改法(2026-09-10 晚)：`首帧写完` 时刻实测是**双峰**的
//   (907/6904/904/6896/6883 ms)。快的那次 = bmp_read 抢先读到第一张图;
//   慢的那次 = WAV 扫描先抢到 SD 总线, 扫完之后**没有任何东西重新触发 bmp_read**,
//   它一直空闲, 要等自动轮播那一拍(≈6.1s)才去读第一张。这是 30 工程 P5a Step3
//   引入的既有缺陷(属 D12/D03 范畴, 本步一行不改)。
//   动画侧据此改成: **logo 一直留着等首图**(P_LOGO_HOLD 等到 pic_ready), 白场退化为
//   固定 0.2s 节拍 + logo 淡水印 —— 于是那 6 秒里屏上是品牌 logo, 不是空白。
// boot_pic_ready 判据:
//   (a) state_code==4(ST_FILE, 真的在写像素) 且 busy=1 -> 见到写入;
//   (b) busy 下落(=bmp_read 回 IDLE=首帧写完);
//   (c) tr_alpha 已达满量程 256 —— 即**底层自己的开机淡入已经走完**(transition_ctrl
//       的 boot_done 门打开后, S_FOUT 期间 alpha 恒 0(黑) 约 18 帧, 再 S_FIN 用 16 帧
//       把画面从黑淡上来)。若不等 (c), 本模块的白场会与底层"黑场"交叉: 白→图的中段
//       会变成"白 × 黑"的灰暗凹陷(实测算式: t=24 帧时合成亮度只有满白场的 ~35%),
//       观感是"白场渐隐→发灰→画面才浮现"。等 (c) 后白场是干净地溶到**已经点亮的**
//       真图上(白场多停 ≈0.57s, 总时长 ≈3.0s@60Hz)。
//       legacy 档(SW2 拨下)下 transition_ctrl 不走 FOUT/FIN, busy 一落 boot_done 即置位
//       -> tr_alpha 立刻=256, (c) 天然立即满足, 不额外延时。
//   坏卡/无合法 BMP(state_code=0xb, 见不到 ST_FILE 或 busy 永不落): 停在**全白**,
//   不露 SDRAM 垃圾(数码管 b + 串口 CODE=0B 事件行说明原因)。
reg boot_pic_ready;
always @(posedge video_clk or negedge rst_pix_n)     // 51-S1: video 域复位
    if (!rst_pix_n) begin boot_pic_ready <= 1'b0; end
    else begin
        if (have_image && (tr_alpha == 9'd256)) boot_pic_ready <= 1'b1;
    end

wire phs,pvs,pde;wire [10:0] px,py;wire [23:0] prgb;
pomodoro_overlay #(.SHARED_FONT(1)) u_focus_overlay(.shared_addr(shared_pod_addr),.shared_glyph(shared_pod_glyph),.clk(video_clk),.rst_n(rst_pix_n),.mode(help_active ? 3'd0:focus_mode),.focus(focus_choice),
 .min_t(focus_mt),.min_u(focus_mu),.sec_t(focus_st),.sec_u(focus_su),.fade(focus_fade),.border_bright(focus_bright),
 .hs_in(hs_w),.vs_in(vs_w),.de_in(de_w),.x_in(hpos_w),.y_in(vpos_w),.rgb_in(rgb_w),
 .hs_out(phs),.vs_out(pvs),.de_out(pde),.x_out(px),.y_out(py),.rgb_out(prgb));
wire [23:0] rgb_enc;
wire [8:0] interval_title_addr;wire [15:0] interval_title_word;
boot_media #(.FLIP_EN(1),.HELP_FONT(1)) u_boot_media(.help_font_active(help_active && help_font_addr[12]),.help_font_addr(help_font_addr[11:0]),.help_font_word(help_spill_word),.title_addr(interval_title_addr),.title_word(interval_title_word),
 .flip_event(interval_active && interval_flip==0),
 .flip_allow(interval_active && !help_active),
 .mem_clk(ext_mem_clk),.mem_rst(~rst_mem_n),.pix_clk(video_clk),.pix_rst(~rst_pix_n),
 .resident(boot_resident),.failed(boot_failed),.main_ready(boot_pic_ready),
 .vs_frame(vs_0),.de(pde),.hpos(px),.vpos(py),.main_rgb(prgb),
 .shared_req(boot_rd_req),.shared_addr(boot_rd_addr),.shared_ack(boot_rd_ack),
 .shared_finish(boot_rd_finish),.rd_valid(boot_rd_valid),.rd_data(Sdr_rd_dout),
 .sample_tick(boot_sample_tick),.audio_active(boot_audio_active),.audio_pcm(boot_audio_pcm),
 .intro_done(volume_startup_ready),.rgb_out(rgb_enc),.fault(boot_fault));
// ==================== D01(S2) END ====================
//video frame data read-write control
frame_read_write #(.THUMBNAIL(1),.BOOT_READER(1)) frame_read_write_m0(
    .boot_req(boot_rd_req),.boot_addr(boot_rd_addr),.boot_ack(boot_rd_ack),
    .boot_finish(boot_rd_finish),.boot_valid(boot_rd_valid),
    .mem_clk					(ext_mem_clk),
    .rst						(~rst_mem_n),                 // 51-S1: ext_mem 域复位(原裸 ~rst_n)
    .Sdr_init_done				(Sdr_init_done),
    .Sdr_init_ref_vld			(Sdr_init_ref_vld),
    .Sdr_busy					(Sdr_busy),
    
    .App_rd_en					(App_rd_en),
    .App_rd_addr				(App_rd_addr),
    .Sdr_rd_en					(Sdr_rd_en),
    .Sdr_rd_dout				(Sdr_rd_dout),
    
    .read_clk                   (video_clk           ),
	.read_req                   (fx_owner ? 1'b0 : scene_full_req),
	.read_req_ack               (full_read_ack            ),
	.read_finish                (                   ),
	.read_addr_0                (21'd0              ),
	.read_addr_1                (21'd480000         ),
	.read_addr_2                (21'd960000         ),
	.read_addr_3                (21'd0        ),
	.read_addr_index            (read_bank          ),
	.read_len                    (21'd480000         ),
	.read_en                    (scene_full_pop),
	.read_data                  (video_read_data          ),
    
    .App_wr_en					(App_wr_en),
    .App_wr_addr				(App_wr_addr),
    .App_wr_din					(App_wr_din),
    .App_wr_dm					(App_wr_dm),
    
    .write_clk                  (sd_card_clk        ),
	.write_req                  (sd_card_write_req        ),
	.write_req_ack              (bridge_write_ack        ),
	.write_finish               (bridge_write_finish     ),
	.write_addr_0               (21'd0             ),
	.write_addr_1               (21'd480000        ),
	.write_addr_2               (21'd960000        ),
	.write_addr_3               (21'd1440000 ),
	// 86-a1-03(外审三轮): 写通道请求/使能/数据/bank/长度五者统一按 bridge_owner
	// 所有权选择——bank/len 原挂 anim_busy, 装载器"等待许可"窗(anim_busy=1,
	// owner=0)内任何 BMP 侧写会被错路由到动画区/动画长度。
	.write_addr_index           (anim_bridge_owner ? 2'd3 : load_bank),
	.write_len                  (anim_bridge_owner ? {1'b0,anim_write_words} : 21'd480000),
	.write_en                   (sd_card_write_en         ),
	.write_data                 (sd_card_write_data       ),
    .thumb_mode(read_thumbnail || dyn_owner_m2 || fx_m2),.thumb_busy(thumb_fetch_busy || night_busy_pix || fx_mem_busy || fx_pending_m2 || fx_we ),
    .thumb_req(thumb_req),.thumb_addr(thumb_addr),.thumb_len(thumb_len_mux),.thumb_grant(thumb_grant),
    .thumb_ack(thumb_ack),.thumb_finish(thumb_finish),.thumb_data_valid(thumb_data_valid),
    .write_fifo_full(anim_fifo_full)
);

sdram U3
(
.Clk				(ext_mem_clk),
.Clk_sft			(ext_mem_clk_sft),
.Rst				(~rst_mem_n),                         // 51-S1: ext_mem 域复位(原裸 ~rst_n)
    
.Sdr_init_done		(Sdr_init_done),
.Sdr_init_ref_vld	(Sdr_init_ref_vld),
.Sdr_busy			(Sdr_busy),
    
.App_wr_en			(App_wr_en),
.App_wr_addr		(App_wr_addr),  	
.App_wr_dm			(App_wr_dm),
.App_wr_din			(App_wr_din),
    
.App_rd_en			(App_rd_en),//data_req
.App_rd_addr		(App_rd_addr),
.Sdr_rd_en			(Sdr_rd_en),//data_valid
.Sdr_rd_dout		(Sdr_rd_dout)
);

// ---- 45-S2 (R4): 按键输入层 key_input(4 消抖 + 事件整形收拢) + 路由矩阵 ----
// (KEY1=复位不进路由, 两模式直通)。对外只出一组事件: 模式电平 + 三键按下沿 +
// 图像切图事件门 k2_img_ev(R5)。LED1 仍为 SW1 原始镜像(Step0 语义不变)。
// 129: add local KEY3/KEY4 alongside IR; legacy physical routes stay idle.
wire local_keys_allow=interval_allow_c2 && !brw_q2 && !interval_block && !color_editing && !color_open_req &&
 !dyn_active && !dyn_audio && !help_blocked &&
 !ir_focus_capture && !reminder_c2 && !mode_audio &&
 !ir_action_valid && !ir_car_req && !interval_open_req &&
 !ir_osd_req && !ir_corner_req && !ir_anim_req && !ir_timer_req;
local_board_keys #(.KEY2_EN(1)) u_local_keys(.key2_n(key2_n),.allow_tone(!help_blocked && !interval_block && !ir_focus_capture && !color_editing && !color_open_req),.tone_event(local_tone),.clk(clk),.rst_n(rst_sys_n),
 .key3_n(key3_n),.key4_n(key4_n),.allow(local_keys_allow),
 .next_event(local_next),.mode_event(local_mode));

assign k2_press=1'b0;assign k3_press=1'b0;assign k4_press=1'b0;
assign k2_img_ev=1'b0;
// 45-S3 (R6): key_route 扩展为路由+策略层 —— 播放 toggle / 换曲拉宽 / 亮度对比度
// 档位 / 3s 测试音窗口四段映射自 top.v 收拢至此(逐寄存器等价), top 只剩接线。
key_route #(.INTERACTIVE(1),.AMBIENT(1),.BRIGHT_20(1)) u_keyroute(
    .clk(clk), .rst_n(rst_sys_n),                 // 51-S1: clk 域复位
    .mode_audio(mode_audio),
    // 82-a1: physical keys idle while the night scene owns the display
    .k2_press(k2_press && !dyn_active), .k3_press(k3_press && !dyn_active),
    .k4_press(k4_press && !dyn_active),
    .param_sel(param_sel),
    .ambient_valid(als_valid),.ambient_sample(als_sample),.ambient_target(als_target),
    .ir_auto_brightness(ir_auto_brightness),.brightness_auto(brightness_auto_sys),.param_contrast(param_contrast_sys),
    .browse_mode(display_req_view),.image_busy(image_locked),.image_ack(image_ack),
    .image_toggle(image_toggle),.image_command(image_command),
    .image_cancel(image_cancel),.ir_action_valid(routed_ir_valid),
    .ir_action(routed_ir_action),.ir_ui_status(ir_ui_status),.ir_tone_req(ir_tone_req || local_tone),
    .ir_param_up(ir_param_up),.ir_param_dn(ir_param_dn),.ir_param_obj(ir_param_obj),   // 92-a3
    .ir_trk_next(1'b0),.ir_trk_prev(1'b0),   // 92-a4: 音频模式删除, 无换曲源(通路保留给后续)
    .bright_lvl(bright_lvl), .contrast_lvl(contrast_lvl),
    .aud_play_toggle(aud_play_toggle), .aud_track_next(aud_track_next), .aud_track_prev(aud_track_prev),
    .tone_en_3s(tone_en_3s),
    .param_bump(param_bump), .tone_trig(tone_trig),
    .aud_next_ev(aud_next_ev), .aud_test_ev(aud_test_ev), .aud_play_ev(aud_play_ev)
);

// 78 IR: complete NEC frames -> one press -> unified UI request/ACK.
// 8-cycle key_ev is retained only for the legacy UART event collector.
wire        ir_key_ev;
wire [7:0]  ir_key_cmd;
wire        ir_lvl_w;                            // 60-i1-b2 诊断件: 原始电平 -> error_collect 边沿统计
ir_nec_dec u_ir_dec(
    .clk(clk), .rst_n(rst_sys_n),                // 51-S1: clk 域复位
    .ir_in(ir_in),
    .ir_lvl(ir_lvl_w),
    .key_ev(ir_key_ev), .key_cmd(ir_key_cmd),
    .repeat_ev(),.drop_cnt(ir_drop_count),
    .frame_valid(ir_frame_valid),.repeat_valid(ir_repeat_valid),.key_addr(ir_key_addr),
    .frame_count(ir_frame_count),.repeat_count(ir_repeat_count),.us_tick(ir_us_tick)
);
ir_keymap #(.INTERVAL(1),.HELP(1),.VOLUME(1),.ANIMATION(1),.AMBIENT(1),.FOCUS_TIMER(1),.CORNER_TOGGLE(1),.COLOR_PANEL(1)) u_ir_keys(
    .color_active(color_editing),.color_open_req(color_open_req),.color_event_valid(color_event_valid),.color_event(color_event),
    .interval_active(interval_block),.interval_allow(interval_allow_c2 && !interval_block && carousel_manual),
    .interval_wait(interval_wait),.interval_req(interval_open_req),.interval_cmd_valid(interval_cmd_valid),.interval_cmd(interval_cmd),
    .help_active(help_blocked),
    .clk(clk),.rst_n(rst_sys_n),.us_tick(ir_us_tick),.mode_audio(mode_audio),
    .frame_valid(ir_frame_valid),.repeat_valid(ir_repeat_valid),
    .key_addr(ir_key_addr),.key_cmd(ir_key_cmd),
    .action_valid(ir_action_valid),.action(ir_action),.map_status(ir_map_status),
    .tone_req(ir_tone_req),.rst_req(ir_rst_req),.osd_req(ir_osd_req),.corner_req(ir_corner_req),.car_req(ir_car_req),.anim_req(ir_anim_req),
    .volume_req(ir_volume_req),.param_up_req(ir_param_up),.param_dn_req(ir_param_dn),.param_obj_req(ir_param_obj),.auto_brightness_req(ir_auto_brightness),.timer_req(ir_timer_req),.test_timer_req()   // 92-a3
);
color_panel_control u_color_control(
    .clk(clk),.rst_n(rst_sys_n),.open_req(color_open_req),
    .open_allowed(interval_allow_c2 && !help_blocked && !interval_block &&
                  !ir_focus_capture && !reminder_c2 && !brw_q2),
    .event_valid(color_event_valid),.event_code(color_event),.editing(color_editing),
    .selection(color_selection),.nav_toggle(color_nav_tg),.applied_mode(color_applied_mode),.draft_mode(color_draft_mode),
    .applied_rgb(color_applied_rgb),.draft_rgb(color_draft_rgb));
// 79-a1-07: 轮播模式源 = IR '3'(47) 翻转 FF —— SW3(C6) 释放。复位=手动(1,
// 79-a1-08 用户令: 上电默认手动切换, 等效原 SW3 拨下)。极性直馈 u_ctrl 内部
// 消抖(0=自动/1=手动, 同 SW3 原语义); 徽章第二行走 video 域 2FF(下方 v2)。
always @(posedge clk or negedge rst_sys_n)
    if (!rst_sys_n) begin brw_q1 <= 1'b0; brw_q2 <= 1'b0; end
    else begin brw_q1 <= display_req_view; brw_q2 <= brw_q1; end
always @(posedge clk or negedge rst_sys_n)
    if (!rst_sys_n)          carousel_manual <= 1'b1;
    else if (focus_ok_sys) carousel_manual <= 1'b1;
    else if (interval_commit) carousel_manual <= 1'b0;
    else if (local_next) carousel_manual <= 1'b1;
    else if (local_mode && !carousel_manual) carousel_manual <= 1'b1; // start follows 1s interval commit/ACK
    else if (ir_car_req && !carousel_manual) carousel_manual <= 1'b1; //3 stops auto; manual starts only after editor OK
    // 92-a3: 全屏 LEFT/RIGHT 切图 = 退出自动轮播(键位表 §二; 菜单页/动态不触发)
    else if (ir_action_valid && !dyn_active && !brw_q2 &&
             (ir_action == 3'd5 || ir_action == 3'd6)) carousel_manual <= 1'b1;
// 图像模式消费点: bright/contrast 档位与 tone_en_3s 见下方 CDC 2FF;
// k2_img_ev -> sd_card_bmp.key_next 事件口。
// ---- 38 D09-S1 音频三键消费策略已整体收进 key_route(45-S3); 拨回图像立即停播
//      释放 SD 总线的语义不变(play_toggle 随 !mode_audio 自清, 在 key_route 内)。

// ---- E4: KEY3(丝印,顶层端口 key2)=调参+1, SW4(C5)=选择 亮度/对比度 ----
// 档位 0..10 循环，复位=5（中性：增益 16/16、偏移 0，画面不变）。
// 45-S3: 档位寄存器策略已收进 key_route(bright_lvl/contrast_lvl 输出), 此处只剩
// SW4 的 2FF 同步(拨码准静态 CDC 入 clk 域)。
// 102-a1-02: IR5 exclusively selects adjustment; reset selects brightness.
assign param_sel = 1'b0;
// 档位/分辨率 准静态 CDC：2FF 同步进 video 域（一次只动一个档位，无相干性需求）
// Bundled request/ack: payload held until frame-boundary capture and ACK.

reg bc_req,bc_ack,bc_ack1,bc_ack2,bc_req1,bc_req2,bc_seen,bc_vs;
wire [10:0] bc_desired={param_contrast_sys,brightness_auto_sys,bright_lvl,contrast_lvl};
always @(posedge clk or negedge rst_sys_n)begin
 if(!rst_sys_n)begin bc_status<=11'h085;bc_payload<=11'h085;bc_req<=0;bc_ack1<=0;bc_ack2<=0;end
 else begin
  bc_ack1<=bc_ack;bc_ack2<=bc_ack1;
  if(bc_req==bc_ack2)bc_status<=bc_payload;
  if(bc_req==bc_ack2 && bc_desired!=bc_payload)begin bc_payload<=bc_desired;bc_req<=~bc_req;end
 end
end
always @(posedge video_clk or negedge rst_pix_n)begin
 if(!rst_pix_n)begin bc_req1<=0;bc_req2<=0;bc_seen<=0;bc_ack<=0;bc_applied<=11'h085;bc_vs<=0;end
 else begin
  bc_req1<=bc_req;bc_req2<=bc_req1;bc_vs<=vs;
  if(vs && !bc_vs && bc_req2!=bc_seen)begin
   bc_applied<=bc_payload;bc_seen<=bc_req2;bc_ack<=bc_req2;
  end
 end
end
assign bc_v=bc_applied[8:0];
assign brightness_auto_v=bc_applied[9];
// ---- 42-S1: 显示状态统一提交（替换原 imgw/imgh 2FF 直通段）----
// 原实现: imgw_q1/q2 <= bmp_img_width 直通 2FF -> 信息条跟头解析(早秒级)、
//         数码管跟 image_index(整帧写完即变, 早 tr_swap ≈267ms)。
// 现在: 信息条分辨率 + 数码管图号一起在 tr_swap(引擎模式)/帧写完(legacy 模式)生效,
//       与画面同一提交点。imgw_v/imgh_v 声明不变, osd_info 一行未改。
assign imgw_v=active_meta[31:16];
assign imgh_v=active_meta[15:0];
reg [1:0] active_sd1,active_sd2,active_sys1,active_sys2;
always @(posedge sd_card_clk or negedge rst_sd_n)
    if(!rst_sd_n) begin active_sd1<=0;active_sd2<=0;end
    else begin active_sd1<=active_bank;active_sd2<=active_sd1;end
always @(posedge clk or negedge rst_sys_n)
    if(!rst_sys_n) begin active_sys1<=0;active_sys2<=0;end
    else begin active_sys1<=active_bank;active_sys2<=active_sys1;end
assign image_index={2'b0,active_sd2};
assign disp_idx={2'b0,active_sys2};

// ==================== 46-S2: HDMI 音频桥接层 ====================
// 音频全链(hdmi_test_tone 唯一节拍源 / audio_fifo_cdc 跨域缓冲 / 模式与
// tone_en_3s 的 video 域 2FF / audio_src_mux 源选择 / pcm_contract_adapter
// 契约层 / 频谱丝带探针)收进 hdmi_audio_bridge —— 与 45-S3 按键层
// (key_input + key_route + top 只剩接线)完全同构。top 只剩一个实例。
// 52-S2: 切图音效点亮 —— BLIP_EN=1 + media_id 实接图号(sd 域, 桥内 2FF 进
// video 域) + aud_boost 回环进编码器(S3 打包位移旗; S2 期 boost=0 不增强)。
wire test_tone_active;
// Combine navigation toggles in the thumbnail controller's SD domain.
(* async_reg = "true" *) reg color_nav_sd1, color_nav_sd2;
(* async_reg = "true" *) reg color_edit_v1, color_edit_v2;
always @(posedge sd_card_clk or negedge rst_sd_n) begin
    if(!rst_sd_n) {color_nav_sd2,color_nav_sd1}<=2'b0;
    else {color_nav_sd2,color_nav_sd1}<={color_nav_sd1,color_nav_tg};
end
always @(posedge video_clk or negedge rst_pix_n) begin
    if(!rst_pix_n) {color_edit_v2,color_edit_v1}<=2'b0;
    else {color_edit_v2,color_edit_v1}<={color_edit_v1,color_editing};
end
hdmi_audio_bridge #(.THEME_SOFT(1),.BOOT_EN(1),.GAIN_DSP(1),.VOLUME_75(1),.VOLUME_EN(1),.BLIP_EN(1), .FOCUS_UI_EN(1), .FADE_EN(1), .TONE_PRIORITY(1), .THEME_EN(1)) u_aud_bridge(.soft_run(focus_scene_v2),.soft_bypass(focus_rem_v2),.boot_active(boot_audio_active),.boot_pcm(boot_audio_pcm),.boot_tick(boot_sample_tick),.volume_shift(volume_gain_shift),.volume_mute(volume_gain_mute),.volume_changed(volume_changed),.volume_safe(volume_safe),
    .clk_pixel                  (video_clk                ),
    .rst_pix_n                  (rst_pix_n                ),
    .wr_clk                     (sd_card_clk              ),
    // 51-S1: 桥内 3 处用该复位 —— 2 处是 clk_pixel 域的 2FF(ma_/pt_/au_sync),
    //        第 3 处是 audio_fifo_cdc.rst(异步清, 内部两侧各自"异步置位+同步释放")。
    //        桥自述"audio 主域 = clk_pixel", 故送 **video 域**复位; FIFO 的异步清
    //        不挑域(内部再同步), 释放晚 2 个 video 拍无影响。
    .rst_n                      (rst_pix_n                ),
    .mode_audio                 (mode_audio               ),
    .play_toggle                (aud_play_toggle          ),
    .theme_play                 (focus_audio_play               ),
    .test_tone_active(test_tone_active),
    .tone_en_3s                 (tone_en_3s               ),
    .ui_sel_tg                  (ui_nav_tg ^ color_nav_sd2),   // 91: 菜单音效事件(桥内 3FF; media_id/切图双哔已退役)
    .focus_ui(focus_select || focus_mode==3'd4 || color_edit_v2),
    .focus_sel_tg(focus_sel_tg),.focus_ok_tg(focus_ok_tg),
    .focus_flush(focus_reminder && !focus_audio_play),
    .ui_ok_tg                   (ui_ok_tg                 ),
    .aud_boost                  (aud_boost_v              ),   // 52-S2: blip 声窗口电平(→编码器→打包位移)
    .wav_wr_data                (aud_buf_data             ),
    .wav_wr_en                  (aud_buf_wr               ),
    .wav_afull                  (aud_fifo_afull           ),
    .enc_strobe                 (aud_enc_strobe           ),
    .enc_l                      (aud_enc_l                ),
    .enc_r                      (aud_enc_r                ),
    .poem_sample_valid(poem_sample_valid),.poem_playing(poem_playing),
    .tap_stb                    (aud_tap_stb              ),   // 84-A1: 波形可视化复活(读侧消费, 综合不再剪除)
    .tap_l                      (aud_tap_l                ),
    .tap_r                      (aud_tap_r                ),
    .tap_idle                   (                         ),   // 84-A1 仍不消费: 停播判定走帧级静音计数(§三④), 不覆盖图像模式停曲
    .mode_audio_v               (aud_mode_v               ),   // 61-S2: 状态条第二行模式电平(= ma_v2, video 域)
    .obs_wav_active             (obs_wav_active_v         ),
    .obs_started                (obs_started_v            ),
    .obs_underrun               (obs_underrun_v           )
);
// 观测跨域: video_clk -> clk 2FF(准静态量, 与 au_sync 同款; 正常播放时恒 0/不变)
reg obs_act_c1, obs_act_c2, obs_sta_c1, obs_sta_c2;
reg [15:0] obs_ur_c1, obs_ur_c2;
always @(posedge clk or negedge rst_sys_n) begin      // 51-S1: clk 域复位
    if (!rst_sys_n) begin
        obs_act_c1<=1'b0; obs_act_c2<=1'b0; obs_sta_c1<=1'b0; obs_sta_c2<=1'b0;
        obs_ur_c1<=16'd0; obs_ur_c2<=16'd0;
    end else begin
        obs_act_c1<=obs_wav_active_v; obs_act_c2<=obs_act_c1;
        obs_sta_c1<=obs_started_v;    obs_sta_c2<=obs_sta_c1;
        obs_ur_c1<=obs_underrun_v;    obs_ur_c2<=obs_ur_c1;
    end
end
wire [9:0]                      tmds_r, tmds_g, tmds_b;
wire                            raw_r, raw_g, raw_b, raw_clk;
// 101 HUD integration: cut the existing intro-mix -> encoder carry path.
// The COMPLETE video/audio input tuple moves one pixel clock together.
// Logo pixels, phase machine, WAV/FIFO/sample arithmetic remain unchanged.
wire [82:0] help_av;
remote_help_control u_help_control(.sys_clk(clk),.sys_rst_n(rst_sys_n),.pix_clk(video_clk),.pix_rst_n(rst_pix_n),
 .key_toggle(ir_osd_req),.ready_pix(volume_startup_ready),.clear_sys(reminder_c2),.clear_pix(focus_rem_v2),
 .frame_tick(focus_frame),.blocked(help_blocked),.active(help_active));
remote_help_overlay #(.FONT_SHARED(1),.PREDECODE(1),.META_SHARED(1),.SHARED_LOCAL_FONT(1)) u_help_overlay(
 .local_font_read(help_local_font_read),.local_font_addr(help_local_font_addr),.local_font_row(color_font_row),.help_text_id(help_text_id),.help_text_meta(help_text_meta),.help_font_addr(help_font_addr),.help_font_glyph(help_font_glyph),
 .clk(video_clk),.rst_n(rst_pix_n),.active(help_active),
 .av_in({rgb_enc,phs,pvs,pde,px,py,aud_enc_strobe,aud_enc_l,aud_enc_r,aud_boost_v}),.av_out(help_av));
interval_overlay u_interval_overlay(.title_addr(interval_title_addr),.title_word(interval_title_word),.clk(video_clk),.rst_n(rst_pix_n),.active(interval_active),
 .digits(interval_digits),.old_digits(interval_old),.flip_frame(interval_flip),.bubble_frame(interval_bubble),.direction(interval_direction),
 .font_addr(interval_font_addr),.font_glyph(shared_pod_glyph),.av_in(help_av),.av_out(interval_av));
// 130: replace RGB only, at the final existing tuple register.
// All scene engines keep running underneath; no reload or state change on exit.
wire [23:0] test_card_rgb;
test_card_130 u_test_card(.active(test_tone_active),.de(interval_av[56]),
 .x(interval_av[55:45]),.y(interval_av[44:34]),
 .normal_rgb(interval_av[82:59]),.rgb(test_card_rgb));
// Transfer one complete editor snapshot at a time, then commit in blanking.
wire [19:0] color_state_sys={color_editing,color_selection,
    color_editing ? color_draft_mode : color_applied_mode,
    color_editing ? color_draft_rgb : color_applied_rgb};
localparam [19:0] COLOR_RESET={5'd0,5'd20,5'd20,5'd20};
reg [19:0] color_hold,color_state_pix;
reg color_req,color_ack;
(* async_reg = "true" *) reg color_ack_s1,color_ack_s2,color_req_v1,color_req_v2;
always @(posedge clk or negedge rst_sys_n) begin
    if(!rst_sys_n) begin
        color_hold<=COLOR_RESET;
        color_req<=0;
        color_ack_s1<=0;
        color_ack_s2<=0;
    end else begin
        color_ack_s1<=color_ack;
        color_ack_s2<=color_ack_s1;
        if(color_req==color_ack_s2 && color_hold!=color_state_sys) begin
            color_hold<=color_state_sys;
            color_req<=~color_req;
        end
    end
end
always @(posedge video_clk or negedge rst_pix_n) begin
    if(!rst_pix_n) begin
        color_state_pix<=COLOR_RESET;
        color_ack<=0;
        color_req_v1<=0;
        color_req_v2<=0;
    end else begin
        color_req_v1<=color_req;
        color_req_v2<=color_req_v1;
        if(focus_frame && color_req_v2!=color_ack) begin
            color_state_pix<=color_hold;
            color_ack<=color_req_v2;
        end
    end
end
// Keep pixels, coordinates and the audio tuple aligned through both cuts.
reg [82:0] color_input_av;
reg color_test_q;
always @(posedge video_clk or negedge rst_pix_n) begin
    if(!rst_pix_n) begin color_input_av<=83'd0;color_test_q<=0;end
    else begin color_input_av<={test_card_rgb,interval_av[58:0]};color_test_q<=test_tone_active;end
end
wire [23:0] color_rgb;
color_gain u_color_gain(.clk(video_clk),.levels(color_state_pix[14:0]),
    .rgb_in(color_input_av[82:59]),.rgb_out(color_rgb));
wire [23:0] color_panel_rgb;
color_panel_overlay u_color_panel(
    .clk(video_clk),.rst_n(rst_pix_n),
    .active(color_state_pix[19] && !color_test_q),.de(color_input_av[56]),
    .x(color_input_av[55:45]),.y(color_input_av[44:34]),
    .selection(color_state_pix[18:17]),.mode(color_state_pix[16:15]),
    .levels(color_state_pix[14:0]),.rgb_in(color_test_q ? color_input_av[82:59] : color_rgb),
    .rgb_out(color_panel_rgb),.visible(),
    .font_read(panel_font_read),.font_addr(panel_font_addr),.font_row(color_font_row));
reg [58:0] color_panel_av;
reg [82:0] av_pipe;
always @(posedge video_clk or negedge rst_pix_n) begin
    if(!rst_pix_n) begin color_panel_av<=59'd0;av_pipe<=83'd0;end
    else begin
        color_panel_av<=color_input_av[58:0];
        av_pipe<={color_panel_rgb,color_panel_av};
    end
end
wire [23:0] av_rgb;wire av_hs,av_vs,av_de,av_strobe,av_boost;
wire [10:0] av_x,av_y;wire signed [15:0] av_l,av_r;
assign {av_rgb,av_hs,av_vs,av_de,av_x,av_y,av_strobe,av_l,av_r,av_boost}=av_pipe;
hdmi_av_encoder u_hdmi_av(
    .clk_pixel                  (video_clk),
    .rst_n                      (rst_pix_n),
    .rgb(av_rgb),
    .hs(av_hs),   // 84-A1: 时序改接波形层末级(整流统一平移 2 拍; 57-H1 后原接 osd_info 末级)
    .vs(av_vs),
    .de(av_de),
    .hpos(av_x),
    .vpos(av_y),
    .sample_strobe(av_strobe),  // 38: 测试音/WAV 二选一(未播放时逐位=36 基线)
    .sample_l(av_l),
    .sample_r(av_r),
    .aud_boost(av_boost),      // 52-S2: 改接桥输出(S1 货架期 tie 1'b0)
    .tmds_r                     (tmds_r),
    .tmds_g                     (tmds_g),
    .tmds_b                     (tmds_b),
    .debug_packet_type          ()
);
tmds_serializer u_ser_r(.clk_x5(hdmi_5x_clk), .clk_pixel(video_clk), .rst_pixel_n(rst_pix_n), .rst_x5_n(rst_x5_n), .data_in(tmds_r), .out(raw_r));
tmds_serializer u_ser_g(.clk_x5(hdmi_5x_clk), .clk_pixel(video_clk), .rst_pixel_n(rst_pix_n), .rst_x5_n(rst_x5_n), .data_in(tmds_g), .out(raw_g));
tmds_serializer u_ser_b(.clk_x5(hdmi_5x_clk), .clk_pixel(video_clk), .rst_pixel_n(rst_pix_n), .rst_x5_n(rst_x5_n), .data_in(tmds_b), .out(raw_b));
EG_LOGIC_ODDR u_clk_oddr(.q(raw_clk), .clk(video_clk), .d1(1'b0), .d0(1'b1), .rst(~rst_pix_n));
assign HDMI_CLK_P = raw_clk;
assign HDMI_D2_P  = raw_r;
assign HDMI_D1_P  = raw_g;
assign HDMI_D0_P  = raw_b;

// ==================== D02(S1) UART 观测地基 ====================
// 只读观测链路: baud_tick(115200 节拍) + uart_tx(8N1 位引擎) + status_reporter。
// 全部落在 clk(50M 晶振) 域; sd 域量经"慢节拍+源域快照+2FF"跨域(见 reporter 内注释)。
// 本块不驱动任何现有信号, 现有数据/控制通路一行未改。
// 复用件来源: a_code/2-demo/2-micu 第07/08课(上板 COM4 验收过)。
// 注: 本块必须放在 bright_lvl/contrast_lvl/disp_region 声明之后,
//     否则会按隐式线网处理(项目历史坑)。
wire        uart_baud_tick;
wire        uart_tx_line;
wire        uart_tx_start;
wire        uart_tx_busy;
wire        uart_tx_done;
wire [7:0]  uart_tx_byte;

baud_tick #(
    .CLK_FREQ_HZ                (50000000                 ),
    .BAUD_RATE                  (115200                   )
) u_uart_baud(
    .clk                        (clk                      ),
    .rst_n                      (rst_sys_n                ),   // 51-S1: clk 域复位
    .tick                       (uart_baud_tick           )
);

uart_tx u_uart_tx(
    .clk                        (clk                      ),
    .rst_n                      (rst_sys_n                ),   // 51-S1: clk 域复位
    .tick                       (uart_baud_tick           ),
    .start                      (uart_tx_start            ),
    .data                       (uart_tx_byte             ),
    .tx                         (uart_tx_line             ),
    .busy                       (uart_tx_busy             ),
    .done                       (uart_tx_done             )
);

localparam FULL_DIAGNOSTICS = 1'b0; // 96-a1-03: production diagnostic trim
uart_status_reporter #(
    .MINIMAL_DIAGNOSTICS(!FULL_DIAGNOSTICS),.AMBIENT_STATUS(0),.ALS_TELEMETRY(0),.TH_TELEMETRY(0),
    .REPORT_CLKS                (10000000                 ),   // 200ms @50MHz
    .BOOT_CLKS                  (5000000                  ),   // 100ms @50MHz
    .BIT_ID                     (32'h37A1_0002            ), // 135 development identity, inherited from frozen 134
    .IR_STATUS                  (1'b1                     ),
    .ANIM_STATUS                (1'b1),
    .SCENE_STATUS               (1'b1),
    .BANK_STATUS                (1'b1                     ),
    .THUMBNAIL_BUILD            (1'b1                     ),
    .INTERACTIVE_BUILD          (1'b0                     ),   // 75-A1 banner uses _a_; interaction remains enabled elsewhere
    .UART_EN                    (1'b1                     )
) u_uart_rpt(
    .th_sample(th_sample),.th_valid(th_valid),.th_negative(th_negative),
    .th_temp_bcd(th_temp_bcd),.th_hum_bcd(th_hum_bcd),.th_raw_t(th_raw_t),.th_raw_h(th_raw_h),.th_error(th_error),
    .ambient_sample(als_sample),.ambient_raw(als_raw),.ambient_filtered(als_filtered),.ambient_target(auto_gamma_level(als_target)),
    .ambient_status_auto(bc_status[9]),.ambient_status_valid(als_valid),.ambient_status_level(auto_gamma_level(bc_status[8:4])),
    .clk                        (clk                      ),
    .rst_n                      (rst_sys_n                ),   // 51-S1: clk 域复位
    .tx_busy                    (uart_tx_busy             ),
    .tx_done                    (uart_tx_done             ),
    .tx_start                   (uart_tx_start            ),
    .tx_data                    (uart_tx_byte             ),
    .sd_clk                     (sd_card_clk              ),
    .sd_state_code              (state_code               ),
    .sd_image_index             (image_index              ),
    .sd_image_count             (image_count              ),
    .sd_busy                    (sd_busy                  ),
    .sd_auto_mode               (auto_mode                ),
    .sd_wav_count               (wav_count                ),
    .sd_dbg_state               (sd_dbg_state             ),
    .sd_dbg_skip                (sd_dbg_skip              ),
    .bright_lvl                 (bright_lvl               ),
    .contrast_lvl               (contrast_lvl             ),
    .disp_region                (disp_region              ),
    .legacy_mode                (1'b0                     ),
    // 51-D1 曾把 PRD= 改接 pms_rp2(消费侧周期值) —— 实测恒 03000, 已**排除"周期值被翻倍"**。
    // 51-D2 改接 ms_peak_w = "本轮自动切图实际数到的毫秒数", 二分 2× 的最后两种可能:
    //   PRD=02999 ⇒ 数对了但**走得慢**(速率/门控);  PRD=05999 ⇒ **阈值被翻倍**。
    // (51-F1 的 MS_DIV_MAX 定宽字面量已上板实测: **没治好 2×** —— 该假设被否证, 见 51-F1 交付记录补记。)
    .period_ms                  (ms_peak_w                ),   // 43-S1 -> 51-D2: 状态行 PRD= 字段(诊断)
    .aud_obs                    ({obs_sta_c2, obs_act_c2} ),   // 46-S2: 音频状态 -> AU= 字段
    .aud_underrun               (obs_ur_c2                ),   // 46-S2: 欠载计数 -> U= 字段
    // 54-A6-S1: fss 观测(sd 域准静态, 模块内 200ms 快照锁存) -> 状态行 MNT= 字段
    .sd_mnt_ok                  (fss_mnt_ok               ),
    .sd_mnt_err                 (fss_mnt_err              ),
    .sd_tbl_count               (fss_tbl_count            ),
    .sd_scan_guard              (wav_scan_guard           ),
    .ev_req                     (ev_req                   ),
    .ev_code                    (ev_code                  ),
    .ev_cnt                     (ev_cnt                   ),
    .ev_src                     (ev_src                   ),   // 60-IR-S1: 1=IR 载荷槽 -> SRC=IR
    .ev_ack                     (ev_ack                   ),
    .sd_bank_valid(bank_valid),.sd_bank_failed(bank_failed),
    .sd_bank_error(thumb_error_sd2 ? 8'h75 : bank_error),
    // 75-a2: 主题观测(sd 域准静态, 模块内 200ms 快照) -> 状态行 TH=/TV=
    .sd_theme_active(theme_active),.sd_theme_active_valid(theme_active_valid),
    .sd_theme_tv_mask(theme_img_ok_mask & theme_aud_ok_mask),
    .ir_address(ir_key_addr),.ir_command(ir_key_cmd),.ir_frames(ir_frame_count),
    .ir_repeats(ir_repeat_count),.ir_drops(ir_drop_count),
    .ir_map_status(ir_map_status),.ir_ui_status(ir_ui_status),
    .sd_anim_state(anim_state),.sd_anim_error(anim_error),.sd_anim_words(anim_words),
    .sd_scene_status(scene_status_sd2)
);

// ==================== D03(S1) 恢复层只读采集 + 事件行 ====================
// 把 4 处分散的看门狗/错误态(state_code / sd_dbg_state / sd_dbg_skip /
// wav_scan_done / tr_dbg) 收敛成统一错误码 + 计数, 经上面的事件行上报。
// 全部 input 只读旁路, 不驱动任何现有信号 -> 现有数据/控制通路一行未改。
// 采集跑 sd_card_clk 域(与 bmp_read/wav_scan 同域), 上报在 clk 域(见模块头)。
// 60-IR-S1: 第 12 槽 = IR 载荷槽(ev_code 放红外命令码, ev_src 区分来源)。

generate if(FULL_DIAGNOSTICS) begin: diagnostic_build
error_collect #(
    .IR_RAW_DIAG                (1'b0                     ),
    .SELF_CLKS                  (7500000                  ),   // 150ms @50MHz 自检行
    .TR_STUCK_CLKS              (500000000                ),   // 10s @50MHz 转场卡死阈值
    .EV_EN                      (1'b1                     )
) u_err_collect(
    .clk                        (clk                      ),
    .rst_n                      (rst_sys_n                ),   // 51-S1: clk 域复位
    .sd_clk                     (sd_card_clk              ),
    .sd_state_code              (state_code               ),
    .sd_dbg_state               (sd_dbg_state             ),
    .sd_dbg_skip                (sd_dbg_skip              ),
    .sd_wav_scan_done           (wav_scan_done            ),
    .sd_tr_dbg                  (tr_dbg                   ),
    .cfg_oor                    (period_oor               ),   // 41-S3b: 轮播周期越界 -> 0x51 事件行
    .sd_bmp_trunc               (bmp_trunc_ev             ),   // 48-S2: 截断哨兵 -> 0x04 事件行
    .sd_bmp_error               (bmp_err_code             ),   // 48-S1: 头校验失败 -> 0x11 事件行
    .ir_key_ev                  (ir_key_ev                ),   // 60-IR-S1: 红外命令码事件 -> CODE=<命令码> SRC=IR
    .ir_key_cmd                 (ir_key_cmd               ),
    .ir_lvl                     (ir_lvl_w                 ),   // 60-i1-b2: 原始电平 1s 边沿统计行
    .ev_req                     (ev_req                   ),
    .ev_code                    (ev_code                  ),
    .ev_cnt                     (ev_cnt                   ),
    .ev_src                     (ev_src                   ),
    .ev_ack                     (ev_ack                   )
);
end else begin: production_faults
    // Source-domain sticky categories retain short error pulses before CDC.
    // 01=image/header/mount, 02=frame-bank failure, 03=animation failure.
    reg [2:0] faults;
    always @(posedge sd_card_clk or negedge rst_sd_n) begin
      if(!rst_sd_n)faults<=0;
      else begin
        if(bmp_trunc_ev || (bmp_err_code!=0) || (fss_mnt_err!=0))faults[0]<=1;
        if(|bank_failed)faults[1]<=1;
        if(anim_error!=0)faults[2]<=1;
      end
    end
    assign ev_req=|faults;
    assign ev_code={5'd0,faults};
    assign ev_cnt=12'd0;
    assign ev_src=1'b0;
end endgenerate

assign uart_txd = uart_tx_line;
// ================== D02(S1) / D03(S1) END ====================

assign routed_ir_action=scene_menu_resume ? 3'd2:focus_ok_sys && brw_q2 ? 3'd1:local_next ? 3'd6:ir_action;
assign routed_ir_valid=scene_menu_resume || (focus_ok_sys && brw_q2) || (ir_action_valid && !dyn_active && !ir_focus_capture) || local_next;
assign focus_scene_sys=dyn_active || dyn_audio;
assign focus_frame=focus_vs_d && !vs_w;
endmodule 

// 130 television test card: 800x600 active pixels, entirely combinational.
// No memories, multipliers, frame stores, or timing generators are added.
module test_card_130(
 input wire active,de,input wire [10:0] x,y,
 input wire [23:0] normal_rgb,output wire [23:0] rgb);
 reg [23:0] card;
 reg [7:0] ramp,gray;
 reg [10:0] offset;
 always @* begin
   card=24'h000000; ramp=0; gray=0; offset=0;
   if(y<11'd400)begin
     if(x<114)card=24'hFFFFFF;
     else if(x<228)card=24'hFFFF00;
     else if(x<343)card=24'h00FFFF;
     else if(x<457)card=24'h00FF00;
     else if(x<571)card=24'hFF00FF;
     else if(x<686)card=24'hFF0000;
     else card=24'h0000FF;
   end else if(y<11'd450)begin
     if(x<114)card=24'h0000FF;
     else if(x<228)card=24'hFF00FF;
     else if(x<343)card=24'hFFFF00;
     else if(x<457)card=24'hFF0000;
     else if(x<571)card=24'h00FFFF;
     else if(x<686)card=24'h000000;
     else card=24'hFFFFFF;
   end else if(y<11'd530)begin
     if(x<480)begin
       // 255 -> 1 across the left 60 percent, shift/add only.
       gray=8'd255-((x>>1)+(x>>5)); card={gray,gray,gray};
     end else begin
       // Six 64-pixel hue segments; first five fit the 320-pixel region.
       offset=x-11'd480; ramp={offset[5:0],2'b00};
       case(offset[8:6])
        0:card={8'hFF,ramp,8'h00};
        1:card={8'hFF-ramp,8'hFF,8'h00};
        2:card={8'h00,8'hFF,ramp};
        3:card={8'h00,8'hFF-ramp,8'hFF};
        default:card={ramp,8'h00,8'hFF};
       endcase
     end
   end else if(x<480)begin
     // Sixteen discrete grayscale steps; right region remains black.
     if(x<30)gray=0;
     else if(x<60)gray=17;
     else if(x<90)gray=34;
     else if(x<120)gray=51;
     else if(x<150)gray=68;
     else if(x<180)gray=85;
     else if(x<210)gray=102;
     else if(x<240)gray=119;
     else if(x<270)gray=136;
     else if(x<300)gray=153;
     else if(x<330)gray=170;
     else if(x<360)gray=187;
     else if(x<390)gray=204;
     else if(x<420)gray=221;
     else if(x<450)gray=238;
     else gray=255;
     card={gray,gray,gray};
   end
 end
 assign rgb=active ? (de ? card:24'h000000):normal_rgb;
endmodule
