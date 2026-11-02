`timescale 1ns/1ps
/*********************************************************************
 * disp_state_track.v -- 41-S1 显示状态统一提交（跨三域）
 *
 * 问题（方案卡 §1.1，讲义 §1.6「原子提交」）：信息条 / 数码管图号 / 画面
 * 三个量各自在不同时刻更新 —— 信息条跟 BMP 头解析（早秒级）、数码管跟
 * "整帧写完"（早 ≈267ms）、画面跟 tr_swap。本模块把三者统一到**画面
 * 的提交点**：
 *   - 引擎模式（淡入淡出/栅格/推拉）：信息条与图号在 **tr_swap** 时刻
 *     一起生效（与 disp_region 同一拍）；
 *   - legacy 模式（SW2 拨下，覆盖扫描直写）：没有 tr_swap，提交点 =
 *     **帧写完**（busy 下降沿）—— 覆盖扫描此刻刚好扫完整屏，行为与
 *     V1.0 的"信息条立即跟随"观感最接近且不早于画面。
 *
 * 与方案卡的 1 处偏差（取证修正，2026-09-12）：
 *   卡片 §2.2① 原设计在 write_req 上锁存 staged 值；但 bmp_read.v:405 的
 *   image_index <= target_index 发生在**整帧写完**（ST_FILE->ST_IDLE），
 *   而 write_req 在帧**开始**就拉高（bmp_read.v:366/377）——在 write_req
 *   上锁 idx_sd 会锁到**上一帧**的图号（差一）。故锁存事件改为帧写完
 *   （busy 下降沿），此刻 w/h/idx 三者同时有效且等于刚写完的这一帧。
 *
 * 域与约定：
 *   clk_sd  = sd_card_clk(50M PLL)，rst_sd 高有效（同 sd_card_bmp）；
 *   clk_vid = video_clk(40M)，rst_n 低有效（rst_pix_n）；busy 跨域用
 *   "准静态电平 + 2FF"，帧完成边沿在 video 域内检测（不跨单拍脉冲）；
 *   staged->q2 与 busy 2FF 同为 2 级，边沿再寄 1 级 ⇒ apply 时 q2 必然
 *   已是新值（确定性 1 拍裕量，无数据/触发竞速）。
 *   clk_sys = clk(50M 晶振)，数码管扫描域；idx 为准静态，2FF 即可。
 * 复位默认 640x480 / 图号 0（与 V1.0 的 imgw_q2/image_index 复位值一致）。
 *********************************************************************/
`default_nettype none
module disp_state_track(
    // ---- SD 域：staged 锁存 ----
    input  wire        clk_sd,
    input  wire        rst_sd,        // 1 = 复位（高有效，同 sd_card_bmp.rst）
    input  wire        busy,          // = sd_card_bmp.busy（=~reader_ready）
    input  wire [15:0] w_sd,          // = bmp_img_width
    input  wire [15:0] h_sd,          // = bmp_img_height
    input  wire [3:0]  idx_sd,        // = image_index
    // ---- video 域：swap 生效 ----
    input  wire        clk_vid,
    input  wire        rst_n,         // = rst_pix_n（低有效）
    input  wire        swap,          // = tr_swap
    input  wire        bypass,        // = legacy_mode（video 域）：1=无引擎，帧写完即生效
    output wire [15:0] w_vid,
    output wire [15:0] h_vid,
    // ---- 50M sys 域：数码管图号 ----
    input  wire        clk_sys,
    input  wire        rst_sys,
    output wire [3:0]  idx_sys
);
    // ---------------- SD 域：帧写完锁存 staged ----------------
    reg        busy_d;
    wire       frame_done = busy_d & ~busy;   // busy 落 = bmp_read 回 ST_IDLE
    reg [15:0] stg_w, stg_h;
    reg [3:0]  stg_i;

    always @(posedge clk_sd or posedge rst_sd) begin
        if (rst_sd) begin
            busy_d <= 1'b0;
            stg_w  <= 16'd640;
            stg_h  <= 16'd480;
            stg_i  <= 4'd0;
        end else begin
            busy_d <= busy;
            // frame_done 拍：idx_sd 已是本帧图号（与 busy 同拍更新，bmp_read.v:405），
            // w/h 自头解析起稳定 -> 三者同刻有效
            if (frame_done) begin
                stg_w <= w_sd;
                stg_h <= h_sd;
                stg_i <= idx_sd;
            end
        end
    end

    // ---------------- video 域：2FF CDC + swap/bypass 生效 ----------------
    reg [15:0] q1w, q2w, q1h, q2h;
    reg [3:0]  q1i, q2i;
    always @(posedge clk_vid or negedge rst_n) begin
        if (!rst_n) begin
            q1w <= 16'd640; q2w <= 16'd640;
            q1h <= 16'd480; q2h <= 16'd480;
            q1i <= 4'd0;    q2i <= 4'd0;
        end else begin
            q1w <= stg_w; q2w <= q1w;
            q1h <= stg_h; q2h <= q1h;
            q1i <= stg_i; q2i <= q1i;
        end
    end

    // busy 电平 2FF 进 video 域（毫秒级长电平，无脉冲丢失问题），边沿在本地检测
    reg busy_v1, busy_v2, busy_v3, busy_v4;
    always @(posedge clk_vid or negedge rst_n) begin
        if (!rst_n) begin
            busy_v1 <= 1'b0; busy_v2 <= 1'b0; busy_v3 <= 1'b0; busy_v4 <= 1'b0;
        end else begin
            busy_v1 <= busy;     busy_v2 <= busy_v1;
            busy_v3 <= busy_v2;  busy_v4 <= busy_v3;
        end
    end
    // 与 q2 同源同深度 + 1 级裕量：此沿生效时 q2* 必然已是 staged 的新值
    wire frame_done_v = busy_v3 & ~busy_v4;

    reg [15:0] dw, dh;
    reg [3:0]  di;
    wire       apply_v = swap | (bypass & frame_done_v);
    always @(posedge clk_vid or negedge rst_n) begin
        if (!rst_n) begin
            dw <= 16'd640; dh <= 16'd480; di <= 4'd0;
        end else if (apply_v) begin
            dw <= q2w; dh <= q2h; di <= q2i;
        end
    end
    assign w_vid = dw;
    assign h_vid = dh;

    // ---------------- 50M sys 域：图号 2FF（准静态） ----------------
    reg [3:0] idx_s1, idx_s2;
    always @(posedge clk_sys or negedge rst_sys) begin
        if (!rst_sys) begin
            idx_s1 <= 4'd0; idx_s2 <= 4'd0;
        end else begin
            idx_s1 <= di; idx_s2 <= idx_s1;
        end
    end
    assign idx_sys = idx_s2;

endmodule
`default_nettype wire
