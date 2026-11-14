`timescale 1ns/1ps
/*********************************************************************
 * media_player_control -- 播放器控制层(54-A1 自 sd_card_bmp 整体拆出)
 * 完赛思路 control 层对位(讲义第三讲 §3.2 / 008 §二):
 *   "何时发起加载、轮播计时"归控制层; 本模块同时收拢 48-S1 恢复策略
 *   (recovery 三态语义)与 52-D3 观测仪(metrics 层)。
 * 搬移纪律: 全部逻辑自 sd_card_bmp(52 定稿版) 逐字迁出, 改名仅限端口化
 *   (reader_ready/scan_busy/aud_busy/load_error 原为 wrapper 内部互连);
 *   寄存器结构与时序语义一字未动。
 * ---------------- 历史锚点(随代码迁自 sd_card_bmp, 勿删) ----------------
 * [51-F1] 时基常量必须保持定宽字面量(MS_DIV_MAX=16'd49999), 不由 CLK_HZ/
 *   参数派生 —— E4 期与 51 期两次"轮播整 2×"(3s 实跑 6s)的第一根因。
 *   sd 域时钟若将来改动, 必须同步改本行(见 51-F1 交付记录)。
 * [51-F2] 毫秒计数的使能门控三根线(ready/scan/aud)一律取触发器输出 ——
 *   bmp_read.v `assign ready=(state==ST_IDLE)` 是组合译码引线, 直接当时钟
 *   使能用会被布局扰动打折(实测周期正好 2.000×), 15 卡 E 型定式:
 *   "组合引线当时钟使能 = 高危形状, 一律先寄存一拍"。
 * [52-D3] free_ms/fire_lost/ur_cnt 三件只读观测仪, "隔次事件被吃"分型仪表
 *   (案例13), 板级健康口径 dbg_skip={fire_lost,ur_cnt} 恒 07/0。
 * [48-S1] 恢复环三态 = ST_OK(正常轮播) / ST_RETRY(首败原地重读一次) /
 *   ST_DEGRADED(再败立即跳过+保留上一帧, image_index 仅成功提交天然保证)。
 *   正常路径(load_error 恒 0)除脉冲清零外零动作。
 *********************************************************************/
module media_player_control(
    input  wire        clk,            // sd_card_clk(50M, 与 bmp_read 同域)
    input  wire        rst,            // 高有效, 接 ~rst_sd_n
    // ---- 策略输入 ----
    input  wire        sw_mode,        // SW3 原始电平: 0=自动轮播 1=手动(本模块内消抖)
    input  wire        key_next,       // KEY2 切图事件口(顶层 key_input 拉宽 8 拍, 本域三拍沿检)
    input  wire [15:0] period_ms,      // 轮播周期 ms(500..30000, 顶层钳位后 2FF; 复位默认 3000)
    // ---- 存储子系统状态(sd_card_bmp 导出) ----
    input  wire        reader_ready,   // bmp_read 空闲(组合口, 本模块内先寄存再消费)
    input  wire        scan_busy,      // wav_scan 占用 SD 读总线(上电一次)
    input  wire        aud_busy,       // WAV 播放占用 SD 读总线
    input  wire        load_error,     // bmp_read 失败 1 拍脉冲(48-S1 机制口)
    input  wire [3:0]  image_index,    // 当前图号(变化 = 成功提交)
    input  wire [3:0]  dbg_skip_bmp,   // bmp_read 连续跳图计数(D3 覆盖 mux 的旁路输入)
    // ---- 控制/观测输出 ----
    output reg         next_req,       // 切图请求(1 拍脉冲 -> bmp_read ST_IDLE)
    output reg         reload_req,     // 原地重读请求(恢复环 ST_RETRY)
    output wire        auto_mode,      // 1=自动轮播(数码管/串口观测)
    output wire [3:0]  dbg_skip,       // 52-D3 口径: fire_lost ? {1,ur_cnt} : dbg_skip_bmp
    output wire [15:0] ms_peak_o       // 52-D3: 上一次自动触发的自由跑毫秒数(串口 PRD=)
);
    // 51-F1: 定宽字面量时基(50MHz 下 1ms = 50000 拍), 不由任何参数派生
    localparam [15:0] MS_DIV_MAX = 16'd49999;
    reg [15:0] ms_div;    // 当前毫秒内的拍计数
    reg [15:0] ms_cnt;    // 已计毫秒数(触发/切模式时清零)
    reg [15:0] ms_peak;   // 上一次触发时刻的自由跑毫秒数(52-D3, 健康轮播 ≈period_ms)
    assign ms_peak_o = ms_peak;

    // busy 口径与 sd_card_bmp.busy 同源(=~reader_ready); 此处只喂观测仪
    wire busy = ~reader_ready;

    // ==================== 52-D3 观测件(只读, 不驱动任何功能) ====================
    // free_ms   自由跑毫秒(无门控, 仅触发时清零) —— 供 ms_peak 锁"真实触发间隔";
    // fire_lost 触发后 ~1.3ms 内 busy 未上升 = 脉冲丢失(H1);
    // ur_cnt    自上次图号提交以来的 busy 上升次数(H3: 快失败/retry 每次都抬 busy)。
    reg [15:0] free_div, free_ms;
    reg        fire_arm, fire_lost, busy_d;
    reg [15:0] fire_tmr;
    reg [2:0]  ur_cnt;
    reg [3:0]  idx_d;
    always @(posedge clk or posedge rst) begin
      if (rst) begin free_div<=16'd0; free_ms<=16'd0; end
      else if (next_req) begin free_ms<=16'd0; free_div<=16'd0; end     // 触发即清零(间隔起点)
      else if (free_div>=MS_DIV_MAX) begin free_div<=16'd0; free_ms<=free_ms+16'd1; end
      else free_div<=free_div+16'd1;
    end
    always @(posedge clk or posedge rst) begin
      if (rst) begin fire_arm<=1'b0; fire_lost<=1'b0; fire_tmr<=16'd0; busy_d<=1'b0; end
      else begin
        busy_d<=busy;
        if (busy && !busy_d) fire_arm<=1'b0;                            // 装载已启动=消费成功
        else if (fire_arm) begin
          if (fire_tmr<16'hFFFF) fire_tmr<=fire_tmr+16'd1;
          else begin fire_lost<=1'b1; fire_arm<=1'b0; end               // 1.3ms 仍无 busy = 丢
        end
        if (next_req) begin fire_arm<=1'b1; fire_tmr<=16'd0; end
        if (busy && !busy_d) fire_lost<=1'b0;                           // 任何成功装载清旗
      end
    end
    always @(posedge clk or posedge rst) begin
      if (rst) begin ur_cnt<=3'd0; idx_d<=4'd0; end
      else begin
        idx_d<=image_index;
        if (image_index!=idx_d) ur_cnt<=3'd0;                           // 图号提交=一轮干净结束
        else if (busy && !busy_d && ur_cnt<3'd7) ur_cnt<=ur_cnt+3'd1;   // busy 上升计数(饱和)
      end
    end
    assign dbg_skip = fire_lost ? {1'b1, ur_cnt} : dbg_skip_bmp;

    // ==================== 51-F2: 计时门控寄存切割(E 型定式) ====================
    // 只切计时门控这三根(下游所有输入直接来自触发器); 总线 mux 与 busy 输出
    // 留在 sd_card_bmp(功能契约与"报数"提交点, 不动 —— A2 再收编)。
    reg gate_ready_q, gate_scan_q, gate_aud_q;
    always @(posedge clk or posedge rst)
      if (rst)     begin gate_ready_q<=1'b0; gate_scan_q<=1'b0; gate_aud_q<=1'b0; end
      else         begin gate_ready_q<=reader_ready; gate_scan_q<=scan_busy; gate_aud_q<=aud_busy; end

    // SW3 电平消抖(ax_debounce 内含 2FF 同步, 异步拨码安全): mode_lvl=消抖后电平
    wire mode_lvl;
    ax_debounce #(.N(20),.FREQ(50),.MAX_TIME(20)) u_mode_db(
      .clk(clk),.rst(rst),.button_in(sw_mode),.button_posedge(),.button_negedge(),.button_out(mode_lvl));
    wire mode_auto = ~mode_lvl;   // 1=自动

    // 45-S2b: key_next 是顶层拉宽 8 拍的跨域事件脉冲, 必须按沿消费 ——
    // 电平锁存会在脉冲持续期内重复锁存(一次按键连切两张), 三拍同步+上升沿检测。
    reg kn_s1, kn_s2, kn_s3;
    always @(posedge clk or posedge rst)
      if (rst) begin kn_s1<=1'b0; kn_s2<=1'b0; kn_s3<=1'b0; end
      else begin kn_s1<=key_next; kn_s2<=kn_s1; kn_s3<=kn_s2; end
    wire key_next_ev = kn_s2 & ~kn_s3;

    // ---- 自动/手动模式 + 毫秒粒度轮播 + 48-S1 恢复环(自 sd_card_bmp 逐字迁出) ----
    // 只在 reader_ready(=bmp_read 空闲)时触发 next_req, 避免加载中途被打断;
    // 扫描/音频占用总线期间门控切图(按下暂存, 占用结束补发)。加载时间不计入
    // 轮播间隔(讲义第三讲 §1.8 官方口径)。转场中切图语义见 transition_ctrl。
    reg auto_mode_r, manual_pending;
    reg load_error_seen;                       // 当前图已失败过一次(重试配额)
    reg [3:0] imgidx_q;                        // image_index 提交检测(成功提交=保留上一帧语义)
    always @(posedge clk or posedge rst) begin
      if(rst) begin auto_mode_r<=1'b1; manual_pending<=0; next_req<=0; ms_div<=16'd0; ms_cnt<=16'd0; ms_peak<=16'd0;
        reload_req<=0; load_error_seen<=0; imgidx_q<=4'd0; end
      else begin
        next_req<=0;
        // ---- 48-S1: 恢复环(首败原地重读 / 再败立即跳过; 配额复位=复位/任何
        //      next_req 前进/image_index 变化)。load_error 恒 0 时本段零动作。 ----
        reload_req<=0;
        if(load_error) begin
          if(!load_error_seen) begin
            load_error_seen<=1; reload_req<=1;      // 首次失败: 原地重读当前图
          end else begin
            load_error_seen<=0; next_req<=1;        // 再失败: 立即跳过(不等计时器)
          end
        end
        if(next_req) load_error_seen<=0;            // 任何前进 = 新一张图, 配额重置
        if(image_index != imgidx_q) load_error_seen<=0;   // 成功提交同样重置
        imgidx_q<=image_index;
        if(mode_auto != auto_mode_r) begin auto_mode_r<=mode_auto; ms_div<=16'd0; ms_cnt<=16'd0; end
        if(key_next_ev) manual_pending<=1;          // 沿消费(每颗 8 拍事件恰一次)
        // 51-F2 寄存切割: 三根门控一律走触发器输出(原为组合译码引线)
        if(gate_ready_q && !gate_scan_q && !gate_aud_q) begin
          if(manual_pending) begin next_req<=1; manual_pending<=0; ms_div<=16'd0; ms_cnt<=16'd0; end
          else if(auto_mode_r) begin
            // 每满 1ms(50000 拍)毫秒计数 +1; 计到 period_ms-1 即切下一张。
            // period_ms=3000 时 = 3000x50000 拍 = 3.000000s。
            if(ms_div>=MS_DIV_MAX) begin
              ms_div<=16'd0;
              if(ms_cnt>=(period_ms-16'd1)) begin next_req<=1; ms_peak<=free_ms; ms_cnt<=16'd0; end  // 52-D3: 锁真实触发间隔
              else ms_cnt<=ms_cnt+1'b1;
            end else ms_div<=ms_div+1'b1;
          end else begin ms_div<=16'd0; ms_cnt<=16'd0; end
        end
      end
    end
    assign auto_mode = auto_mode_r;
endmodule
