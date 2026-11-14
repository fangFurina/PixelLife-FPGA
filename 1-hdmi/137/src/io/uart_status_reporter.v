`timescale 1ns/1ps
/*********************************************************************
 * uart_status_reporter.v -- 34 架构对齐 D02[UART 观测地基] S1
 *
 * 职责: 周期状态行 + 开机横幅, 经 uart_tx(115200 8N1) 输出。
 *
 * 契约:
 *   - 只读采集: 本模块不驱动任何被观测信号(全部 input), 不改现有数据通路。
 *   - 时钟: 主逻辑在 clk(50MHz 晶振) 域; sd_clk(50MHz PLL) 域只做
 *     "节拍同步 + 源域快照锁存", 快照经 2FF 回 clk 域。
 *   - 跨域方案(同频异源, 不能用单拍脉冲):
 *       clk 域 200ms 计数 -> tick_tgl 翻转 -> 2FF 进 sd_clk 域
 *       -> 边沿检测得 sd_capture -> 锁存 8 个 sd 域量(准静态)
 *       -> 快照总线 2FF 回 clk 域(稳定 200ms, 无瞬态混值)。
 *   - 门控: UART_EN=0 时请求恒 0(发送器输出恒 0, 死逻辑由综合剪除)。
 *     [注: 不用 generate 包裹 + generate 内嵌 function —— TD 6.2.1 在该
 *      组合下 elaborate 崩溃(coredump), 实测于 2026-09-09; 改为模块级
 *      函数 + 参数门控, 语义等价。]
 *
 * 帧格式(S1, 固定宽度):
 *   开机横幅(29B): 57_h1_01 boot, bit=<8位十六进制>CRLF
 *   状态行(109B) : N=000123 ST=1 IMG=2/5 AUTO=1 BUSY=0 WAV=3
 *                  BC=05/05 REG=0 LG=0 DBG=07/0 PRD=03000 AU=0 U=0000
 *                  MNT=1/00/08/G0 CRLF
 *                  (46-S2: 尾部追加 AU=/U= 12B, 82B -> 94B;
 *                   54-A6-S1: 尾部追加 MNT= 15B, 94B -> 109B)
 *
 * D03 S1 扩展(2026-09-10): 新增第三类行 = 事件行(kind=2), 由 error_collect.v
 *   只读采集器给出的 (ev_code, ev_cnt) 组帧, 发完整行后回 ev_ack 单拍应答。
 *   事件行(51B): EV NT=000123 CODE=02 SRC=BMP CNT=003 ST=1 IMG=2/5 CRLF
 *     NT  = 最近一条状态行的行号(事件行不占用状态行号 -> "N 连号"性质不变)
 *     SRC = 由 CODE 派生的 3 字符定宽来源(SEL/BMP/SD/TR/WAV)
 *     ST/IMG = 本模块 200ms 快照(与相邻状态行同值, 便于按时间对齐)
 *   调度: 横幅 > 状态行 > 事件行; 事件只在空隙发, 不挤掉 200ms 状态行;
 *         状态行节拍不丢(发送中途来 tick -> stat_pend 挂起, 发完立即补发)。

 * 43-S1 修订(2026-09-12, 上报对齐 = 010 D02-S2 顺延):
 *   (a) 横幅前缀 '36_intro'->'42_s3c_1'->**'43_s1_01'**, BIT_ID 默认 3600_0001->**4301_0001**
 *       —— BIT_ID 编码 = 43(工程) 01(步号 S1) 0001(构建序号), 使**逐件可辨**
 *       (42 教训: C3/C4/D 三颗 BIT_ID 全同, 固化回执无法从横幅区分是哪一颗)。
 *   (b) 状态行尾部**追加** " PRD=03000"(10B, 72B->82B, last_idx 71->81):
 *       轮播周期 ms 的 5 位十进制(零填充), 由本模块内部 double-dabble 生成。
 *       **只追加不重排** ⇒ 既有字段顺序/偏移一字未动, 下游解析不破。
 *       **不加 VOL=** —— 音量档已由用户拍板取消(S4 作废), 不做板载音量调节。
 *   (c) 入参错配订正: BIT_ID 默认值此前与 top.v 的例化值(4200_0003)不一致,
 *       而 sim/tb_uart_status_reporter.v 又用的是 3600_0001 且期望 42000003
 *       ⇒ 该 TB 自 42-S3c 起一直 FAIL(不在回归清单内, 所以没人发现)。
 *       43-S1 把默认值/例化值/TB 期望三处统一到 4301_0001, 并把该 TB 纳入回归。
 *
 * 51-S4 修订(2026-09-16, 身份: 横幅 '51_s4_01 boot, bit=51540001'):
 *   BIT_ID **5154_0001**(51 工程 · 步 S4 · 构建 01)。本步 RTL 侧**只动身份常量**,
 *   实体改动在 `constraints/top.sdc`(收窄 set_false_path 的 s1 匹配面, 见那里 §②)。
 *   步号取 S4 而非后续 F 系: 它不是"修某颗坏件", 而是把 51-S2 留下的约束技术债订正。
 * ⚠ 51-D2 起的观测量保留说明: 本模块 `PRD=` 自 D2 起报的是**本轮实际数到的毫秒数**
 *   (F2 定案件带此口径, 它同时是"计数有没有被跳过"的自检口)。S4 沿用, 不回调。
 *
 * 52-S1 修订(2026-09-17, 身份: 横幅 '52_s1_01 boot, bit=52010001'):
 *   BIT_ID **5201_0001**(52 工程 · 步 S1 · 构建 01)。切图音效货架步:
 *   blip 链以 BLIP_EN=0 货架进工程(零贡献, SHA 双证见 52-S1 交付记录),
 *   本步实体可见改动 = 身份常量 + 编码器 aud_boost 口 tie 1'b0。
 *   52 的 S0 未出件, 身份自 S1 起跳(开户口径 52_s0_01/5200_0001 仅登记未用)。
 * 52-S1 构建 02(2026-09-17): BIT_ID **5201_0002**, 横幅前缀不变(步号粒度)。
 *   01 号板级出"隔次事件被吃"(自动轮播 15→30 格交替/手动要按两下, 见
 *   52-S1_板级取证记录); 网表与 51-S4 恒等 ⇒ 布局重掷对策, 构建 02 = seed2。
 *
 * 54-A1 修订(2026-09-17, 身份: 横幅 '54_a1_01 boot, bit=54A10001'):
 *   (A1 内容略 —— 见交付记录)
 *
 * 54-A2 修订(2026-09-18, 身份: 横幅 '54_a2_01 boot, bit=54A20001'):
 *   BIT_ID **54A2_0001**(54 工程 · 步 A2 · 构建 01)。SD 读总线仲裁器收编步,
 *   本模块一行未动, 仅身份常量随步更新。
 * 54-A2 构建 02(2026-09-18): BIT_ID **54A2_0002**, 横幅前缀不变(步号粒度)。
 *   01 号板级自动轮播计数段复发 2×(案例13/52-S1 同族布局敏感) ⇒ A2b = 允许线
 *   寄存一拍(sd_read_arbiter 内, 15 卡定式), 本模块仍仅身份常量随步更新。
 * 54-A3 修订(2026-09-18, 身份: 横幅 '54_a3_01 boot, bit=54A30001'):
 *   BIT_ID **54A3_0001**。装载事件协议步: bmp_read 出 req/done 契约 toggle,
 *   busy/state_code 降级纯观测; 本模块仍仅身份常量随步更新。
 * 54-A3 构建 02(2026-09-18): BIT_ID **54A3_0002**, 横幅前缀不变。01 号板级卡
 *   开场动画(首图提交 0->0 值不变, done toggle 值追踪法失效 => active 恒 1
 *   => boot_pic_ready 永假) ⇒ 构建02 = done toggle 改锚提交动作脉冲。
 * 54-A6-S0 修订(2026-09-18, 身份: 横幅 '54_a6_01 boot, bit=54A60001'):
 *   BIT_ID **54A6_0001**。目录簇链环防护步: bmp_read/wav_scan/fss 三处加
 *   步数守卫(详见各文件头); 本模块仍仅身份常量随步更新(横幅字节表 7'd4: 3->6)。
 * 54-A6-S1 修订(2026-09-18, 身份: 横幅 '54_a6_01 boot, bit=54A60002'):
 *   BIT_ID **54A6_0002**。fss(第 4 总线消费者)观测步: 状态行尾部追加 MNT= 字段
 *   (15B, 只追加不重排); 新入参 sd_mnt_ok/sd_mnt_err/sd_tbl_count/sd_scan_guard
 *   走既有 200ms 快照总线(sd 域锁存 -> 2FF 回 clk 域), 无新跨域形状。
 * 56-H1 修订(2026-09-19, 身份: 横幅 '56_h1_01 boot, bit=56010001'):
 *   BIT_ID **5601_0001**(56 工程 · 步 H1(资源审计与回收) · 构建 01)。56 = 55 副本
 *   (方案卡 56_资源审计与回收; H 非 hex 位 -> 步号 01, 照 48-s5->4805 先例)。
 *   (起点树 54/src = S2 树); P1 = 成对豁免改写 + 三对真数据跨域上界
 *   (clk<->sd / clk<->video / sd<->video, set_max_delay -datapath_only),
 *   本模块仍仅身份常量随步更新(横幅字节表 7'd3/7'd4)。
 * 62-A2 修订(2026-09-20, 身份: 横幅 '62_a2_01 boot, bit=62A20001'):
 *   BIT_ID **62A2_0001**(62 工程 · 步 A2(分辨率档放开=区间判据) · 构建 01)。
 *   仅身份常量随步更新。62 = 61 定稿副本(方案卡 62_图片缩放与缩略图);
 *   62-A1 期已修正 61 遗留的三处口径不自洽并统一步号机制。
 * 62-A1 修订(2026-09-20, 身份: 横幅 '62_a1_01 boot, bit=62A10001'):
 *   BIT_ID **62A1_0001**(62 工程 · 步 A1(缩放器缩小能力) · 构建 01)。
 * 60-IR-S1 修订(2026-09-20, 身份: 横幅 '60_i1_01 boot, bit=60A10001'):
 *   BIT_ID **60A1_0001**(60 工程 · 步 IR-S1(NEC 解码+键值标定) · 构建 01)。
 *   实体改动 = 新增 ev_src 输入(1=IR 载荷槽) + srcc 增加 "IR " 分支
 *   (红外命令码 0x02/0x10/0x30 与既有错误码撞名, 靠源标志区分);
 *   事件行格式/字段序不变(只追加 SRC 取值)。
 *   BIT_ID **54A1_0001**(54 工程 · 步 A1 · 构建 01)。54 = 52 定稿副本承载
 *   架构分层重优(方案卡 54_架构分层解耦); A1 = 控制层拆出
 *   media_player_control(时基/门控/恢复策略/D3 观测仪自 sd_card_bmp 整体迁出,
 *   语义逐字保留)。本模块一行未动, 仅身份常量随步更新。
 * 75-A1 身份准备(2026-09-25, 身份: 横幅 '75_a1_01 boot, bit=75A10001'):
 *   生产顶层既有的 BANK_STATUS/THUMBNAIL_BUILD=1 组合直接映射为 75 前缀;
 *   横幅最后两位继续取 BIT_ID[7:0]。默认全 0 保持 62 回归口径。
 * 76-A1 身份准备(2026-09-26, 身份: 横幅 '76_a1_01 boot, bit=76A10001'):
 *   76 = 75 定稿树副本; 横幅第 2 字节 THUMBNAIL_BUILD 分支 "5"->"6"(75->76 前缀),
 *   其余映射不动。实体改动在别处(缩略图视图 OSD 隐藏), 本模块仅身份常量。
 *
 * 来源: 组帧/发送模式参考 a_code/2-demo/2-micu/10_uart_loopback/10_notes/
 *       code/src/uart_response_tx.v(active/byte_index/waiting_done + 查表逐字节发)。
 * 编写: 2026-09-09
 *********************************************************************/
module uart_status_reporter #(
    parameter MINIMAL_DIAGNOSTICS=0,
    parameter AMBIENT_STATUS=0,
    parameter ALS_TELEMETRY=0,
    parameter TH_TELEMETRY=0,
    parameter ANIM_STATUS=0,
    parameter SCENE_STATUS=0,
    parameter integer REPORT_CLKS = 10_000_000,   // 200ms @50MHz
    parameter integer BOOT_CLKS   =  5_000_000,   // 100ms @50MHz
    parameter [31:0]  BIT_ID      = 32'h62A2_0001,   // 62-a2(分辨率档放开, 横幅 62_a2_01, 构建序号 01)
    parameter         UART_EN     = 1'b1,
    parameter         BANK_STATUS = 1'b0,
    parameter         THUMBNAIL_BUILD = 1'b0,
    parameter         INTERACTIVE_BUILD = 1'b0,
    parameter         IR_STATUS = 1'b0
)(
    input wire th_sample,th_valid,th_negative,
    input wire [15:0] th_temp_bcd,th_hum_bcd,th_raw_t,th_raw_h,
    input wire [3:0] th_error,
    input wire ambient_status_auto,ambient_status_valid,
    input wire [3:0] ambient_status_level,
    input wire ambient_sample,
    input wire [15:0] ambient_raw,ambient_filtered,
    input wire [3:0] ambient_target,
    input  wire        clk,
    input  wire        rst_n,
    // uart_tx 握手
    input  wire        tx_busy,
    input  wire        tx_done,
    output reg         tx_start,
    output reg  [7:0]  tx_data,
    // sd_card_clk 域只读采集(本模块内含快照锁存)
    input  wire        sd_clk,
    input  wire [3:0]  sd_state_code,
    input  wire [3:0]  sd_image_index,
    input  wire [3:0]  sd_image_count,
    input  wire        sd_busy,
    input  wire        sd_auto_mode,
    input  wire [2:0]  sd_wav_count,
    input  wire [4:0]  sd_dbg_state,
    input  wire [3:0]  sd_dbg_skip,
    // 54-A6-S1: fss(第 4 总线消费者)观测(sd 域准静态, 收口后不变) -> 状态行 MNT= 字段
    input  wire        sd_mnt_ok,
    input  wire [7:0]  sd_mnt_err,
    input  wire [4:0]  sd_tbl_count,
    input  wire        sd_scan_guard,       // 54-A6-S0: wav_scan 目录链环守卫命中过
    // 准静态量(clk / video 域)
    input  wire [4:0]  bright_lvl,
    input  wire [3:0]  contrast_lvl,
    input  wire        disp_region,
    input  wire        legacy_mode,
    // 43-S1: 轮播周期(ms, clk 域准静态; 顶层已钳到 500..30000) -> 状态行 PRD= 字段
    input  wire [15:0] period_ms,
    // 46-S2: 音频观测(clk 域准静态; 顶层已 2FF) -> 状态行尾部 AU=/U= 字段(只追加)
    //   aud_obs = {started, wav_active}: 2'b00=空闲 / 2'b11=出声中 / 2'b10=起播后滞回停样
    input  wire [1:0]  aud_obs,
    input  wire [15:0] aud_underrun,
    // D03 S1: 事件通道(只读采集器 error_collect -> 事件行), 电平保持到 ev_ack
    input  wire        ev_req,
    input  wire [7:0]  ev_code,
    input  wire [11:0] ev_cnt,
    input  wire        ev_src,        // 60-IR-S1: 1=IR 载荷槽(ev_code=红外命令码) -> SRC=IR
    output reg         ev_ack,
    input wire [3:0] sd_bank_valid,
    input wire [3:0] sd_bank_failed,
    input wire [7:0] sd_bank_error,
    // 75-a2: 主题观测(sd 域准静态, 模块内 200ms 快照) -> 状态行尾部 TH=/TV=
    input wire [1:0] sd_theme_active,
    input wire       sd_theme_active_valid,
    input wire [3:0] sd_theme_tv_mask,     // [t]=主题t资源齐备(图片装载&音频绑定)
    input wire [7:0] ir_address,ir_command,ir_frames,ir_repeats,ir_drops,
    input wire [2:0] ir_map_status,ir_ui_status,
    input wire [3:0] sd_anim_state,
    input wire [7:0] sd_anim_error,
    input wire [19:0] sd_anim_words,
    input wire [1:0] sd_scene_status // {underflow, active}; independent of loader AN
);


    // Production-minimal UART: one banner, then one line per sticky category.
    // ev_code[2:0] is a source-domain sticky mask, never a pulse payload.
    function [7:0] slim_hex;
      input [3:0] nib;
      begin slim_hex=(nib<10)?(8'd48+{4'd0,nib}):(8'd55+{4'd0,nib}); end
    endfunction
    function [7:0] slim_boot_byte;
      input [4:0] idx;
      begin case(idx)
      5'd0: slim_boot_byte=slim_hex(BIT_ID[31:28]);
      5'd1: slim_boot_byte=slim_hex(BIT_ID[27:24]);
      5'd2: slim_boot_byte=8'h5F;
      5'd3: slim_boot_byte=8'h61;
      5'd4: slim_boot_byte=slim_hex(BIT_ID[19:16]);
      5'd5: slim_boot_byte=8'h5F;
      5'd6: slim_boot_byte=slim_hex(BIT_ID[7:4]);
      5'd7: slim_boot_byte=slim_hex(BIT_ID[3:0]);
      5'd8: slim_boot_byte=8'h20;
      5'd9: slim_boot_byte=8'h62;
      5'd10: slim_boot_byte=8'h6F;
      5'd11: slim_boot_byte=8'h6F;
      5'd12: slim_boot_byte=8'h74;
      5'd13: slim_boot_byte=8'h2C;
      5'd14: slim_boot_byte=8'h20;
      5'd15: slim_boot_byte=8'h62;
      5'd16: slim_boot_byte=8'h69;
      5'd17: slim_boot_byte=8'h74;
      5'd18: slim_boot_byte=8'h3D;
      5'd19: slim_boot_byte=slim_hex(BIT_ID[31:28]);
      5'd20: slim_boot_byte=slim_hex(BIT_ID[27:24]);
      5'd21: slim_boot_byte=slim_hex(BIT_ID[23:20]);
      5'd22: slim_boot_byte=slim_hex(BIT_ID[19:16]);
      5'd23: slim_boot_byte=slim_hex(BIT_ID[15:12]);
      5'd24: slim_boot_byte=slim_hex(BIT_ID[11:8]);
      5'd25: slim_boot_byte=slim_hex(BIT_ID[7:4]);
      5'd26: slim_boot_byte=slim_hex(BIT_ID[3:0]);
      5'd27: slim_boot_byte=8'h0D;
      5'd28: slim_boot_byte=8'h0A;
      default:slim_boot_byte=8'h0A;
      endcase end
    endfunction
    function [7:0] slim_error_byte;
      input [4:0] idx; input [1:0] category;
      begin case(idx)
        0:slim_error_byte="E";1:slim_error_byte="R";2:slim_error_byte="R";
        3:slim_error_byte="=";4:slim_error_byte="0";
        5:slim_error_byte=8'd49+{6'd0,category};
        6:slim_error_byte=8'h0D;default:slim_error_byte=8'h0A;
      endcase end
    endfunction

    function [7:0] slim_als_byte;
      input [5:0] idx;input [41:0] snapshot;
      begin case(idx)
       0:slim_als_byte="A";1:slim_als_byte="L";2:slim_als_byte="S";
       3,5,7:slim_als_byte=" ";4:slim_als_byte=snapshot[41]?"A":"M";
       6:slim_als_byte=snapshot[40]?"V":"N";8:slim_als_byte="B";
       9:slim_als_byte="=";10:slim_als_byte=(snapshot[39:36]>=10)?"1":"0";
       11:slim_als_byte=8'd48+((snapshot[39:36]>=10)?(snapshot[39:36]-4'd10):snapshot[39:36]);
       12:slim_als_byte=ALS_TELEMETRY?" ":8'h0D;13:slim_als_byte=ALS_TELEMETRY?"R":8'h0A;
       14,21,28:slim_als_byte="=";
       15:slim_als_byte=slim_hex(snapshot[35:32]);16:slim_als_byte=slim_hex(snapshot[31:28]);
       17:slim_als_byte=slim_hex(snapshot[27:24]);18:slim_als_byte=slim_hex(snapshot[23:20]);
       19,26:slim_als_byte=" ";20:slim_als_byte="F";
       22:slim_als_byte=slim_hex(snapshot[19:16]);23:slim_als_byte=slim_hex(snapshot[15:12]);
       24:slim_als_byte=slim_hex(snapshot[11:8]);25:slim_als_byte=slim_hex(snapshot[7:4]);
       27:slim_als_byte="T";29:slim_als_byte=(snapshot[3:0]>=10)?"1":"0";
       30:slim_als_byte=8'd48+((snapshot[3:0]>=10)?(snapshot[3:0]-4'd10):snapshot[3:0]);
       31:slim_als_byte=8'h0D;default:slim_als_byte=8'h0A;
      endcase end
    endfunction
    function [7:0] slim_th_byte;
      input [5:0] idx;input [69:0] snapshot;
      begin case(idx)
       0:slim_th_byte=8'h54;
       1:slim_th_byte=8'h48;
       2:slim_th_byte=8'h20;
       3:slim_th_byte=snapshot[69]?"V":"N";
       4:slim_th_byte=8'h20;
       5:slim_th_byte=8'h54;
       6:slim_th_byte=8'h3D;
       7:slim_th_byte=snapshot[68]?"-":"+";
       8:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[67:64]}):"-";
       9:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[63:60]}):"-";
       10:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[59:56]}):"-";
       11:slim_th_byte=8'h2E;
       12:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[55:52]}):"-";
       13:slim_th_byte=8'h43;
       14:slim_th_byte=8'h20;
       15:slim_th_byte=8'h48;
       16:slim_th_byte=8'h3D;
       17:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[51:48]}):"-";
       18:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[47:44]}):"-";
       19:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[43:40]}):"-";
       20:slim_th_byte=8'h2E;
       21:slim_th_byte=snapshot[69]?(8'd48+{4'd0,snapshot[39:36]}):"-";
       22:slim_th_byte=8'h25;
       23:slim_th_byte=8'h20;
       24:slim_th_byte=8'h52;
       25:slim_th_byte=8'h54;
       26:slim_th_byte=8'h3D;
       27:slim_th_byte={4'h8,snapshot[35:32]};
       28:slim_th_byte={4'h8,snapshot[31:28]};
       29:slim_th_byte={4'h8,snapshot[27:24]};
       30:slim_th_byte={4'h8,snapshot[23:20]};
       31:slim_th_byte=8'h20;
       32:slim_th_byte=8'h52;
       33:slim_th_byte=8'h48;
       34:slim_th_byte=8'h3D;
       35:slim_th_byte={4'h8,snapshot[19:16]};
       36:slim_th_byte={4'h8,snapshot[15:12]};
       37:slim_th_byte={4'h8,snapshot[11:8]};
       38:slim_th_byte={4'h8,snapshot[7:4]};
       39:slim_th_byte=8'h20;
       40:slim_th_byte=8'h45;
       41:slim_th_byte=8'h3D;
       42:slim_th_byte={4'h8,snapshot[3:0]};
       43:slim_th_byte=8'h0D;
       44:slim_th_byte=8'h0A;
       default:slim_th_byte=8'h0A;
      endcase end
    endfunction
      function integer boot_width;
        input integer n; integer v;
        begin v=n-1;boot_width=0;while(v>0)begin boot_width=boot_width+1;v=v>>1;end
          if(boot_width<1)boot_width=1;
        end
      endfunction
    generate if(MINIMAL_DIAGNOSTICS) begin: minimal_diag
      localparam integer BW=boot_width(BOOT_CLKS);
      reg [BW-1:0] boot_count;
      reg boot_pending,active,waiting,launching,is_error,is_als,is_th;
      // Sensor numeric registers commit only on th_sample and stay stable afterwards.
      // Keep only valid/error event metadata; one full snapshot freezes each line.
      reg th_pending;reg [4:0] th_meta;reg [69:0] th_snapshot;
      wire [69:0] th_now={th_valid,th_negative,th_temp_bcd,th_hum_bcd,th_raw_t,th_raw_h,th_error};
      reg [5:0] als_reported;reg [41:0] als_snapshot;
      reg [35:0] measurement;reg measure_pending;
      wire [5:0] als_now={ambient_status_auto,ambient_status_valid,ambient_status_level};
      wire [7:0] th_byte=is_th?slim_th_byte(index,th_snapshot):is_als?slim_als_byte(index,als_snapshot):is_error?slim_error_byte(index[4:0],category):slim_boot_byte(index[4:0]);
      reg [5:0] index;
      reg [1:0] category;
      reg [2:0] fault_s1,fault_s2,reported;
      wire [2:0] pending=fault_s2 & ~reported;
      always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin fault_s1<=0;fault_s2<=0;end
        else begin fault_s1<=ev_code[2:0];fault_s2<=fault_s1;end
      end
      always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin
          boot_count<=0;boot_pending<=1;active<=0;waiting<=0;launching<=0;
          is_error<=0;is_als<=0;is_th<=0;th_pending<=0;th_meta<=0;th_snapshot<=0;measurement<=0;measure_pending<=0;als_reported<=6'h3F;als_snapshot<=0;index<=0;category<=0;reported<=0;
          tx_start<=0;tx_data<=0;ev_ack<=0;
        end else begin
          tx_start<=0;ev_ack<=0;
          if(TH_TELEMETRY && th_sample)begin th_pending<=1;th_meta<={th_valid,th_error};end
          if(ALS_TELEMETRY && ambient_sample)begin
            measurement<={ambient_raw,ambient_filtered,ambient_target};measure_pending<=1;
          end
          if(boot_pending && boot_count<BOOT_CLKS-1)boot_count<=boot_count+1'b1;
          if(UART_EN)begin
            if(!active)begin
              if(boot_pending && boot_count==BOOT_CLKS-1)begin
                boot_pending<=0;active<=1;is_error<=0;is_als<=0;is_th<=0;index<=0;
              end else if(!boot_pending && |pending)begin
                active<=1;is_error<=1;is_als<=0;is_th<=0;index<=0;
                if(pending[0])begin category<=0;reported[0]<=1;end
                else if(pending[1])begin category<=1;reported[1]<=1;end
                else begin category<=2;reported[2]<=1;end
              end else if(!boot_pending && TH_TELEMETRY && (th_pending || th_sample))begin
                active<=1;is_error<=0;is_als<=0;is_th<=1;index<=0;
                th_snapshot<={(th_sample?th_valid:th_meta[4]),th_now[68:4],(th_sample?th_error:th_meta[3:0])};th_pending<=0;
              end else if(!boot_pending && AMBIENT_STATUS && (als_now!=als_reported || (ALS_TELEMETRY && measure_pending)))begin
                active<=1;is_error<=0;is_als<=1;is_th<=0;index<=0;
                als_snapshot<={als_now,(ALS_TELEMETRY && ambient_sample)?{ambient_raw,ambient_filtered,ambient_target}:measurement};als_reported<=als_now;
                measure_pending<=0; // The fresh sample, if present, was included above.
              end
            end else if(launching)begin launching<=0;waiting<=1;end
            else if(waiting)begin
              if(tx_done)begin
                waiting<=0;
                if(index==(is_th?6'd44:is_als?(ALS_TELEMETRY?6'd32:6'd13):is_error?6'd7:6'd28))active<=0;
                else index<=index+1'b1;
              end
            end else if(!tx_busy)begin
              tx_data<=th_byte[7]?slim_hex(th_byte[3:0]):th_byte;
              tx_start<=1;launching<=1;
            end
          end
        end
      end
    end else begin: full_diag
    // ================= 1) clk 域: 报告节拍 + 上电延时 + 跨域 toggle =================
    reg [23:0] tick_cnt;
    reg        tick_tgl;
    reg [22:0] boot_cnt;
    reg        boot_pending;

    wire tick_fire = (tick_cnt == REPORT_CLKS[23:0] - 24'd1);
    wire boot_fire = boot_pending && (boot_cnt == BOOT_CLKS[22:0] - 23'd1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tick_cnt <= 24'd0;
            tick_tgl <= 1'b0;
        end else if (tick_fire) begin
            tick_cnt <= 24'd0;
            tick_tgl <= ~tick_tgl;
        end else begin
            tick_cnt <= tick_cnt + 24'd1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            boot_cnt     <= 23'd0;
            boot_pending <= 1'b1;
        end else if (boot_fire) begin
            boot_pending <= 1'b0;
        end else if (boot_pending) begin
            boot_cnt <= boot_cnt + 23'd1;
        end
    end

    // ================= 2) sd_clk 域: toggle 2FF + 边沿检测 + 快照 =================
    reg        tgl_s1, tgl_s2, tgl_s3;
    reg [3:0]  s_state, s_idx, s_cnt, s_skip;
    reg [2:0]  s_wav;
    reg [4:0]  s_dbg;
    reg        s_busy, s_auto;
    // 54-A6-S1: fss 观测量并入快照总线(准静态, 收口后不变 => 无瞬态混值风险)
    reg        s_mok, s_gua;
    reg [7:0]  s_merr;
    reg [4:0]  s_tcnt;

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            tgl_s1 <= 1'b0; tgl_s2 <= 1'b0; tgl_s3 <= 1'b0;
        end else begin
            tgl_s1 <= tick_tgl;
            tgl_s2 <= tgl_s1;
            tgl_s3 <= tgl_s2;
        end
    end

    wire sd_capture = tgl_s2 ^ tgl_s3;   // toggle 变化 = 一次采样节拍
    reg [31:0] anim_snap,anim_s1,anim_s2;
    reg [1:0] scene_snap,scene_s1,scene_s2;
    always @(posedge sd_clk or negedge rst_n)
      if(!rst_n)scene_snap<=0;
      else if(sd_capture)scene_snap<=SCENE_STATUS ? sd_scene_status : 2'd0;
    always @(posedge clk or negedge rst_n)
      if(!rst_n)begin scene_s1<=0;scene_s2<=0;end
      else begin scene_s1<=scene_snap;scene_s2<=scene_s1;end
    always @(posedge sd_clk or negedge rst_n)
      if(!rst_n)anim_snap<=0;
      else if(sd_capture)anim_snap<=ANIM_STATUS ? {sd_anim_state,sd_anim_error,sd_anim_words} : 32'd0;
    always @(posedge clk or negedge rst_n)
      if(!rst_n)begin anim_s1<=0;anim_s2<=0;end
      else begin anim_s1<=anim_snap;anim_s2<=anim_s1;end
    reg [15:0] bank_snap,bank_s1,bank_s2;
    always @(posedge sd_clk or negedge rst_n)
        if(!rst_n) bank_snap<=0;
        else if(sd_capture) bank_snap<={sd_bank_valid,sd_bank_failed,sd_bank_error};
    always @(posedge clk or negedge rst_n)
        if(!rst_n) begin bank_s1<=0;bank_s2<=0;end
        else begin bank_s1<=bank_snap;bank_s2<=bank_s1;end
    // 75-a2: 主题观测快照(同款节拍锁存 + 2FF; {valid,active,tv_mask})
    reg [6:0] theme_snap,theme_s1,theme_s2;
    always @(posedge sd_clk or negedge rst_n)
        if(!rst_n) theme_snap<=7'd0;
        else if(sd_capture) theme_snap<={sd_theme_active_valid,sd_theme_active,
                                         sd_theme_tv_mask};
    always @(posedge clk or negedge rst_n)
        if(!rst_n) begin theme_s1<=0;theme_s2<=0;end
        else begin theme_s1<=theme_snap;theme_s2<=theme_s1;end
    wire [3:0] th_val = theme_s2[6] ? {2'b00, theme_s2[5:4]} : 4'hF;   // TH=F 无主题
    wire [3:0] tv_val = theme_s2[3:0];                                 // TV= 四主题资源齐备掩码

    always @(posedge sd_clk or negedge rst_n) begin
        if (!rst_n) begin
            s_state <= 4'd0; s_idx <= 4'd0; s_cnt <= 4'd0; s_skip <= 4'd0;
            s_wav   <= 3'd0; s_dbg <= 5'd0; s_busy <= 1'b0; s_auto <= 1'b1;
            s_mok <= 1'b0; s_merr <= 8'd0; s_tcnt <= 5'd0; s_gua <= 1'b0;   // 54-A6-S1
        end else if (sd_capture) begin
            s_state <= sd_state_code;
            s_idx   <= sd_image_index;
            s_cnt   <= sd_image_count;
            s_skip  <= sd_dbg_skip;
            s_wav   <= sd_wav_count;
            s_dbg   <= sd_dbg_state;
            s_busy  <= sd_busy;
            s_auto  <= sd_auto_mode;
            s_mok   <= sd_mnt_ok;                                           // 54-A6-S1
            s_merr  <= sd_mnt_err;
            s_tcnt  <= sd_tbl_count;
            s_gua   <= sd_scan_guard;
        end
    end

    // ================= 3) clk 域: 快照 2FF 回读 + video 准静态 2FF =================
    reg [3:0] r_state1, r_state2, r_idx1, r_idx2, r_cnt1, r_cnt2, r_skip1, r_skip2;
    reg [2:0] r_wav1, r_wav2;
    reg [4:0] r_dbg1, r_dbg2;
    reg       r_busy1, r_busy2, r_auto1, r_auto2, r_reg1, r_reg2, r_leg1, r_leg2;
    reg       r_mok1, r_mok2, r_gua1, r_gua2;                       // 54-A6-S1
    reg [7:0] r_merr1, r_merr2;
    reg [4:0] r_tcnt1, r_tcnt2;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state1 <= 4'd0; r_state2 <= 4'd0;
            r_idx1   <= 4'd0; r_idx2   <= 4'd0;
            r_cnt1   <= 4'd0; r_cnt2   <= 4'd0;
            r_skip1  <= 4'd0; r_skip2  <= 4'd0;
            r_wav1   <= 3'd0; r_wav2   <= 3'd0;
            r_dbg1   <= 5'd0; r_dbg2   <= 5'd0;
            r_busy1  <= 1'b0; r_busy2  <= 1'b0;
            r_auto1  <= 1'b1; r_auto2  <= 1'b1;
            r_reg1   <= 1'b0; r_reg2   <= 1'b0;
            r_leg1   <= 1'b0; r_leg2   <= 1'b0;
            r_mok1 <= 1'b0; r_mok2 <= 1'b0;                         // 54-A6-S1
            r_merr1 <= 8'd0; r_merr2 <= 8'd0;
            r_tcnt1 <= 5'd0; r_tcnt2 <= 5'd0;
            r_gua1  <= 1'b0; r_gua2  <= 1'b0;
        end else begin
            r_state1 <= s_state;      r_state2 <= r_state1;
            r_idx1   <= s_idx;        r_idx2   <= r_idx1;
            r_cnt1   <= s_cnt;        r_cnt2   <= r_cnt1;
            r_skip1  <= s_skip;       r_skip2  <= r_skip1;
            r_wav1   <= s_wav;        r_wav2   <= r_wav1;
            r_dbg1   <= s_dbg;        r_dbg2   <= r_dbg1;
            r_busy1  <= s_busy;       r_busy2  <= r_busy1;
            r_auto1  <= s_auto;       r_auto2  <= r_auto1;
            r_reg1   <= disp_region;  r_reg2   <= r_reg1;
            r_leg1   <= legacy_mode;  r_leg2   <= r_leg1;
            r_mok1   <= s_mok;        r_mok2   <= r_mok1;           // 54-A6-S1
            r_merr1  <= s_merr;       r_merr2  <= r_merr1;
            r_tcnt1  <= s_tcnt;       r_tcnt2  <= r_tcnt1;
            r_gua1   <= s_gua;        r_gua2   <= r_gua1;
        end
    end

    // ================= 4) 行号 BCD 计数器(免除法) =================
    reg [23:0] line_bcd;
    wire c0 = (line_bcd[3:0]    == 4'd9);
    wire c1 = c0 && (line_bcd[7:4]   == 4'd9);
    wire c2 = c1 && (line_bcd[11:8]  == 4'd9);
    wire c3 = c2 && (line_bcd[15:12] == 4'd9);
    wire c4 = c3 && (line_bcd[19:16] == 4'd9);

    wire [23:0] bcd_next;
    assign bcd_next[3:0]   = c0 ? 4'd0 : (line_bcd[3:0]   + 4'd1);
    assign bcd_next[7:4]   = c0 ? (c1 ? 4'd0 : (line_bcd[7:4]   + 4'd1)) : line_bcd[7:4];
    assign bcd_next[11:8]  = c1 ? (c2 ? 4'd0 : (line_bcd[11:8]  + 4'd1)) : line_bcd[11:8];
    assign bcd_next[15:12] = c2 ? (c3 ? 4'd0 : (line_bcd[15:12] + 4'd1)) : line_bcd[15:12];
    assign bcd_next[19:16] = c3 ? (c4 ? 4'd0 : (line_bcd[19:16] + 4'd1)) : line_bcd[19:16];
    assign bcd_next[23:20] = c4 ? ((line_bcd[23:20] == 4'd9) ? 4'd0 : (line_bcd[23:20] + 4'd1))
                                : line_bcd[23:20];

    // ================= 5) BC 两档: 0..10 -> 2 位十进制 =================
    wire [3:0] br_tens  = (bright_lvl >= 5'd20) ? 4'd2 : (bright_lvl >= 5'd10) ? 4'd1 : 4'd0;
    wire [3:0] br_units = (bright_lvl >= 5'd20) ? 4'd0 : (bright_lvl >= 5'd10) ? (bright_lvl[3:0] - 4'd10) : bright_lvl[3:0];
    wire [3:0] ct_tens  = (contrast_lvl >= 4'd10) ? 4'd1 : 4'd0;
    wire [3:0] ct_units = (contrast_lvl >= 4'd10) ? (contrast_lvl - 4'd10) : contrast_lvl;
    // 54-A6-S1: MNT= 字段 tbl_count(0..31) 的十位/个位(准静态快照, 纯组合)
    wire [4:0] mnt_rem  = (r_tcnt2 >= 5'd20) ? (r_tcnt2 - 5'd20) :
                          (r_tcnt2 >= 5'd10) ? (r_tcnt2 - 5'd10) : r_tcnt2;
    wire [3:0] mnt_t10  = (r_tcnt2 >= 5'd20) ? 4'd2 :
                          (r_tcnt2 >= 5'd10) ? 4'd1 : 4'd0;
    wire [3:0] mnt_u    = mnt_rem[3:0];   // mnt_rem <= 9, 恒在 4bit 内

    // ================= 5b) 43-S1: PRD 字段来源 —— period_ms -> 5 位十进制 BCD =================
    // 顺序 double-dabble(移位加 3, 16 拍一次): 无除法器、无乘法器、无 DSP。
    // 只在"上电首次 / 值发生变化"时重算一次, 其余时间 prd_bcd 保持不动 ——
    // 不向时序通路引入任何新的长组合路径(教训: 自写换算模块塞进唯一计时通路 = 案例08)。
    // 双缓冲: 转换在 bcd_w 里进行, 结算那一拍才载入 prd_bcd ⇒ 状态行读不到半成品。
    // 算法来源: 41-S4 seg7_panel.v 同款(41 判否与本模块无关, 算法本身已过其单元 TB)。
    reg  [19:0] bcd_w;      // double-dabble 工作寄存器
    reg  [19:0] prd_bcd;    // 已完成的最新 BCD(状态行 7'd75..79 读它)
    reg  [15:0] shf_r;
    reg  [4:0]  bit_r;
    reg         dd_run;
    reg  [15:0] pm_last;
    reg         prd_valid;  // 上电后还没算过 -> 强制算一次(否则默认 3000 == pm_last 会漏算)

    function [19:0] add3;   // 逐 nibble: >=5 先加 3, 再左移(dabble)
        input [19:0] v;
        reg [3:0] n0, n1, n2, n3, n4;
        begin
            n0 = v[3:0];  n1 = v[7:4];  n2 = v[11:8];  n3 = v[15:12];  n4 = v[19:16];
            if (n0 > 4'd4) n0 = n0 + 4'd3;
            if (n1 > 4'd4) n1 = n1 + 4'd3;
            if (n2 > 4'd4) n2 = n2 + 4'd3;
            if (n3 > 4'd4) n3 = n3 + 4'd3;
            if (n4 > 4'd4) n4 = n4 + 4'd3;
            add3 = {n4, n3, n2, n1, n0};
        end
    endfunction

    wire [19:0] bcd_adj = add3(bcd_w);
    wire [19:0] bcd_nxt = {bcd_adj[18:0], shf_r[15]};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bcd_w     <= 20'd0;
            prd_bcd   <= 20'd0;
            shf_r     <= 16'd0;
            bit_r     <= 5'd0;
            dd_run    <= 1'b0;
            pm_last   <= 16'd3000;
            prd_valid <= 1'b0;
        end else if (!dd_run) begin
            if (!prd_valid || (period_ms != pm_last)) begin
                dd_run <= 1'b1;
                shf_r  <= period_ms;
                bcd_w  <= 20'd0;
                bit_r  <= 5'd16;
            end
        end else begin
            bcd_w  <= bcd_nxt;
            shf_r  <= {shf_r[14:0], 1'b0};
            bit_r  <= bit_r - 5'd1;
            if (bit_r == 5'd1) begin
                dd_run    <= 1'b0;
                pm_last   <= period_ms;
                prd_valid <= 1'b1;
                prd_bcd   <= bcd_nxt;   // 末拍结果
            end
        end
    end

    // ================= 6) 请求与发送器 =================
    // D03 S1: 三类行 —— 0=开机横幅(29B) 1=状态行(82B) 2=事件行(51B)
    //   优先级 横幅 > 状态行 > 事件行: 状态行的 200ms 节拍永不因事件行丢失,
    //   事件行只在发送器空隙发出(空闲时立即发, 最长等一条状态行 ≈6.3ms)。
    localparam [1:0] K_BANNER = 2'd0, K_STATUS = 2'd1, K_EVENT = 2'd2, K_IR=2'd3;
    reg ir_pend;
    reg [7:0] ira_q,irc_q,irf_q,irr_q,ird_q;
    reg [2:0] irm_q,iru_q;

    reg  stat_pend;                      // 状态行节拍挂起(发送中途来 tick 也不丢)
    reg  boot_req;                       // 横幅挂起

    wire start_banner = boot_req;
    wire start_status = stat_pend;
    wire start_event  = ev_req;
    wire any_req      = UART_EN && (start_banner | start_status | start_event | (IR_STATUS && ir_pend));

    reg        active;
    reg [1:0]  kind;
    reg [7:0]  bindex;                     // 75-a2: 保持 7 位(状态行 119B -> 128B)
    reg        wdone;
    // 事件行内的 ST/IMG: 行起始时锁存, 保证整行取自同一时刻的快照
    reg [3:0]  ev_st_q, ev_idx_q, ev_cnt_q;
    wire [7:0] last_idx = (kind == K_BANNER) ? 7'd28 :    // 横幅 29B (D03: 前缀缩短)
                          (kind == K_STATUS) ? (ANIM_STATUS ? (SCENE_STATUS ? 8'd152 : 8'd145) : BANK_STATUS ? 7'd127 : 7'd108) :
                          (kind == K_IR) ? 7'd36 : 7'd50;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active    <= 1'b0;
            kind      <= K_STATUS;
            bindex    <= 7'd0;
            wdone     <= 1'b0;
            tx_start  <= 1'b0;
            tx_data   <= 8'd0;
            line_bcd  <= 24'd0;
            stat_pend <= 1'b0;
            boot_req  <= 1'b0;
            ev_ack    <= 1'b0;
            ev_st_q   <= 4'd0;
            ev_idx_q  <= 4'd0;
            ev_cnt_q  <= 4'd0;
            ir_pend<=0;ira_q<=0;irc_q<=0;irf_q<=0;irr_q<=0;ird_q<=0;irm_q<=0;iru_q<=0;
        end else begin
            tx_start <= 1'b0;
            ev_ack   <= 1'b0;

            // ---- 请求挂起(下面启动分支里同拍可立即清掉, 非阻塞写序保证后者胜) ----
            if (boot_fire) boot_req <= 1'b1;
            if (tick_fire && ~boot_pending && ~boot_req) stat_pend <= 1'b1;
            if (IR_STATUS && tick_fire && !boot_pending && !boot_req)ir_pend<=1;

            if (!active) begin
                if (any_req && !tx_busy) begin
                    active <= 1'b1;
                    kind   <= start_banner ? K_BANNER :
                              (start_status ? K_STATUS : (start_event ? K_EVENT : K_IR));
                    bindex <= 7'd0;
                    wdone  <= 1'b0;
                    if (start_banner) boot_req  <= 1'b0;
                    if (start_status) stat_pend <= 1'b0;
                    if (start_status) line_bcd  <= bcd_next;  // 仅状态行占行号
                    if(!start_banner && !start_status && !start_event)begin
                        ir_pend<=0;
                        ira_q<=ir_address;irc_q<=ir_command;irf_q<=ir_frames;
                        irr_q<=ir_repeats;ird_q<=ir_drops;irm_q<=ir_map_status;iru_q<=ir_ui_status;
                    end
                    if (~start_banner & ~start_status) begin  // 本轮为事件行
                        ev_st_q  <= r_state2;
                        ev_idx_q <= r_idx2;
                        ev_cnt_q <= r_cnt2;
                    end
                end
            end else if (!wdone && !tx_busy) begin
                tx_data  <= ascii_byte(byte_of(kind, bindex));
                tx_start <= 1'b1;
                wdone    <= 1'b1;
            end else if (wdone && tx_done) begin
                wdone <= 1'b0;
                if (bindex == last_idx) begin
                    active <= 1'b0;
                    bindex <= 7'd0;
                    if (kind == K_EVENT) ev_ack <= 1'b1;  // 事件行发完 -> 采集器收到应答
                end else begin
                    bindex <= bindex + 7'd1;
                end
            end
        end
    end

    // ================= 7) ASCII 助手(模块级函数) =================
    function [7:0] hexc;
        input [3:0] v;
        begin
            // ASCII literals have bit 7 clear; defer hex conversion until
            // after the byte mux so all fields share one converter.
            hexc = {4'h8, v};
        end
    endfunction

    function [7:0] ascii_byte;
        input [7:0] v;
        begin
            ascii_byte = v[7] ?
                ((v[3:0]<4'd10) ? (8'h30+{4'd0,v[3:0]}) :
                                  (8'h37+{4'd0,v[3:0]})) : v;
        end
    endfunction

    function [7:0] bitc;
        input v;
        begin
            bitc = v ? 8'h31 : 8'h30;
        end
    endfunction

    // 46-S2: 音频状态字符 {started, wav_active}: 00='0'(空闲) / 01,11='1'(出声中)
    //        / 10='2'(起播后滞回停样, 即欠载滞回区间)
    function [7:0] auc;
        input [1:0] s;
        begin
            if (s == 2'b10) auc = "2";
            else            auc = bitc(s[0]);
        end
    endfunction

    // ================= 8) 字节查表(模块级函数) =================
    // 事件行 SRC 字段(3 字符定宽), 由错误码派生: 00=SEL 01/02/0A/0B=BMP 10=SD 20=TR 30=WAV
    // 60-IR-S1: ev_src=1 时恒为 "IR "(ev_code 是红外命令码, 0x02/0x10/0x30 与
    //           既有错误码撞名, 必须靠源标志区分; 调用点读模块输入, 事件行发送
    //           期间 ev_src 与 ev_code 同拍稳定)
    function [7:0] srcc;
        input [7:0] c;
        input [1:0] n;
        begin
            if (ev_src) srcc = (n == 2'd0) ? "I" : ((n == 2'd1) ? "R" : " ");
            else case (c)
                8'h00:   srcc = (n == 2'd0) ? "S" : ((n == 2'd1) ? "E" : "L");
                8'h10:   srcc = (n == 2'd0) ? "S" : ((n == 2'd1) ? "D" : " ");
                8'h20:   srcc = (n == 2'd0) ? "T" : ((n == 2'd1) ? "R" : " ");
                8'h30:   srcc = (n == 2'd0) ? "W" : ((n == 2'd1) ? "A" : "V");
                default: srcc = (n == 2'd0) ? "B" : ((n == 2'd1) ? "M" : "P");
            endcase
        end
    endfunction

    function [7:0] byte_of;
        input [1:0] k;
        input [7:0] i;
        begin
            if(k==K_IR)begin
                case(i)
                    7'd0: byte_of = "I";
                    7'd1: byte_of = "R";
                    7'd2: byte_of = " ";
                    7'd3: byte_of = "A";
                    7'd4: byte_of = "=";
                    7'd5: byte_of = hexc(ira_q[7:4]);
                    7'd6: byte_of = hexc(ira_q[3:0]);
                    7'd7: byte_of = " ";
                    7'd8: byte_of = "C";
                    7'd9: byte_of = "=";
                    7'd10: byte_of = hexc(irc_q[7:4]);
                    7'd11: byte_of = hexc(irc_q[3:0]);
                    7'd12: byte_of = " ";
                    7'd13: byte_of = "F";
                    7'd14: byte_of = "=";
                    7'd15: byte_of = hexc(irf_q[7:4]);
                    7'd16: byte_of = hexc(irf_q[3:0]);
                    7'd17: byte_of = " ";
                    7'd18: byte_of = "R";
                    7'd19: byte_of = "=";
                    7'd20: byte_of = hexc(irr_q[7:4]);
                    7'd21: byte_of = hexc(irr_q[3:0]);
                    7'd22: byte_of = " ";
                    7'd23: byte_of = "D";
                    7'd24: byte_of = "=";
                    7'd25: byte_of = hexc(ird_q[7:4]);
                    7'd26: byte_of = hexc(ird_q[3:0]);
                    7'd27: byte_of = " ";
                    7'd28: byte_of = "K";
                    7'd29: byte_of = "=";
                    7'd30: byte_of = hexc({1'b0,irm_q});
                    7'd31: byte_of = " ";
                    7'd32: byte_of = "U";
                    7'd33: byte_of = "=";
                    7'd34: byte_of = hexc({1'b0,iru_q});
                    7'd35: byte_of = 8'h0D;
                    7'd36: byte_of = 8'h0A;
                    default:byte_of=8'h0A;
                endcase
            end else if (k == K_BANNER) begin
                // ---- 开机横幅(29B): <8字符前缀> boot, bit=<8hex>CRLF ----
                // 默认全 0 = 62 口径；75 生产件 = BANK_STATUS/THUMBNAIL_BUILD=1、
                // INTERACTIVE_BUILD=0，得到 75_a1_01。
                // 横幅最后两位继续取 BIT_ID[7:0]（8 字符长度不变 ⇒ 仍 29B、last_idx 不动）。
                // 目的：板上烧的是哪一颗可从串口一行读出。前缀只到"工程+步号"粒度，
                //       逐件区分靠紧随其后的 BIT_ID（54 A6 0001 编码 = 工程/步号/构建序号）。
                // ★ 纪律：横幅前缀硬编码在本 function 内，改它必须**同步三处**
                //   —— 本 function 的 8 个字节 + sim/tb_uart_status_reporter.v
                //      + sim/tb_d03_e2e.v 的期望字符串（漏一处 = 回归假 FAIL）。
                case (i)
                    7'd0:  byte_of = THUMBNAIL_BUILD ? hexc(BIT_ID[31:28]) : BANK_STATUS ? "7" : "6";
                    7'd1:  byte_of = THUMBNAIL_BUILD ? hexc(BIT_ID[27:24]) : BANK_STATUS ? "3" : "2";
                    7'd2:  byte_of = "_";
                    7'd3:  byte_of = INTERACTIVE_BUILD ? "b" : "a";
                    7'd4:  byte_of = hexc(BIT_ID[19:16]);   // 75-a2: 步号随 BIT_ID(75A2->a2)
                    7'd5:  byte_of = "_";
                    7'd6:  byte_of = THUMBNAIL_BUILD ? hexc(BIT_ID[7:4]) : "0";
                    7'd7:  byte_of = THUMBNAIL_BUILD ? hexc(BIT_ID[3:0]) : "1";
                    7'd8:  byte_of = " ";
                    7'd9:  byte_of = "b";
                    7'd10: byte_of = "o";
                    7'd11: byte_of = "o";
                    7'd12: byte_of = "t";
                    7'd13: byte_of = ",";
                    7'd14: byte_of = " ";
                    7'd15: byte_of = "b";
                    7'd16: byte_of = "i";
                    7'd17: byte_of = "t";
                    7'd18: byte_of = "=";
                    7'd19: byte_of = hexc(BIT_ID[31:28]);
                    7'd20: byte_of = hexc(BIT_ID[27:24]);
                    7'd21: byte_of = hexc(BIT_ID[23:20]);
                    7'd22: byte_of = hexc(BIT_ID[19:16]);
                    7'd23: byte_of = hexc(BIT_ID[15:12]);
                    7'd24: byte_of = hexc(BIT_ID[11:8]);
                    7'd25: byte_of = hexc(BIT_ID[7:4]);
                    7'd26: byte_of = hexc(BIT_ID[3:0]);
                    7'd27: byte_of = 8'h0D;
                    default: byte_of = 8'h0A;
                endcase
            end else if (k == K_EVENT) begin
                // ---- 事件行 (51B) ----
                // EV NT=000123 CODE=02 SRC=BMP CNT=003 ST=1 IMG=2/5 CRLF
                case (i)
                    7'd0:  byte_of = "E";
                    7'd1:  byte_of = "V";
                    7'd2:  byte_of = " ";
                    7'd3:  byte_of = "N";
                    7'd4:  byte_of = "T";
                    7'd5:  byte_of = "=";
                    7'd6:  byte_of = hexc(line_bcd[23:20]);
                    7'd7:  byte_of = hexc(line_bcd[19:16]);
                    7'd8:  byte_of = hexc(line_bcd[15:12]);
                    7'd9:  byte_of = hexc(line_bcd[11:8]);
                    7'd10: byte_of = hexc(line_bcd[7:4]);
                    7'd11: byte_of = hexc(line_bcd[3:0]);
                    7'd12: byte_of = " ";
                    7'd13: byte_of = "C";
                    7'd14: byte_of = "O";
                    7'd15: byte_of = "D";
                    7'd16: byte_of = "E";
                    7'd17: byte_of = "=";
                    7'd18: byte_of = hexc(ev_code[7:4]);
                    7'd19: byte_of = hexc(ev_code[3:0]);
                    7'd20: byte_of = " ";
                    7'd21: byte_of = "S";
                    7'd22: byte_of = "R";
                    7'd23: byte_of = "C";
                    7'd24: byte_of = "=";
                    7'd25: byte_of = srcc(ev_code, 2'd0);
                    7'd26: byte_of = srcc(ev_code, 2'd1);
                    7'd27: byte_of = srcc(ev_code, 2'd2);
                    7'd28: byte_of = " ";
                    7'd29: byte_of = "C";
                    7'd30: byte_of = "N";
                    7'd31: byte_of = "T";
                    7'd32: byte_of = "=";
                    7'd33: byte_of = hexc(ev_cnt[11:8]);
                    7'd34: byte_of = hexc(ev_cnt[7:4]);
                    7'd35: byte_of = hexc(ev_cnt[3:0]);
                    7'd36: byte_of = " ";
                    7'd37: byte_of = "S";
                    7'd38: byte_of = "T";
                    7'd39: byte_of = "=";
                    7'd40: byte_of = hexc(ev_st_q);
                    7'd41: byte_of = " ";
                    7'd42: byte_of = "I";
                    7'd43: byte_of = "M";
                    7'd44: byte_of = "G";
                    7'd45: byte_of = "=";
                    7'd46: byte_of = hexc(ev_idx_q);
                    7'd47: byte_of = "/";
                    7'd48: byte_of = hexc(ev_cnt_q);
                    7'd49: byte_of = 8'h0D;
                    default: byte_of = 8'h0A;
                endcase
            end else begin
                // ---- 状态行: N=000123 ST=1 IMG=2/5 AUTO=1 BUSY=0 WAV=3
                //              BC=05/05 REG=0 LG=0 DBG=07/0 PRD=03000 CRLF (82B) ----
                case (i)
                    7'd0:  byte_of = "N";
                    7'd1:  byte_of = "=";
                    7'd2:  byte_of = hexc(line_bcd[23:20]);
                    7'd3:  byte_of = hexc(line_bcd[19:16]);
                    7'd4:  byte_of = hexc(line_bcd[15:12]);
                    7'd5:  byte_of = hexc(line_bcd[11:8]);
                    7'd6:  byte_of = hexc(line_bcd[7:4]);
                    7'd7:  byte_of = hexc(line_bcd[3:0]);
                    7'd8:  byte_of = " ";
                    7'd9:  byte_of = "S";
                    7'd10: byte_of = "T";
                    7'd11: byte_of = "=";
                    7'd12: byte_of = hexc(r_state2);
                    7'd13: byte_of = " ";
                    7'd14: byte_of = "I";
                    7'd15: byte_of = "M";
                    7'd16: byte_of = "G";
                    7'd17: byte_of = "=";
                    7'd18: byte_of = hexc(r_idx2);
                    7'd19: byte_of = "/";
                    7'd20: byte_of = hexc(r_cnt2);
                    7'd21: byte_of = " ";
                    7'd22: byte_of = "A";
                    7'd23: byte_of = "U";
                    7'd24: byte_of = "T";
                    7'd25: byte_of = "O";
                    7'd26: byte_of = "=";
                    7'd27: byte_of = bitc(r_auto2);
                    7'd28: byte_of = " ";
                    7'd29: byte_of = "B";
                    7'd30: byte_of = "U";
                    7'd31: byte_of = "S";
                    7'd32: byte_of = "Y";
                    7'd33: byte_of = "=";
                    7'd34: byte_of = bitc(r_busy2);
                    7'd35: byte_of = " ";
                    7'd36: byte_of = "W";
                    7'd37: byte_of = "A";
                    7'd38: byte_of = "V";
                    7'd39: byte_of = "=";
                    7'd40: byte_of = hexc({1'b0, r_wav2});
                    7'd41: byte_of = " ";
                    7'd42: byte_of = "B";
                    7'd43: byte_of = "C";
                    7'd44: byte_of = "=";
                    7'd45: byte_of = hexc(br_tens);
                    7'd46: byte_of = hexc(br_units);
                    7'd47: byte_of = "/";
                    7'd48: byte_of = hexc(ct_tens);
                    7'd49: byte_of = hexc(ct_units);
                    7'd50: byte_of = " ";
                    7'd51: byte_of = "R";
                    7'd52: byte_of = "E";
                    7'd53: byte_of = "G";
                    7'd54: byte_of = "=";
                    7'd55: byte_of = bitc(r_reg2);
                    7'd56: byte_of = " ";
                    7'd57: byte_of = "L";
                    7'd58: byte_of = "G";
                    7'd59: byte_of = "=";
                    7'd60: byte_of = bitc(r_leg2);
                    7'd61: byte_of = " ";
                    7'd62: byte_of = "D";
                    7'd63: byte_of = "B";
                    7'd64: byte_of = "G";
                    7'd65: byte_of = "=";
                    7'd66: byte_of = hexc({3'd0, r_dbg2[4]});
                    7'd67: byte_of = hexc(r_dbg2[3:0]);
                    7'd68: byte_of = "/";
                    7'd69: byte_of = hexc(r_skip2);
                    // ---- 43-S1 尾部追加(不重排既有字段): " PRD=03000" (10B) ----
                    7'd70: byte_of = " ";
                    7'd71: byte_of = "P";
                    7'd72: byte_of = "R";
                    7'd73: byte_of = "D";
                    7'd74: byte_of = "=";
                    7'd75: byte_of = hexc(prd_bcd[19:16]);
                    7'd76: byte_of = hexc(prd_bcd[15:12]);
                    7'd77: byte_of = hexc(prd_bcd[11:8]);
                    7'd78: byte_of = hexc(prd_bcd[7:4]);
                    7'd79: byte_of = hexc(prd_bcd[3:0]);
                    // ---- 46-S2 尾部追加(不重排既有字段): " AU=x U=xxxx" (12B) ----
                    // AU: 0=空闲 / 1=出声中(wav_active) / 2=起播后滞回停样(started&&!active)
                    // U : underrun_cnt 4 位十六进制(DBG/CODE 同款 hex 口径)
                    7'd80: byte_of = " ";
                    7'd81: byte_of = "A";
                    7'd82: byte_of = "U";
                    7'd83: byte_of = "=";
                    7'd84: byte_of = auc(aud_obs);
                    7'd85: byte_of = " ";
                    7'd86: byte_of = "U";
                    7'd87: byte_of = "=";
                    7'd88: byte_of = hexc(aud_underrun[15:12]);
                    7'd89: byte_of = hexc(aud_underrun[11:8]);
                    7'd90: byte_of = hexc(aud_underrun[7:4]);
                    7'd91: byte_of = hexc(aud_underrun[3:0]);
                    // ---- 54-A6-S1 尾部追加(不重排既有字段): " MNT=1/00/08/G0" (15B, 94B -> 109B) ----
                    // MNT: fss(第 4 总线消费者)观测 = <mnt_ok>/<mnt_err 2hex>/
                    //      <tbl_count 2dec>/G<wav_scan 环守卫命中>。
                    //      与 IMG=/WAV= 对照即可自证两套走查一致(S1 只观测不消费)。
                    7'd92:  byte_of = " ";
                    7'd93:  byte_of = "M";
                    7'd94:  byte_of = "N";
                    7'd95:  byte_of = "T";
                    7'd96:  byte_of = "=";
                    7'd97:  byte_of = bitc(r_mok2);
                    7'd98:  byte_of = "/";
                    7'd99:  byte_of = hexc(r_merr2[7:4]);
                    7'd100: byte_of = hexc(r_merr2[3:0]);
                    7'd101: byte_of = "/";
                    7'd102: byte_of = hexc(mnt_t10);
                    7'd103: byte_of = hexc(mnt_u);
                    7'd104: byte_of = "/";
                    7'd105: byte_of = "G";
                    7'd106: byte_of = bitc(r_gua2);
                    7'd107: byte_of = BANK_STATUS ? " " : 8'h0D;
                    7'd108: byte_of = BANK_STATUS ? "B" : 8'h0A;
                    7'd109: byte_of = "K";
                    7'd110: byte_of = "=";
                    7'd111: byte_of = hexc(bank_s2[15:12]);
                    7'd112: byte_of = "/";
                    7'd113: byte_of = hexc(bank_s2[11:8]);
                    7'd114: byte_of = "/";
                    7'd115: byte_of = hexc(bank_s2[7:4]);
                    7'd116: byte_of = hexc(bank_s2[3:0]);
                    // ---- 75-a2 尾部追加(不重排既有字段): " TH=FTV=F" (119B->128B) ----
                    //   TH=当前主题(F=无) TV=四主题资源齐备掩码(图片装载&音频绑定)。
                    //   索引全 7 位(bindex/last_idx/byte_of 同步 7 位); 逐项 IMG/AUD
                    //   位并入 TV 掩码(面积门禁压力下的等价裁剪, 规划 §7.2 简化口径)。
                    7'd117: byte_of = BANK_STATUS ? " " : 8'h0D;
                    7'd118: byte_of = "T";
                    7'd119: byte_of = "H";
                    7'd120: byte_of = "=";
                    7'd121: byte_of = hexc(th_val);
                    7'd122: byte_of = "T";
                    7'd123: byte_of = "V";
                    7'd124: byte_of = "=";
                    7'd125: byte_of = hexc(tv_val);
                    7'd126: byte_of = ANIM_STATUS ? 8'h20 : 8'h0D;
                    8'd127: byte_of = ANIM_STATUS ? "A" : 8'h0A;
                    8'd128: byte_of = "N";
                    8'd129: byte_of = "=";
                    8'd130: byte_of = hexc(anim_s2[31:28]);
                    8'd131: byte_of = " ";
                    8'd132: byte_of = "E";
                    8'd133: byte_of = "=";
                    8'd134: byte_of = hexc(anim_s2[27:24]);
                    8'd135: byte_of = hexc(anim_s2[23:20]);
                    8'd136: byte_of = " ";
                    8'd137: byte_of = "W";
                    8'd138: byte_of = "=";
                    8'd139: byte_of = hexc(anim_s2[19:16]);
                    8'd140: byte_of = hexc(anim_s2[15:12]);
                    8'd141: byte_of = hexc(anim_s2[11:8]);
                    8'd142: byte_of = hexc(anim_s2[7:4]);
                    8'd143: byte_of = hexc(anim_s2[3:0]);
                    8'd144: byte_of = SCENE_STATUS ? " " : 8'h0D;
                    8'd145: byte_of = SCENE_STATUS ? "S" : 8'h0A;
                    8'd146: byte_of = "C";
                    8'd147: byte_of = "=";
                    8'd148: byte_of = bitc(scene_s2[0]);
                    8'd149: byte_of = "/";
                    8'd150: byte_of = bitc(scene_s2[1]);
                    8'd151: byte_of = 8'h0D;
                    default: byte_of = 8'h0A;
                endcase
            end
        end
    endfunction

    end endgenerate
endmodule
