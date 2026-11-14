`timescale 1ns/1ps
/*********************************************************************
 * period_cfg.v -- 41-S3 轮播周期：钳位 + 换算（纯组合，外置伴生模块）
 *
 * 职责（讲义 §2.2/§3.2, 完赛工程 ERR_PERIOD_RANGE=0x51 口径）：
 *   cfg_ms（请求值，准静态）-> ms_eff（钳到 MIN_MS..MAX_MS）
 *                          -> oor（请求越界标志，驱动 0x51 事件行）
 *                          -> tick_lim（auto_cnt 比较上限 = ms_eff*(CLK_HZ/1000)-1）
 *
 * ★ 禁新增乘法器（DSP 27/29）：CLK_HZ/1000 = 50000 的换算用移位加法
 *   （50000 = 3125<<4, 3125 = 2^11+2^10+2^5+2^4+2^2+2^0）。仅当参数改成
 *   其它 CLK_HZ 时才走通用 `*` 分支（本工程不构建该分支）。
 * ★ 宽度账：ms_eff<=30000 -> m3125<=93,750,000(27bit) -> <<4 = 1.5e9(31bit)
 *   全程 < 2^32，32bit 中间线网无回绕。
 * ★ 复位默认 cfg_ms=3000 时 tick_lim = 3000*50000-1 = 149999999，与
 *   V1.0 的 AUTO_TICKS = CLK_HZ*3-1 **逐位相同**（零回归锚点）。
 *********************************************************************/
`default_nettype none
module period_cfg #(
    parameter integer CLK_HZ = 50000000,
    parameter integer MIN_MS = 500,
    parameter integer MAX_MS = 30000
)(
    input  wire [15:0] cfg_ms,
    output wire [15:0] ms_eff,
    output wire        oor,
    output wire [31:0] tick_lim
);
    localparam [15:0] LO = MIN_MS;    // 定宽 localparam 承接（TD 坑：不对 parameter 位选）
    localparam [15:0] HI = MAX_MS;
    localparam [31:0] K   = CLK_HZ / 1000;

    wire lt_lo = (cfg_ms < LO);
    wire gt_hi = (cfg_ms > HI);
    assign ms_eff = lt_lo ? LO : (gt_hi ? HI : cfg_ms);
    assign oor    = lt_lo | gt_hi;

    generate
    if (K == 32'd50000) begin : g_sh    // 50MHz 主线：移位加法，0 DSP
        wire [31:0] p     = {16'b0, ms_eff};
        wire [31:0] m3125 = (p << 11) + (p << 10) + (p << 5) + (p << 4) + (p << 2) + p;
        assign tick_lim = (m3125 << 4) - 32'd1;
    end else begin : g_gen              // 通用分支（未用）：综合期常量选择
        assign tick_lim = ({16'b0, ms_eff} * K) - 32'd1;
    end
    endgenerate
endmodule
`default_nettype wire
